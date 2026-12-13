import Testing
@testable import Notch

@Test func priorityAndCoalescing() {
    var q = ActivityQueue()
    let song = Activity(symbol: "music", title: "Song", detail: "", section: .now)
    let newer = Activity(symbol: "music", title: "Next", detail: "", section: .now)
    let ask = Activity(symbol: "agent", title: "Ask", detail: "", section: .agents, priority: 1)
    q.add(song, present: true)
    q.add(ask, present: true)
    q.add(newer, present: true)
    #expect(q.pop() == ask)
    #expect(q.pop() == newer)
    #expect(q.pop() == nil)
}

@Test @MainActor func privacyAndFullscreenSuppressCards() {
    let surface = Surface()
    surface.hideSecondary = { true }
    surface.receive(.init(symbol: "music", title: "Title", detail: "", section: .now, priority: 4))
    #expect(surface.mode == .idle)
    #expect(surface.history.history.count == 1)
    surface.suspended = true
    surface.receive(.init(symbol: "terminal", title: "Private", detail: "", section: .agents, priority: 1))
    #expect(surface.history.history.count == 1)
    #expect(surface.mode == .idle)
}

@Test @MainActor func noInterruption() {
    let surface = Surface()
    surface.open(.files)
    surface.receive(.init(symbol: "bell", title: "Event", detail: "", section: .day))
    #expect(surface.mode == .hub)
    #expect(surface.section == .files)
    #expect(surface.history.history.count == 1)
    #expect(surface.history.pending.isEmpty)
}
