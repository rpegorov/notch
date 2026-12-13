import Foundation
import Testing
@testable import Notch

@Test func mediaExchangesOnlyItsOwnCommand() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = UUID().uuidString
    let second = UUID().uuidString
    func payload(_ id: String) throws -> Data {
        try JSONEncoder().encode(MediaWire(id: id, source: "YouTube", title: "Fixture", artist: "",
                                           isPlaying: true, position: 1, duration: 2))
    }
    let empty = Data("{}".utf8)
    #expect(try MediaWire.exchange(payload(first), folder: folder) == empty)
    let cmd = Data(#"{"type":"pause"}"#.utf8)
    try cmd.write(to: folder.appending(path: first + ".action"))
    #expect(try MediaWire.exchange(payload(second), folder: folder) == empty)
    #expect(try MediaWire.exchange(payload(first), folder: folder) == cmd)
    #expect(try MediaWire.exchange(payload(first), folder: folder) == empty)
    #expect(throws: CocoaError.self) { try MediaWire.exchange(payload("../../other"), folder: folder) }
}

@Test func agentHostIsolationAndStaleTurn() async throws {
    let blob = Data(#"{"agents":[{"orcaSessionId":"example","kind":"chat","state":"blocked","updatedAt":100}],"truncated":false}"#.utf8)
    let first = try JSONDecoder().decode(Orca.ChatList.self, from: blob).agents[0]
    let local = Destination(host: .local, chat: first)
    let remote = Destination(host: AgentHost(id: "test-host", name: "Remote"), chat: first)
    #expect(local.id != remote.id)
    #expect(first.needsInput)
    let testCLI = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: testCLI) }
    let data = String(decoding: blob, as: UTF8.self).replacingOccurrences(of: "100", with: "101")
    let script = """
    #!/bin/sh
    test "$2" = list || exit 8
    echo '{"ok":true,"result":\(data)}'
    """
    try script.write(to: testCLI, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: testCLI.path)
    do {
        _ = try await Orca(path: testCLI.path).send("response", to: local)
        Issue.record("stale message should not be sent")
    } catch AgentError.stale { }
}

@Test func refusesSshOptionInjection() async {
    await #expect(throws: AgentError.self) { try await HookEndpoint(alias: "-oBatchMode=no").list() }
}
