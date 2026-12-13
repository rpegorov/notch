import Foundation
import Testing
@testable import Notch

@Test @MainActor func terminalUpdatesCoalesceAndStop() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let updates = TerminalUpdates()
    defer {
        updates.stop()
        try? FileManager.default.removeItem(at: root)
    }
    var count = 0
    try updates.start(root: root) { count += 1 }
    let marker = root.appending(path: "revision")
    for _ in 0..<5 { try Data().write(to: marker, options: .atomic) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while count == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    #expect(count == 1)
    updates.stop()
    try Data().write(to: marker, options: .atomic)
    try await Task.sleep(for: .milliseconds(600))
    #expect(count == 1)
}
