import Foundation
import Testing
@testable import Notch

/// Start only a synthetic question with a random session ID. Never answer a real permission prompt.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOTCH_RUN_HOOK_CHECK"] == "YES"))
struct LiveHookTests {
    @Test func endpointHandlesOneQuestionAndRejectsAReplay() async throws {
        let alias = ProcessInfo.processInfo.environment["NOTCH_HOOK_HOST"] ?? ""
        let endpoint = HookEndpoint(alias: alias)
        let key = UUID().uuidString
        let session = "notch-check-" + key
        let message = try JSONEncoder().encode(["session_id": session, "question": "Notch check " + key])
        let path = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/notch-requests").path
        let args: [String]
        if alias.isEmpty {
            args = ["question", "--timeout", "25"]
        } else {
            try #require(HookEndpoint.validAlias(alias))
            args = ["-T", "-oBatchMode=yes", "-oConnectTimeout=4", "-oStrictHostKeyChecking=yes",
                    "-oClearAllForwardings=yes", alias, "~/.local/bin/notch-requests question --timeout 25"]
        }
        async let output = ChildCommand.run(alias.isEmpty ? path : "/usr/bin/ssh", arguments: args, input: message, timeout: 32)
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var target: HookRequest?
        while ContinuousClock.now < deadline && target == nil {
            try await Task.sleep(for: .milliseconds(300))
            let messages = try await endpoint.list()
            target = messages.first { $0.session == session && $0.kind == "question" && $0.title == "Notch check " + key }
        }
        let request = try #require(target)
        try await endpoint.answer("echo-" + key, for: request)
        let response = try await output
        let decoded = try JSONDecoder().decode([String: String].self, from: response)
        #expect(decoded["answer"] == "echo-" + key)
        await #expect(throws: AgentError.self) { try await endpoint.answer("duplicate", for: request) }
    }
}
