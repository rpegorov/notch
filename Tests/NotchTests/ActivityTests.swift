import Foundation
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

@Test @MainActor func transientActionsAreFilteredFromNotifications() {
    let suite = "NotchActivityFilterTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    let config = DashboardConfig(defaults: defaults)
    let track = Activity(
        symbol: "play.rectangle",
        title: "Night Train",
        detail: "Live Session",
        section: .now,
        priority: 4,
        includeInNotifications: false
    )
    let hud = LevelHUD(.volume, 0.5).activity
    let agentAlert = Activity(
        symbol: "terminal",
        title: "Codex",
        detail: "Нужен ответ",
        section: .agents,
        priority: 1
    )
    let calendarAlert = Activity(
        symbol: "calendar",
        title: "Встреча через 5 мин",
        detail: "11:00",
        section: .day,
        priority: 2
    )
    let mediaError = Activity(
        symbol: "exclamationmark.triangle",
        title: "Плеер недоступен",
        detail: "Ошибка",
        section: .now,
        priority: 4
    )

    #expect(!config.showsInNotifications(track))
    #expect(!config.showsInNotifications(hud))
    #expect(config.showsInNotifications(agentAlert))
    #expect(config.showsInNotifications(calendarAlert))
    #expect(config.showsInNotifications(mediaError))
}

@Test @MainActor func activityOpensSourceApplicationAndDismisses() {
    let surface = Surface()
    var opened: [String] = []
    var dismissed = false
    surface.openApplication = { bundle in
        opened.append(bundle)
        return bundle == "com.apple.Mail"
    }
    surface.dismiss = { dismissed = true }
    surface.open(.files)

    surface.open(Activity(
        symbol: "bell",
        title: "Письмо",
        detail: "Тема",
        section: .inbox,
        bundleIdentifier: "com.apple.Mail"
    ))

    #expect(opened == ["com.apple.Mail"])
    #expect(dismissed)
    #expect(surface.section == .files)
}

@Test @MainActor func activityPrefersBannerActionThenFallsBackToSection() {
    let surface = Surface()
    var openedApplication = false
    surface.openApplication = { _ in
        openedApplication = true
        return false
    }
    surface.open(.files)
    var pressed = false
    surface.open(Activity(
        symbol: "bell",
        title: "Сообщение",
        detail: "",
        section: .inbox,
        bundleIdentifier: "com.apple.MobileSMS",
        action: ActivityAction {
            pressed = true
            return true
        }
    ))
    #expect(pressed)
    #expect(!openedApplication)
    #expect(surface.section == .files)

    surface.open(Activity(
        symbol: "calendar",
        title: "Встреча",
        detail: "",
        section: .day,
        bundleIdentifier: "missing.application"
    ))
    #expect(surface.section == .day)
    #expect(surface.mode == .hub)
}
