import Foundation
import Testing
@testable import Notch

/// Explicit opt-in. Targets must be new, dedicated echo chats on the specified hosts.
/// Never submit anything to an existing conversation without the unique ready marker.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOTCH_RUN_CHAT_CHECK"] == "YES"))
@MainActor struct LiveChatTests {
    @Test func chatRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        let hostID = try #require(env["NOTCH_CHAT_HOST"])
        let sessionID = try #require(env["NOTCH_CHAT_SESSION"])
        let nonce = try #require(env["NOTCH_CHAT_NONCE"])
        try #require(UUID(uuidString: sessionID) != nil && UUID(uuidString: nonce) != nil)
        let client = Orca()
        let hosts = try await client.hosts()
        let host = try #require(hosts.first { $0.id == hostID })
        let snapshot = try await client.list(host)
        let chat = try #require(snapshot.agents.first { $0.orcaSessionId == sessionID })
        try #require(chat.kind == "chat" && chat.state == "done")
        let marker = try #require(env["NOTCH_CHAT_READY"])
        let previous = marker.hasPrefix("RECEIVED_") ? UUID(uuidString: String(marker.dropFirst(9))) : nil
        try #require(chat.lastAssistantMessage == marker && (marker == "NOTCH_READY" || previous != nil))
        let dest = Destination(host: host, chat: chat)
        let model = Agents()
        model.enabled = [host.id]
        model.drafts[dest.id] = nonce
        await model.submit(dest)
        print("Adapter:", model.status[dest.id] ?? "unknown")
        #expect(model.drafts[dest.id] == nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while ContinuousClock.now < deadline {
            let current = try await client.list(host)
            let match = try #require(current.agents.first { $0.orcaSessionId == sessionID })
            if match.state == "done", match.lastAssistantMessage == "RECEIVED_" + nonce {
                if model.pending[dest.id] != nil { await model.checkStatus(dest) }
                #expect(model.status[dest.id] == Orca.DeliveryStatus.answered.rawValue)
                #expect(model.pending[dest.id] == nil)
                print("Verified one response on", host.name)
                return
            }
            try await Task.sleep(for: .seconds(2))
        }
        Issue.record("Reply was not observed. Inspect the original chat. Do not retry the send.")
    }
}
