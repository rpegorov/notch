import SwiftUI

@MainActor @Observable final class Agents {
    var hosts: [AgentHost] = []
    var sessions: [String: [Destination]] = [:]
    var warnings: [String: String] = [:]
    var failure: String?
    var status: [String: String] = [:]
    var sending: Set<String> = []
    private(set) var pending: [String: String] = [:]
    var drafts: [String: String] = [:]
    var enabled = Set(UserDefaults.standard.stringArray(forKey: "hosts") ?? [])
    var feedback: Feedback = { _,_,_ in }
    private let orca = Orca()
    private var task: Task<Void, Never>?
    private let updates = TerminalUpdates()
    private var refreshing = false
    private var refreshAgain = false

    func set(_ host: AgentHost, enabled value: Bool) {
        if value { enabled.insert(host.id) }
        else { enabled.remove(host.id); sessions[host.id] = nil; warnings[host.id] = nil }
        UserDefaults.standard.set(Array(enabled), forKey: "hosts")
        start()
    }

    func start() {
        stop()
        guard !enabled.isEmpty else { return }
        if enabled.contains(AgentHost.local.id) {
            do {
                try updates.start { [weak self] in
                    guard let self, self.enabled.contains(AgentHost.local.id) else { return }
                    await self.refresh()
                }
                signalWarning = nil
            } catch {
                signalWarning = "События терминала недоступны. Список обновляется каждые 20 секунд."
            }
        }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    var signalWarning: String?

    func stop() { task?.cancel(); updates.stop(); signalWarning = nil }

    func refresh() async {
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        repeat {
            refreshAgain = false
            await snapshot()
        } while refreshAgain
        refreshing = false
    }

    private func snapshot() async {
        do {
            hosts = try await orca.hosts()
            failure = nil
        } catch {
            failure = error.localizedDescription
            hosts = [.local]
        }
        await withTaskGroup(of: (AgentHost, Orca.ChatList?).self) { group in
            for host in hosts where enabled.contains(host.id) {
                group.addTask { [orca] in (host, try? await orca.list(host)) }
            }
            for await (host, snapshot) in group where enabled.contains(host.id) {
                guard let snapshot else {
                    warnings[host.id] = "Нет связи с хостом"
                    sessions[host.id] = nil
                    continue
                }
                warnings[host.id] = snapshot.truncated ? "Orca вернула часть списка" : nil
                let old = sessions[host.id]
                let items = snapshot.agents.map { Destination(host: host, chat: $0) }.sorted {
                    if $0.chat.needsInput != $1.chat.needsInput { return $0.chat.needsInput }
                    return $0.chat.updatedAt > $1.chat.updatedAt
                }
                sessions[host.id] = items
                if let old {
                    for item in items where item.chat.needsInput && !old.contains(where: { $0.id == item.id && $0.chat.needsInput }) {
                        feedback("terminal", item.chat.label, host.name + " · требуется ответ")
                    }
                }
            }
        }
    }

    private func verify(_ request: String, for item: Destination) async {
        let outcome = await orca.receipt(request, for: item)
        guard pending[item.id] == request else { return }
        status[item.id] = outcome.rawValue
        if outcome != .unknown { pending[item.id] = nil }
    }

    func checkStatus(_ item: Destination) async {
        guard enabled.contains(item.host.id), let request = pending[item.id],
              sending.insert(item.id).inserted else { return }
        defer { sending.remove(item.id) }
        await verify(request, for: item)
        await refresh()
    }

    func submit(_ item: Destination) async {
        guard enabled.contains(item.host.id), let body = drafts[item.id],
              sending.insert(item.id).inserted else { return }
        defer { sending.remove(item.id) }
        do {
            let request = try await orca.send(body, to: item)
            if drafts[item.id] == body { drafts[item.id] = nil }
            pending[item.id] = request
            status[item.id] = "Принято в Orca"
            await verify(request, for: item)
        } catch { status[item.id] = error.localizedDescription }
        await refresh()
    }
}

struct AgentsView: View {
    @Environment(Hub.self) private var hub
    @State private var selected: String?
    var body: some View {
        let agents = hub.agents
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Сеансы Orca").font(.headline)
                Spacer()
                Button("Обновить", systemImage: "arrow.clockwise") { Task { await agents.refresh() } }
            }
            if let failure = agents.failure { Text(failure).foregroundStyle(.orange) }
            if agents.enabled.isEmpty {
                Text("Выберите компьютеры, чаты которых хотите видеть. Запросы разрешений подключаются отдельно в настройках.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let warning = agents.signalWarning { Text(warning).font(.caption).foregroundStyle(.orange) }
            HookRequestsView()
            ForEach(agents.hosts) { host in
                Toggle(host.name, isOn: Binding(get: { agents.enabled.contains(host.id) },
                    set: { agents.set(host, enabled: $0) })).toggleStyle(.switch).controlSize(.small)
                if agents.sessions[host.id]?.isEmpty == true {
                    Text("Нет открытых сеансов").font(.caption).foregroundStyle(.secondary)
                }
                if let warning = agents.warnings[host.id] { Text(warning).foregroundStyle(.orange) }
                ForEach(agents.sessions[host.id] ?? []) { item in
                    let chat = item.chat
                    Button { selected = selected == item.id ? nil : item.id } label: {
                        HStack {
                            Circle().fill(chat.needsInput ? Color.orange : chat.state == "working" ? .mint : .gray)
                                .frame(width: 7, height: 7)
                            Text(chat.agent ?? "Orca").fontWeight(.semibold)
                            Text(chat.label).lineLimit(1)
                            Spacer()
                            Text(chat.state).foregroundStyle(.secondary)
                            Image(systemName: selected == item.id ? "chevron.up" : "chevron.down")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if selected == item.id {
                        Text(chat.title ?? "").font(.headline)
                        Text(chat.lastAssistantMessage ?? "Нет сообщения").textSelection(.enabled)
                        if let message = chat.lastAssistantMessage, !message.isEmpty {
                            Button("Добавить в черновик", systemImage: "square.and.pencil") { hub.captureText(message) }
                        }
                        if chat.kind == "chat" {
                            TextField("Сообщение в чат", text: Binding(get: { agents.drafts[item.id] ?? "" },
                                set: { agents.drafts[item.id] = $0 }), axis: .vertical).lineLimit(1...5)
                            HStack {
                                Text(agents.status[item.id] ?? "Сообщение не выдаёт системное разрешение")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                if agents.pending[item.id] != nil {
                                    Button("Проверить") { Task { await agents.checkStatus(item) } }
                                        .disabled(agents.sending.contains(item.id))
                                }
                                Button("Отправить") { Task { await agents.submit(item) } }
                                    .disabled((agents.drafts[item.id] ?? "").isEmpty || agents.sending.contains(item.id))
                            }
                        } else {
                            Button("Открыть Orca") {
                                _ = ApplicationLauncher.open(bundleIdentifier: NotificationApplication.orca)
                            }
                        }
                    }
                }
                Divider()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await agents.refresh() }
    }
}
