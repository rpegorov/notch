import Foundation
import Testing
@testable import Notch

@Test @MainActor func sourceRulesSurviveRestartWithoutNotificationContent() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let first = ActivityRules()
    first.start(directory: path)
    first[.agents] = .inbox
    first[.media] = .off
    #expect(first.error == nil)
    first.stop()
    let panel = Surface()
    panel.rules.start(directory: path)
    #expect(panel.rules[.agents] == .inbox)
    panel.receive(.init(symbol: "music", title: "Song", detail: "", section: .now, priority: 4))
    #expect(panel.history.history.isEmpty)
    panel.receive(.init(symbol: "terminal", title: "Sensitive title", detail: "", section: .agents))
    #expect(panel.mode == .idle)
    #expect(panel.history.history.count == 1)
    panel.rules.stop()
    let content = try Data(contentsOf: path.appending(path: "preferences.sqlite"))
    #expect(content.range(of: Data("Sensitive title".utf8)) == nil)
}
