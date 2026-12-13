import Foundation
import Testing
@testable import Notch

// MARK: - Fixtures

/// Mutable wall clock so restart/expiry scenarios stay deterministic.
@MainActor
private final class AgendaTestClock {
    var now: Date

    init(now: Date) {
        self.now = now
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

private func agendaDate(_ offset: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: 1_800_000_000 + offset)
}

private func agendaTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("NotchAgendaTests." + UUID().uuidString, isDirectory: true)
}

private func agendaDefaults() -> UserDefaults {
    let name = "NotchAgendaTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// In-memory calendar service: tests never touch real calendars or reminders.
@MainActor
private final class AgendaTestService: AgendaCalendarServicing {
    var accessState: AgendaAccess = .granted
    var calendarsValue: [AgendaCalendar] = []
    var reminderListsValue: [AgendaCalendar] = []
    var eventsValue: [AgendaEvent] = []
    var remindersValue: [AgendaReminder] = []

    private(set) var accessRequests: [AgendaSourceKind] = []
    private(set) var loadedEventCalendarIDs: [Set<String>] = []
    private(set) var savedEvents: [AgendaEventDraft] = []
    private(set) var completedIDs: [String] = []
    private(set) var postponed: [(id: String, date: Date)] = []
    private(set) var createdReminders: [AgendaReminderDraft] = []

    func access(_ kind: AgendaSourceKind) -> AgendaAccess {
        accessState
    }

    func requestAccess(_ kind: AgendaSourceKind) async -> AgendaAccess {
        accessRequests.append(kind)
        return accessState
    }

    func calendars(_ kind: AgendaSourceKind) -> [AgendaCalendar] {
        kind == .events ? calendarsValue : reminderListsValue
    }

    func loadEvents(calendarIDs: Set<String>, from: Date, to: Date) async -> [AgendaEvent] {
        loadedEventCalendarIDs.append(calendarIDs)
        return eventsValue
    }

    func loadReminders(listIDs: Set<String>) async -> [AgendaReminder] {
        remindersValue
    }

    func saveEvent(_ draft: AgendaEventDraft) async throws {
        savedEvents.append(draft)
    }

    func completeReminder(id: String) async throws {
        completedIDs.append(id)
    }

    func postponeReminder(id: String, to date: Date, calendar: Calendar) async throws {
        postponed.append((id, date))
    }

    func createReminder(_ draft: AgendaReminderDraft) async throws {
        createdReminders.append(draft)
    }
}

@MainActor
private func makeAgendaModel(
    clock: AgendaTestClock,
    directory: URL = agendaTempDirectory(),
    defaults: UserDefaults = agendaDefaults(),
    service: AgendaTestService = AgendaTestService()
) -> AgendaModel {
    AgendaModel(
        storageDirectory: directory,
        userDefaults: defaults,
        service: service,
        clock: { clock.now }
    )
}

@MainActor
private func timer(_ model: AgendaModel, labelled label: String) -> AgendaTimer? {
    model.timers.first { $0.label == label }
}

// MARK: - Suites

@Suite("Agenda meeting links")
struct AgendaMeetingLinkTests {
    @Test func eventURLWins() {
        let url = URL(string: "https://example.com/room/42")!
        let resolved = AgendaMeetingLink.resolve(
            eventURL: url,
            location: "meet.google.com/zzz",
            notes: nil
        )
        #expect(resolved == url)
    }

    @Test func zoomFromLocation() {
        let url = AgendaMeetingLink.resolve(
            eventURL: nil,
            location: "https://us02web.zoom.us/j/123456789?pwd=abc",
            notes: nil
        )
        #expect(url?.host == "us02web.zoom.us")
        #expect(url?.path == "/j/123456789")
    }

    @Test func googleMeetFromNotes() {
        let url = AgendaMeetingLink.firstLink(in: "Подключиться: https://meet.google.com/abc-defg-hij")
        #expect(url?.absoluteString == "https://meet.google.com/abc-defg-hij")
    }

    @Test func teamsLinkKeepsQuery() {
        let text = "Join https://teams.microsoft.com/l/meetup-join/19%3ameeting?context=%7b%22Tid%22%7d now"
        let url = AgendaMeetingLink.firstLink(in: text)
        #expect(url?.host == "teams.microsoft.com")
        #expect(url?.absoluteString.contains("context=") == true)
    }

    @Test func bareMeetingHostGetsScheme() {
        let url = AgendaMeetingLink.firstLink(in: "Переговорная: meet.google.com/abc-defg-hij")
        #expect(url?.scheme == "https")
        #expect(url?.host == "meet.google.com")
    }

    @Test func trailingPunctuationIsTrimmed() {
        let url = AgendaMeetingLink.firstLink(in: "Ссылка https://us02web.zoom.us/j/987654321.")
        #expect(url?.absoluteString == "https://us02web.zoom.us/j/987654321")
    }

    @Test func nonMeetingTextIsIgnored() {
        #expect(
            AgendaMeetingLink.resolve(
                eventURL: nil,
                location: "Офис на Ленина, 5",
                notes: "Обсудить бюджет, отчёт: https://example.com/report"
            ) == nil
        )
        #expect(AgendaMeetingLink.firstLink(in: "Позвонить в офис") == nil)
    }
}

@Suite("Agenda reminder postponement")
struct AgendaPostponementTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test func fixedOffsets() {
        let base = agendaDate()
        #expect(AgendaPostponement.minutes15.date(from: base, calendar: calendar) == base.addingTimeInterval(900))
        #expect(AgendaPostponement.hour1.date(from: base, calendar: calendar) == base.addingTimeInterval(3600))
    }

    @Test func tomorrowMorningIsNineOClock() {
        let base = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 15, minute: 30))!
        let target = AgendaPostponement.tomorrowMorning.date(from: base, calendar: calendar)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: target)
        #expect(parts.year == 2026)
        #expect(parts.month == 1)
        #expect(parts.day == 6)
        #expect(parts.hour == 9)
        #expect(parts.minute == 0)
    }

    @Test func tomorrowMorningAfterMidnightStillMovesTomorrow() {
        let base = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 0, minute: 10))!
        let target = AgendaPostponement.tomorrowMorning.date(from: base, calendar: calendar)
        let parts = calendar.dateComponents([.day, .hour], from: target)
        #expect(parts.day == 6)
        #expect(parts.hour == 9)
    }
}

@Suite("Agenda pomodoro", .serialized)
@MainActor
struct AgendaPomodoroTests {
    @Test func focusCompletesIntoShortBreak() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        model.startPomodoro()
        #expect(model.pomodoro.isRunning)
        #expect(model.pomodoroRemaining == 25 * 60)

        clock.advance(25 * 60)
        model.advance(to: clock.now)

        #expect(model.pomodoro.phase == .shortBreak)
        #expect(model.pomodoro.isRunning)
        #expect(model.pomodoroRemaining == 5 * 60)
        #expect(model.history.count == 1)
        #expect(model.history.first?.kind == .pomodoro)
        let recorded = model.history.first?.seconds
        #expect(recorded == 1500.0)
    }

    @Test func fourFocusSessionsLeadToLongBreak() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)
        model.startPomodoro()

        for _ in 0..<4 {
            clock.advance(model.pomodoroRemaining)
            model.advance(to: clock.now)
            if model.pomodoro.phase == .shortBreak {
                clock.advance(model.pomodoroRemaining)
                model.advance(to: clock.now)
            }
        }

        #expect(model.pomodoro.phase == .longBreak)
        #expect(model.history.filter { $0.kind == .pomodoro }.count == 4)
    }

    @Test func pauseAndResumeKeepRemaining() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        model.startPomodoro()
        clock.advance(60)
        model.pausePomodoro()
        #expect(!model.pomodoro.isRunning)
        #expect(model.pomodoroRemaining == 24 * 60)

        clock.advance(10 * 60)
        #expect(model.pomodoroRemaining == 24 * 60, "paused pomodoro must not burn time")

        model.resumePomodoro()
        #expect(model.pomodoro.isRunning)
        clock.advance(24 * 60)
        model.advance(to: clock.now)
        #expect(model.pomodoro.phase == .shortBreak)
        #expect(model.history.count == 1)
    }

    @Test func skipAndReset() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        model.startPomodoro()
        model.skipPomodoroPhase()
        #expect(model.pomodoro.phase == .shortBreak)
        #expect(model.pomodoro.isRunning)
        #expect(model.history.isEmpty, "skipped focus must not enter history")

        model.resetPomodoro()
        #expect(model.pomodoro.phase == .focus)
        #expect(!model.pomodoro.isRunning)
        #expect(model.pomodoroRemaining == 25 * 60)
    }
}

@Suite("Agenda timers", .serialized)
@MainActor
struct AgendaTimerTests {
    @Test func concurrentTimersPauseResumeAndExpire() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        let tea = model.addTimer(label: "Чай", seconds: 300)
        let eggs = model.addTimer(label: "Яйца", seconds: 90)
        #expect(model.timers.count == 2)
        #expect(tea.isRunning && eggs.isRunning)

        clock.advance(30)
        model.advance(to: clock.now)
        #expect(timer(model, labelled: "Чай")?.remainingTime(at: clock.now) == 270)
        #expect(timer(model, labelled: "Яйца")?.remainingTime(at: clock.now) == 60)

        model.pauseTimer(eggs.id)
        #expect(timer(model, labelled: "Яйца")?.isRunning == false)

        clock.advance(60)
        model.advance(to: clock.now)
        #expect(timer(model, labelled: "Яйца")?.remainingTime(at: clock.now) == 60)
        #expect(timer(model, labelled: "Чай")?.remainingTime(at: clock.now) == 210)

        model.resumeTimer(eggs.id)
        clock.advance(60)
        model.advance(to: clock.now)

        #expect(model.timers.count == 1)
        #expect(timer(model, labelled: "Яйца") == nil)
        #expect(model.history.contains { $0.kind == .timer && $0.title == "Яйца" })
        #expect(timer(model, labelled: "Чай")?.remainingTime(at: clock.now) == 150)
    }

    @Test func timerCompletionEmitsRussianFeedback() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        var titles: [String] = []
        model.feedback = { _, title, _ in titles.append(title) }

        model.addTimer(label: "Чай", seconds: 10)
        clock.advance(10)
        model.advance(to: clock.now)

        #expect(titles.contains("Таймер завершён"))
        #expect(model.timers.isEmpty)
    }

    @Test func cancelRemovesTimerWithoutHistory() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        let timer = model.addTimer(label: "Разминка", minutes: 5)
        model.cancelTimer(timer.id)
        #expect(model.timers.isEmpty)
        #expect(model.history.isEmpty)
    }
}

@Suite("Agenda stopwatch", .serialized)
@MainActor
struct AgendaStopwatchTests {
    @Test func startPauseLapReset() {
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock)

        model.startStopwatch()
        clock.advance(10)
        #expect(model.stopwatchElapsed == 10)

        model.lapStopwatch()
        clock.advance(5)
        model.lapStopwatch()
        #expect(model.stopwatch.laps == [10, 15])

        model.pauseStopwatch()
        #expect(!model.stopwatch.isRunning)
        clock.advance(100)
        #expect(model.stopwatchElapsed == 15, "paused stopwatch must not grow")

        model.startStopwatch()
        clock.advance(5)
        #expect(model.stopwatchElapsed == 20)

        model.resetStopwatch()
        #expect(model.stopwatchElapsed == 0)
        #expect(model.stopwatch.laps.isEmpty)
        #expect(model.history.contains { $0.kind == .stopwatch && $0.seconds == 20 })
    }
}

@Suite("Agenda restart recovery", .serialized)
@MainActor
struct AgendaRecoveryTests {
    @Test func recoversTimersPomodoroAndStopwatch() {
        let directory = agendaTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = AgendaTestClock(now: agendaDate())
        let first = makeAgendaModel(clock: clock, directory: directory)
        first.addTimer(label: "Чай", seconds: 300)
        first.addTimer(label: "Созвон", seconds: 3600)
        first.startStopwatch()
        first.startPomodoro()
        first.stop()

        clock.advance(400)
        let second = makeAgendaModel(clock: clock, directory: directory)
        second.start()

        #expect(second.timers.count == 1)
        #expect(second.timers.first?.label == "Созвон")
        #expect(second.timers.first?.remainingTime(at: clock.now) == 3200)
        #expect(second.history.contains { $0.kind == .timer && $0.title == "Чай" })
        #expect(!second.history.contains { $0.title == "Созвон" })

        #expect(second.stopwatchElapsed == 400)
        #expect(second.pomodoro.isRunning)
        #expect(second.pomodoroRemaining == 1100)
        #expect(second.history.filter { $0.kind == .pomodoro }.isEmpty)
    }

    @Test func completedWhileClosedGoesToHistory() {
        let directory = agendaTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = AgendaTestClock(now: agendaDate())
        let first = makeAgendaModel(clock: clock, directory: directory)
        first.startPomodoro()
        first.stop()

        clock.advance(30 * 60)
        let second = makeAgendaModel(clock: clock, directory: directory)
        second.start()

        #expect(second.pomodoro.phase == .shortBreak)
        #expect(second.pomodoro.isRunning)
        #expect(second.pomodoroRemaining == 5 * 60)
        #expect(second.history.filter { $0.kind == .pomodoro }.count == 1)
    }

    @Test func stopwatchKeepsCountingWhileClosed() {
        let directory = agendaTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = AgendaTestClock(now: agendaDate())
        let first = makeAgendaModel(clock: clock, directory: directory)
        first.startStopwatch()
        clock.advance(20)
        first.pauseStopwatch()
        first.startStopwatch()
        first.stop()

        clock.advance(100)
        let second = makeAgendaModel(clock: clock, directory: directory)
        second.start()

        #expect(second.stopwatchElapsed == 120)
    }

    @Test func historySurvivesRestartAndCanBeCleared() {
        let directory = agendaTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = AgendaTestClock(now: agendaDate())
        let first = makeAgendaModel(clock: clock, directory: directory)
        first.addTimer(label: "Чай", seconds: 5)
        clock.advance(5)
        first.advance(to: clock.now)
        #expect(first.history.count == 1)
        first.stop()

        let second = makeAgendaModel(clock: clock, directory: directory)
        second.start()
        #expect(second.history.count == 1)

        second.clearHistory()
        let third = makeAgendaModel(clock: clock, directory: directory)
        third.start()
        #expect(third.history.isEmpty)
    }
}

@Suite("Agenda calendar wiring", .serialized)
@MainActor
struct AgendaCalendarWiringTests {
    @Test func calendarsBecomeSelectedOnFirstStart() {
        let service = AgendaTestService()
        service.calendarsValue = [
            AgendaCalendar(id: "cal-1", title: "Работа", color: nil, kind: .events),
            AgendaCalendar(id: "cal-2", title: "Личное", color: nil, kind: .events)
        ]
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock, service: service)
        model.start()

        #expect(model.calendars.count == 2)
        #expect(model.selectedCalendarIDs == ["cal-1", "cal-2"])

        model.toggleCalendar("cal-2")
        #expect(model.selectedCalendarIDs == ["cal-1"])
        model.stop()
    }

    @Test func createEventUsesSelectedCalendar() async {
        let service = AgendaTestService()
        service.calendarsValue = [
            AgendaCalendar(id: "cal-1", title: "Работа", color: nil, kind: .events)
        ]
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock, service: service)
        model.start()

        await model.createEvent(
            title: "Созвон",
            start: clock.now.addingTimeInterval(3600),
            minutes: 45
        )

        #expect(service.savedEvents.count == 1)
        #expect(service.savedEvents.first?.title == "Созвон")
        #expect(service.savedEvents.first?.minutes == 45)
        #expect(service.savedEvents.first?.calendarID == "cal-1")
        model.stop()
    }

    @Test func reminderActionsReachService() async throws {
        let service = AgendaTestService()
        service.reminderListsValue = [
            AgendaCalendar(id: "list-1", title: "Личное", color: nil, kind: .reminders)
        ]
        service.remindersValue = [
            AgendaReminder(
                id: "rem-1",
                title: "Позвонить",
                due: agendaDate(),
                priority: 1,
                listTitle: "Личное",
                notes: nil
            )
        ]
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock, service: service)
        model.start()
        await model.reloadReminders()

        #expect(model.reminders.count == 1)
        let reminder = try #require(model.reminders.first)

        await model.complete(reminder)
        #expect(service.completedIDs == ["rem-1"])

        await model.postpone(reminder, by: .hour1)
        #expect(service.postponed.count == 1)
        #expect(service.postponed.first?.id == "rem-1")
        #expect(service.postponed.first?.date == agendaDate().addingTimeInterval(3600))

        await model.createReminder(title: "Купить хлеб", due: nil)
        #expect(service.createdReminders.first?.title == "Купить хлеб")
        #expect(service.createdReminders.first?.listID == "list-1")
        model.stop()
    }

    @Test func permissionRequestOnlyHappensOnConnect() async {
        let service = AgendaTestService()
        service.accessState = .notDetermined
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock, service: service)

        model.start()
        #expect(service.accessRequests.isEmpty, "start must not prompt for access")
        #expect(model.calendarAccess == .notDetermined)

        await model.connectCalendars()
        #expect(service.accessRequests == [.events])
        model.stop()
    }

    @Test func emptySelectionShowsNothing() async {
        let service = AgendaTestService()
        service.calendarsValue = [AgendaCalendar(id: "cal-1", title: "Работа", color: nil, kind: .events)]
        service.reminderListsValue = [AgendaCalendar(id: "list-1", title: "Личное", color: nil, kind: .reminders)]
        service.eventsValue = [
            AgendaEvent(
                id: "ev-1",
                title: "Стендап",
                start: agendaDate(),
                end: agendaDate().addingTimeInterval(900),
                isAllDay: false,
                location: nil,
                notes: nil,
                calendarTitle: "Работа",
                color: nil,
                url: nil,
                meetingURL: nil
            )
        ]
        service.remindersValue = [
            AgendaReminder(id: "rem-1", title: "Позвонить", due: nil, priority: 0, listTitle: "Личное", notes: nil)
        ]
        let clock = AgendaTestClock(now: agendaDate())
        let model = makeAgendaModel(clock: clock, service: service)
        model.start()
        await model.reloadEvents()
        await model.reloadReminders()
        #expect(model.events.count == 1)
        #expect(model.reminders.count == 1)

        model.toggleCalendar("cal-1")
        model.toggleReminderList("list-1")
        #expect(model.selectedCalendarIDs.isEmpty)
        #expect(model.selectedReminderListIDs.isEmpty)

        await model.reloadEvents()
        await model.reloadReminders()
        #expect(model.events.isEmpty, "zero selected calendars must not fall back to all")
        #expect(model.reminders.isEmpty, "zero selected lists must not fall back to all")
        model.stop()
    }
}

@Suite("Connection preferences")
@MainActor struct ConnectionPreferenceTests {
    @Test func iconCanBeHiddenAndRestoredAcrossLaunches() {
        let defaults = agendaDefaults()
        var applied: [Bool] = []
        let icon = MenuBarPreference(defaults: defaults)
        icon.bind { applied.append($0) }
        icon.visible = false
        icon.visible = false
        icon.bind(nil)
        let restarted = MenuBarPreference(defaults: defaults)
        restarted.bind { applied.append($0) }
        restarted.visible = true
        #expect(applied == [true, false, false, true])
        #expect(MenuBarPreference(defaults: defaults).visible)
    }

    @Test func independentSourcesAndAlertsSurviveRestart() async {
        let defaults = agendaDefaults()
        defaults.set(true, forKey: "dayAlerts")
        let clock = AgendaTestClock(now: agendaDate())
        let service = AgendaTestService()
        service.calendarsValue = [.init(id: "a", title: "A", color: nil, kind: .events)]
        service.reminderListsValue = [.init(id: "r", title: "R", color: nil, kind: .reminders)]
        let first = makeAgendaModel(clock: clock, defaults: defaults, service: service)
        first.start()
        #expect(first.meetingAlerts && first.reminderAlerts)
        first.meetingAlerts = false
        first.toggleReminderList("r")
        first.disconnect(.events)
        first.stop()
        let next = makeAgendaModel(clock: clock, defaults: defaults, service: service)
        next.start()
        #expect(next.needsCalendarAccess && !next.needsReminderAccess)
        #expect(next.calendars.isEmpty && next.selectedReminderListIDs.isEmpty)
        #expect(!next.meetingAlerts && next.reminderAlerts)
        await next.connectCalendars()
        #expect(next.selectedCalendarIDs == ["a"])
        next.disconnect(.reminders)
        next.stop()
        let final = makeAgendaModel(clock: clock, defaults: defaults, service: service)
        final.start()
        #expect(!final.needsCalendarAccess && final.needsReminderAccess)
        await final.connectReminders()
        #expect(final.selectedReminderListIDs.isEmpty)
        #expect(service.accessRequests.isEmpty)
        final.stop()
    }

    @Test func temporaryLossAndPermissionChangesPreserveSelections() async {
        let defaults = agendaDefaults()
        let clock = AgendaTestClock(now: agendaDate())
        let service = AgendaTestService()
        let calendars = ["a", "b"].map { AgendaCalendar(id: $0, title: $0, color: nil, kind: .events) }
        let lists = ["c", "d"].map { AgendaCalendar(id: $0, title: $0, color: nil, kind: .reminders) }
        service.calendarsValue = calendars
        service.reminderListsValue = lists
        let first = makeAgendaModel(clock: clock, defaults: defaults, service: service)
        first.start()
        service.calendarsValue.removeLast()
        service.reminderListsValue.removeLast()
        first.refreshConnections()
        first.toggleCalendar("a")
        first.toggleReminderList("c")
        first.stop()
        service.accessState = .denied
        let next = makeAgendaModel(clock: clock, defaults: defaults, service: service)
        next.start()
        #expect(next.calendarEnabled && next.remindersEnabled)
        #expect(next.needsCalendarAccess && next.needsReminderAccess)
        service.calendarsValue = calendars
        service.reminderListsValue = lists
        service.accessState = .granted
        next.refreshConnections()
        #expect(next.selectedCalendarIDs == ["b"])
        #expect(next.selectedReminderListIDs == ["d"])
        service.accessState = .denied
        next.refreshConnections()
        #expect(next.calendars.isEmpty && next.reminderLists.isEmpty)
        #expect(service.accessRequests.isEmpty)
        next.stop()
    }
}
