import Foundation

struct AgentHost: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    static let local = AgentHost(id: "local", name: "Этот Mac")
}

struct Chat: Decodable, Sendable {
    let orcaSessionId: String
    let kind: String
    let agent: String?
    let state: String
    let workspace: String?
    let title: String?
    let lastAssistantMessage: String?
    let updatedAt: Int64
    var needsInput: Bool { state == "waiting" || state == "blocked" }
    var label: String { workspace ?? title ?? agent ?? "Orca" }
}

struct Destination: Identifiable, Sendable {
    let host: AgentHost
    let chat: Chat
    var id: String { host.id + "/" + chat.orcaSessionId }
    var selector: String { "orca_session_id:" + chat.orcaSessionId }
}

enum AgentError: LocalizedError {
    case unavailable, rejected, stale, uncertain, invalid
    var errorDescription: String? {
        switch self {
        case .unavailable: "Orca недоступна. Проверьте приложение и соединение."
        case .rejected: "Запрос отклонён Orca."
        case .stale: "Сеанс изменился. Обновите список перед ответом."
        case .uncertain: "Доставка не подтверждена. Проверьте чат в Orca перед повтором."
        case .invalid: "Этот запрос нельзя отправить через чат."
        }
    }
}

/// Call the installed CLI directly, without shell expansion or inherited pairing overrides.
struct Orca: Sendable {
    struct EnvironmentList: Decodable { let environments: [AgentHost] }
    struct ChatList: Decodable { let agents: [Chat]; let truncated: Bool }
    struct Envelope<T: Decodable>: Decodable { let ok: Bool; let result: T? }
    struct Accepted: Decodable, Sendable {
        struct Ticket: Decodable, Sendable {
            let kind, orcaSessionId, requestId: String
        }
        let status: String
        let receipt: Ticket

        func validatedID(for session: String) throws -> String {
            guard status == "accepted", receipt.kind == "chat", receipt.orcaSessionId == session,
                  UUID(uuidString: receipt.requestId) != nil else { throw AgentError.uncertain }
            return receipt.requestId
        }
    }

    struct Receipt: Decodable, Sendable {
        let status, requestId, orcaSessionId: String
        let outcome: String?
        func result(request: String, session: String) -> DeliveryStatus {
            guard requestId == request, orcaSessionId == session else { return .unknown }
            switch status {
            case "done": return outcome == "success" ? .answered : .ended
            case "refused": return .refused
            case "fenced": return .replaced
            default: return .unknown
            }
        }
    }

    enum DeliveryStatus: String {
        case answered = "Агент ответил"
        case ended = "Агент завершил ход без успешного ответа"
        case refused = "Orca отклонила сообщение"
        case replaced = "Сеанс заменён. Проверьте чат в Orca"
        case unknown = "Принято в Orca · результат пока неизвестен"
    }
    let path: String
    init(path: String = "/Applications/Orca.app/Contents/Resources/bin/orca") { self.path = path }

    func request<T: Decodable & Sendable>(_ argv: [String], host: AgentHost) async throws -> T {
        let selector = argv == ["environment", "list"] ? [] : ["--environment", host.id]
        let data = try await ChildCommand.run(path, arguments: argv + selector + ["--json"])
        let response = try JSONDecoder().decode(Envelope<T>.self, from: data)
        guard response.ok, let result = response.result else { throw AgentError.rejected }
        return result
    }

    func hosts() async throws -> [AgentHost] {
        let response: EnvironmentList = try await request(["environment", "list"], host: .local)
        return [.local] + response.environments.filter { UUID(uuidString: $0.id) != nil }
    }

    func list(_ host: AgentHost) async throws -> ChatList {
        try await request(["agent", "list"], host: host)
    }

    func send(_ message: String, to target: Destination) async throws -> String {
        guard target.chat.kind == "chat", !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.utf8.count <= 8192, !message.contains("\0") else { throw AgentError.invalid }
        let live = try await list(target.host)
        guard live.agents.contains(where: {
            $0.orcaSessionId == target.chat.orcaSessionId && $0.updatedAt == target.chat.updatedAt &&
            $0.kind == "chat" && $0.state == target.chat.state && $0.lastAssistantMessage == target.chat.lastAssistantMessage
        }) else { throw AgentError.stale }
        do {
            let result: Accepted = try await request(["agent", "send", "--id", target.selector, "--text=" + message], host: target.host)
            return try result.validatedID(for: target.chat.orcaSessionId)
        } catch { throw AgentError.uncertain }
    }

    func receipt(_ id: String, for item: Destination) async -> DeliveryStatus {
        guard let answer: Receipt = try? await request(["agent", "wait", id, "--timeout", "7"], host: item.host)
            else { return .unknown }
        return answer.result(request: id, session: item.chat.orcaSessionId)
    }
}
