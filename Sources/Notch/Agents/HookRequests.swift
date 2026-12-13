import SwiftUI

struct HookRequest: Codable, Identifiable, Equatable, Sendable {
    let id, digest, provider, session, title, detail, cwd, kind: String
    let choices: [String]
    let expires: Double
    var current: Bool { expires > Date().timeIntervalSince1970 }
}

struct HookEndpoint: Hashable, Sendable {
    let alias: String
    var openCode = false
    var name: String { (alias.isEmpty ? "Этот Mac" : alias) + (openCode ? " · OpenCode" : "") }
    static func validAlias(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}\z"#, options: .regularExpression) != nil
    }
    func run(_ action: String, input: Data? = nil) async throws -> Data {
        guard action == "reply" || action == "list" else { throw AgentError.invalid }
        let verb = openCode ? "oc-" + action : action
        if alias.isEmpty {
            let path = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/notch-requests")
            return try await ChildCommand.run(path.path, arguments: [verb], input: input)
        }
        guard Self.validAlias(alias) else { throw AgentError.invalid }
        return try await ChildCommand.run("/usr/bin/ssh", arguments: ["-oBatchMode=yes", "-oConnectTimeout=4",
            "-oStrictHostKeyChecking=yes", "-oClearAllForwardings=yes", "-T", alias,
            "~/.local/bin/notch-requests " + verb], input: input)
    }
    func list() async throws -> [HookRequest] {
        try JSONDecoder().decode([HookRequest].self, from: await run("list")).filter(\.current)
    }
    func answer(_ value: String, for item: HookRequest) async throws {
        guard item.current else { throw AgentError.stale }
        let body = try JSONEncoder().encode(["id": item.id, "digest": item.digest, "answer": value])
        let data = try await run("reply", input: body)
        guard try JSONDecoder().decode([String: Bool].self, from: data)["accepted"] == true else {
            throw AgentError.stale
        }
    }
}

@MainActor @Observable final class HookInbox {
    struct Item: Identifiable {
        let endpoint: HookEndpoint
        let request: HookRequest
        var id: String { endpoint.name + "/" + request.id }
    }
    var items: [Item] = []
    var offline: [String] = []
    var task: Task<Void, Never>?
    var notify: Feedback = { _,_,_ in }

    func restart() {
        task?.cancel()
        items = []
        offline = []
        let defaults = UserDefaults.standard
        var endpoints: [HookEndpoint] = []
        if defaults.bool(forKey: "localHooks") { endpoints.append(.init(alias: "")) }
        if defaults.bool(forKey: "remoteHooks"), let alias = defaults.string(forKey: "sshAlias"), !alias.isEmpty {
            endpoints.append(.init(alias: alias))
        }
        if defaults.bool(forKey: "openCodePermissions") {
            endpoints += endpoints.map { HookEndpoint(alias: $0.alias, openCode: true) }
        }
        guard !endpoints.isEmpty else { return }
        task = Task { [weak self, endpoints] in
            while !Task.isCancelled {
                await withTaskGroup(of: (HookEndpoint, [HookRequest]?).self) { group in
                    for endpoint in endpoints { group.addTask { (endpoint, try? await endpoint.list()) } }
                    for await (endpoint, requests) in group {
                        guard !Task.isCancelled, let self else { return }
                        let last = Set(self.items.map(\.id))
                        self.items.removeAll { $0.endpoint == endpoint }
                        self.offline.removeAll { $0 == endpoint.name }
                        guard let requests else { self.offline.append(endpoint.name); continue }
                        for request in requests {
                            let item = Item(endpoint: endpoint, request: request)
                            self.items.append(item)
                            if !last.contains(item.id) { self.notify("lock", request.provider, endpoint.name + " · требуется решение") }
                        }
                    }
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
}

struct HookRequestsView: View {
    @Environment(Hub.self) private var hub
    var body: some View {
        ForEach(hub.hooks.offline, id: \.self) { name in Text("Мост недоступен · " + name).foregroundStyle(.orange) }
        ForEach(hub.hooks.items) { item in HookCard(item: item) }
    }
}

private struct HookCard: View {
    let item: HookInbox.Item
    @Environment(Hub.self) private var hub
    @State private var answer = ""
    @State private var confirming = false
    @State private var busy = false

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: 8) {
            Text(item.endpoint.name + " · " + request.provider + " · " + request.title).font(.headline)
            Text(request.cwd + " · " + request.session).font(.caption).textSelection(.enabled)
            Text(verbatim: request.detail).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            if request.kind == "permission" {
                HStack {
                    Button("Отклонить") { submit("deny") }
                    Button("Разрешить один раз…") { confirming = true }
                }.confirmationDialog("Разрешить действие на " + item.endpoint.name + "?", isPresented: $confirming) {
                    Button("Разрешить один раз") { submit("allow") }
                } message: { Text(verbatim: request.title + "\n" + request.detail) }
            } else if request.kind == "question" {
                ForEach(request.choices, id: \.self) { choice in Button(choice) { submit(choice) } }
                TextField("Ответ", text: $answer).onSubmit { submit(answer) }
            }
        }.disabled(busy || !request.current).padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    func submit(_ value: String) {
        guard !busy, !value.isEmpty else { return }
        busy = true
        Task {
            do {
                try await item.endpoint.answer(value, for: item.request)
                hub.hooks.items.removeAll { $0.id == item.id }
                hub.surface.toast("Ответ передан мосту")
            } catch { hub.surface.toast(error.localizedDescription); busy = false }
        }
    }
}
