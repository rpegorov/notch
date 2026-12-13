import Foundation
import Testing
@testable import Notch

@Test func commandRejectsPartialOutputOnFailure() async {
    await #expect(throws: AgentError.self) {
        try await ChildCommand.run("/bin/sh", arguments: ["-c", "echo data && exit 7"])
    }
}
@Test func commandStopsUnresponsiveChild() async {
    let start = ContinuousClock.now
    await #expect(throws: AgentError.self) {
        try await ChildCommand.run("/bin/sh", arguments: ["-c", "trap '' TERM; echo partial; while true; do :; done"], timeout: 0.12)
    }
    #expect(ContinuousClock.now - start < .seconds(3))
}
@Test func commandSupportsLargeStdin() async throws {
    let data = Data(repeating: 97, count: 131072)
    let result = try await ChildCommand.run("/bin/cat", arguments: [], input: data)
    #expect(result == data)
}
