import AppKit
import Foundation
import Observation

/// Lane D model: real calendar/reminders through EventKit plus pomodoro,
/// concurrent countdown timers and a stopwatch that survive an app restart.
@MainActor @Observable final class AgendaModel {
    var feedback: Feedback = { _, _, _ in }

    // MARK: Calendar and reminders state

    private(set) var calendarEnabled: Bool
    private(set) var remindersEnabled: Bool
    var meetingAlerts: Bool {
        didSet {
            defaults.set(meetingAlerts, forKey: Keys.meetingAlerts)
            updateTicking()
        }
    }
    var reminderAlerts: Bool { didSet { defaults.set(reminderAlerts, forKey: Keys.reminderAlerts) } }
    var meetingLeadMinutes: MeetingLeadMinutes {
        didSet {
            guard oldValue != meetingLeadMinutes else { return }
            defaults.set(meetingLeadMinutes.rawValue, forKey: Keys.meetingLeadMinutes)
            updateTicking()
        }
    }
    var meetingCountdownInNotch: Bool {
        didSet {
            guard oldValue != meetingCountdownInNotch else { return }
            defaults.set(meetingCountdownInNotch, forKey: Keys.meetingCountdownInNotch)
            updateTicking()
        }
    }
    private(set) var dismissedCountdownKeys: Set<String> = []

    private(set) var calendarAccess: AgendaAccess
    private(set) var remindersAccess: AgendaAccess
    private(set) var calendars: [AgendaCalendar] = []
    private(set) var reminderLists: [AgendaCalendar] = []
    private(set) var selectedCalendarIDs: Set<String>
    private(set) var selectedReminderListIDs: Set<String>
    private(set) var events: [AgendaEvent] = []
    private(set) var reminders: [AgendaReminder] = []
    private(set) var loadingCount = 0
    var statusMessage: String?
    var selectedDate: Date
    var visibleMonth: Date

    // MARK: Focus state

    private(set) var pomodoroConfig: AgendaPomodoroConfig
    private(set) var pomodoro: AgendaPomodoroState
    private(set) var timers: [AgendaTimer]
    private(set) var stopwatch: AgendaStopwatchState
    private(set) var history: [AgendaHistoryEntry]

    /// Ticking reference time so the UI can render live remaining values.
    private(set) var now: Date

    // MARK: Internals

    private let storage: AgendaStorage
    private let defaults: UserDefaults
    private let service: any AgendaCalendarServicing
    private let clock: @MainActor () -> Date
    private let openApplication: @MainActor (String) -> Bool

    nonisolated static let remindersBundleIdentifier = "com.apple.reminders"

    @ObservationIgnored private var started = false
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var eventReloadTask: Task<Void, Never>?
    @ObservationIgnored private var changeObserver: (any NSObjectProtocol)?

    private enum Keys {
        static let calendarEnabled = "agenda.calendarEnabled"
        static let remindersEnabled = "agenda.remindersEnabled"
        static let meetingAlerts = "agenda.meetingAlerts"
        static let reminderAlerts = "agenda.reminderAlerts"
        static let meetingLeadMinutes = "agenda.meetingLeadMinutes"
        static let meetingCountdownInNotch = "agenda.meetingCountdownInNotch"
        static let calendarSelection = "agenda.calendarSelection"
        static let calendarSelectionReady = "agenda.calendarSelectionReady"
        static let listSelection = "agenda.reminderListSelection"
        static let listSelectionReady = "agenda.reminderListSelectionReady"
    }

    // MARK: Init

    /// Parameterless init for `Hub`, with injectable storage, defaults, service
    /// and clock so tests never touch real calendars or the user's files.
    init(
        storageDirectory: URL? = nil,
        userDefaults: UserDefaults = .standard,
        service: (any AgendaCalendarServicing)? = nil,
        clock: (@MainActor () -> Date)? = nil,
        openApplication: (@MainActor (String) -> Bool)? = nil
    ) {
        let resolvedClock: @MainActor () -> Date = clock ?? { Date() }
        let resolvedService: any AgendaCalendarServicing = service ?? EventKitAgendaService()
        let storage = AgendaStorage(directory: storageDirectory ?? AgendaStorage.standardDirectory)
        let stored = storage.load()

        self.storage = storage
        self.defaults = userDefaults
        self.service = resolvedService
        self.clock = resolvedClock
        self.openApplication = openApplication ?? { ApplicationLauncher.open(bundleIdentifier: $0) }
        self.pomodoroConfig = stored.config
        self.pomodoro = stored.pomodoro
        self.timers = stored.timers
        self.stopwatch = stored.stopwatch
        self.history = stored.history
        let initialDate = resolvedClock()
        self.now = initialDate
        let calendar = Calendar.current
        self.selectedDate = calendar.startOfDay(for: initialDate)
        self.visibleMonth = Self.startOfMonth(for: initialDate, calendar: calendar)
        let eventsAccess = resolvedService.access(.events)
        let tasksAccess = resolvedService.access(.reminders)
        calendarAccess = eventsAccess
        remindersAccess = tasksAccess
        calendarEnabled = userDefaults.object(forKey: Keys.calendarEnabled) as? Bool
            ?? (eventsAccess.isGranted || userDefaults.bool(forKey: Keys.calendarSelectionReady))
        remindersEnabled = userDefaults.object(forKey: Keys.remindersEnabled) as? Bool
            ?? (tasksAccess.isGranted || userDefaults.bool(forKey: Keys.listSelectionReady))
        let legacyAlerts = userDefaults.bool(forKey: "dayAlerts")
        meetingAlerts = userDefaults.object(forKey: Keys.meetingAlerts) as? Bool ?? legacyAlerts
        reminderAlerts = userDefaults.object(forKey: Keys.reminderAlerts) as? Bool ?? legacyAlerts
        meetingLeadMinutes = MeetingLeadMinutes(rawValue: userDefaults.integer(forKey: Keys.meetingLeadMinutes)) ?? .five
        meetingCountdownInNotch = userDefaults.object(forKey: Keys.meetingCountdownInNotch) as? Bool ?? true
        self.selectedCalendarIDs = Self.selection(defaults: userDefaults, key: Keys.calendarSelection)
        self.selectedReminderListIDs = Self.selection(defaults: userDefaults, key: Keys.listSelection)
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        let date = clock()
        now = date

        refreshConnections()
        recover(at: date)
        observeStoreChanges()
        updateTicking()
        persist()
    }

    func stop() {
        guard started else { return }
        started = false
        tickTask?.cancel()
        tickTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        eventReloadTask?.cancel()
        eventReloadTask = nil
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
            self.changeObserver = nil
        }
        persist()
    }

    // MARK: Derived state

    var isLoading: Bool { loadingCount > 0 }

    var isActive: Bool {
        pomodoro.isRunning
            || stopwatch.isRunning
            || timers.contains { $0.isRunning }
            || activeMeetingCountdown(at: clock()) != nil
    }

    // Observe the tick so visible counters repaint. Read the clock for sub-tick actions.
    private var displayTime: Date {
        _ = now
        return clock()
    }
    var pomodoroRemaining: Double { pomodoro.remainingTime(at: displayTime) }

    var stopwatchElapsed: Double { stopwatch.elapsed(at: displayTime) }

    func remainingTime(of timer: AgendaTimer) -> Double {
        timer.remainingTime(at: displayTime)
    }

    var needsCalendarAccess: Bool { !calendarEnabled || !calendarAccess.isGranted }

    var needsReminderAccess: Bool { !remindersEnabled || !remindersAccess.isGranted }

    /// Stable default target for quick creation: first visible calendar by title.
    var preferredCalendarID: String? {
        calendars
            .filter { selectedCalendarIDs.contains($0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .first?.id
    }

    /// Stable default target list for quick creation.
    var preferredReminderListID: String? {
        reminderLists
            .filter { selectedReminderListIDs.contains($0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .first?.id
    }

    // MARK: Permissions

    func disconnect(_ kind: AgendaSourceKind) {
        switch kind {
        case .events:
            calendarEnabled = false
            defaults.set(false, forKey: Keys.calendarEnabled)
            calendars = []
            events = []
            updateTicking()
        case .reminders:
            remindersEnabled = false
            defaults.set(false, forKey: Keys.remindersEnabled)
            reminderLists = []
            reminders = []
        }
        statusMessage = nil
    }

    func connectCalendars() async {
        calendarEnabled = true
        defaults.set(true, forKey: Keys.calendarEnabled)
        calendarAccess = service.access(.events)
        if calendarAccess == .notDetermined { calendarAccess = await service.requestAccess(.events) }
        guard calendarEnabled else { return }
        guard !needsCalendarAccess else {
            reloadCalendars()
            statusMessage = AgendaError.accessDenied(.events).localizedDescription
            feedback("lock.fill", "Нет доступа к календарю", statusMessage ?? "")
            return
        }
        statusMessage = nil
        reloadCalendars()
        await reloadEvents()
        guard !needsCalendarAccess else { return }
        feedback("calendar.badge.checkmark", "Календарь подключён", "События загружены.")
    }

    func connectReminders() async {
        remindersEnabled = true
        defaults.set(true, forKey: Keys.remindersEnabled)
        remindersAccess = service.access(.reminders)
        if remindersAccess == .notDetermined { remindersAccess = await service.requestAccess(.reminders) }
        guard remindersEnabled else { return }
        guard !needsReminderAccess else {
            reloadReminderLists()
            statusMessage = AgendaError.accessDenied(.reminders).localizedDescription
            feedback("lock.fill", "Нет доступа к напоминаниям", statusMessage ?? "")
            return
        }
        statusMessage = nil
        reloadReminderLists()
        await reloadReminders()
        guard !needsReminderAccess else { return }
        feedback("checklist", "Напоминания подключены", "Список загружен.")
    }

    func openPrivacySettings(_ kind: AgendaSourceKind) {
        let anchor = kind == .events ? "Privacy_Calendars" : "Privacy_Reminders"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: Calendar selection

    func reloadCalendars() {
        guard !needsCalendarAccess else {
            calendars = []
            events = []
            return
        }
        calendars = service.calendars(.events)
        let ids = Set(calendars.map(\.id))
        guard !ids.isEmpty else {
            selectedCalendarIDs = []
            events = []
            return
        }
        if defaults.bool(forKey: Keys.calendarSelectionReady) {
            selectedCalendarIDs = Self.selection(defaults: defaults, key: Keys.calendarSelection).intersection(ids)
        } else {
            selectedCalendarIDs = ids
            defaults.set(true, forKey: Keys.calendarSelectionReady)
            defaults.set(Array(ids), forKey: Keys.calendarSelection)
        }
    }

    func reloadReminderLists() {
        guard !needsReminderAccess else {
            reminderLists = []
            reminders = []
            return
        }
        reminderLists = service.calendars(.reminders)
        let ids = Set(reminderLists.map(\.id))
        guard !ids.isEmpty else {
            selectedReminderListIDs = []
            reminders = []
            return
        }
        if defaults.bool(forKey: Keys.listSelectionReady) {
            selectedReminderListIDs = Self.selection(defaults: defaults, key: Keys.listSelection).intersection(ids)
        } else {
            selectedReminderListIDs = ids
            defaults.set(true, forKey: Keys.listSelectionReady)
            defaults.set(Array(ids), forKey: Keys.listSelection)
        }
    }

    func toggleCalendar(_ id: String) {
        if selectedCalendarIDs.contains(id) {
            selectedCalendarIDs.remove(id)
        } else {
            selectedCalendarIDs.insert(id)
        }
        saveSelection(selectedCalendarIDs, available: calendars, key: Keys.calendarSelection)
        Task { [weak self] in await self?.reloadEvents() }
    }

    func toggleReminderList(_ id: String) {
        if selectedReminderListIDs.contains(id) {
            selectedReminderListIDs.remove(id)
        } else {
            selectedReminderListIDs.insert(id)
        }
        saveSelection(selectedReminderListIDs, available: reminderLists, key: Keys.listSelection)
        Task { [weak self] in await self?.reloadReminders() }
    }

    // MARK: Loading

    func reloadEvents() async {
        guard !needsCalendarAccess else {
            events = []
            return
        }
        let ids = selectedCalendarIDs
        guard !ids.isEmpty else {
            events = []
            return
        }
        let calendar = Calendar.current
        let targetMonth = visibleMonth
        let (start, end) = Self.eventFetchWindow(
            today: clock(),
            visibleMonth: targetMonth,
            calendar: calendar
        )
        loadingCount += 1
        defer { loadingCount -= 1 }
        let loaded = await service.loadEvents(calendarIDs: ids, from: start, to: end)
        guard !Task.isCancelled,
              !needsCalendarAccess,
              ids == selectedCalendarIDs,
              calendar.isDate(visibleMonth, equalTo: targetMonth, toGranularity: .month) else {
            return
        }
        events = loaded.sorted { $0.start < $1.start }
        updateTicking()
    }

    // MARK: Calendar navigation & queries

    func events(on date: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(24 * 60 * 60)
        return events
            .filter { event in
                if event.end <= event.start {
                    return event.start >= dayStart && event.start < dayEnd
                }
                return event.start < dayEnd && event.end > dayStart
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay && !rhs.isAllDay
                }
                if lhs.start != rhs.start {
                    return lhs.start < rhs.start
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    func eventColors(on date: Date, calendar: Calendar = .current) -> [AgendaColor] {
        var colors: [AgendaColor] = []
        for event in events(on: date, calendar: calendar) {
            guard let color = event.color, !colors.contains(color) else { continue }
            colors.append(color)
            if colors.count == 3 { break }
        }
        return colors
    }

    func currentEvent(at date: Date? = nil) -> AgendaEvent? {
        let reference = date ?? displayTime
        return events.first { !$0.isAllDay && $0.start <= reference && $0.end > reference }
    }

    func activeMeetingCountdown(at date: Date? = nil) -> ActiveMeetingCountdown? {
        guard meetingAlerts, meetingCountdownInNotch, !needsCalendarAccess else { return nil }
        let reference = date ?? displayTime
        let lead = meetingLeadMinutes.seconds
        guard let next = events
            .filter({ event in
                !event.isAllDay
                    && event.start > reference
                    && event.start.timeIntervalSince(reference) <= lead
                    && !dismissedCountdownKeys.contains(Self.countdownKey(for: event))
            })
            .min(by: { $0.start < $1.start }) else {
            return nil
        }
        return ActiveMeetingCountdown(
            event: next,
            leadSeconds: lead,
            remaining: next.start.timeIntervalSince(reference)
        )
    }

    func dismissCountdown(for event: AgendaEvent) {
        dismissedCountdownKeys.insert(Self.countdownKey(for: event))
        updateTicking()
    }

    private static func countdownKey(for event: AgendaEvent) -> String {
        "\(event.id)-\(Int(event.start.timeIntervalSince1970))"
    }

    func selectDate(_ date: Date, calendar: Calendar = .current) {
        let normalized = calendar.startOfDay(for: date)
        let targetMonth = Self.startOfMonth(for: normalized, calendar: calendar)
        let monthChanged = !calendar.isDate(visibleMonth, equalTo: targetMonth, toGranularity: .month)
        selectedDate = normalized
        if monthChanged {
            visibleMonth = targetMonth
            scheduleEventReload()
        }
    }

    func shiftMonth(by months: Int, calendar: Calendar = .current) {
        guard months != 0 else { return }
        guard let shifted = calendar.date(byAdding: .month, value: months, to: visibleMonth) else { return }
        let targetMonth = Self.startOfMonth(for: shifted, calendar: calendar)
        let desiredDay = calendar.component(.day, from: selectedDate)
        let daysInMonth = calendar.range(of: .day, in: .month, for: targetMonth)?.count ?? 28
        var components = calendar.dateComponents([.year, .month], from: targetMonth)
        components.day = min(max(1, desiredDay), daysInMonth)
        let updatedSelection = calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? targetMonth

        visibleMonth = targetMonth
        selectedDate = updatedSelection
        scheduleEventReload()
    }

    func shiftWeek(by weeks: Int, calendar: Calendar = .current) {
        guard weeks != 0 else { return }
        guard let target = calendar.date(byAdding: .day, value: weeks * 7, to: selectedDate) else { return }
        selectDate(target, calendar: calendar)
    }

    func jumpToToday(calendar: Calendar = .current) {
        selectDate(clock(), calendar: calendar)
    }

    private func scheduleEventReload() {
        eventReloadTask?.cancel()
        eventReloadTask = Task { [weak self] in
            await self?.reloadEvents()
        }
    }

    private static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
        if let interval = calendar.dateInterval(of: .month, for: date) {
            return interval.start
        }
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    private static func eventFetchWindow(
        today: Date,
        visibleMonth: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date) {
        let todayStart = calendar.startOfDay(for: today)
        let todayPlus2Days = calendar.date(byAdding: .day, value: 2, to: todayStart)
            ?? todayStart.addingTimeInterval(2 * 24 * 60 * 60)

        let monthInterval = calendar.dateInterval(of: .month, for: visibleMonth)
        let monthStart = monthInterval?.start ?? startOfMonth(for: visibleMonth, calendar: calendar)
        let monthEnd = monthInterval?.end
            ?? calendar.date(byAdding: .month, value: 1, to: monthStart)
            ?? monthStart.addingTimeInterval(31 * 24 * 60 * 60)

        let monthStartBuffered = calendar.date(byAdding: .day, value: -7, to: monthStart)
            ?? monthStart.addingTimeInterval(-7 * 24 * 60 * 60)
        let monthEndBuffered = calendar.date(byAdding: .day, value: 7, to: monthEnd)
            ?? monthEnd.addingTimeInterval(7 * 24 * 60 * 60)

        // Union the buffered month window with today..+2d so Upcoming alerts keep working across months.
        return (min(monthStartBuffered, todayStart), max(monthEndBuffered, todayPlus2Days))
    }

    func reloadReminders() async {
        guard !needsReminderAccess else {
            reminders = []
            return
        }
        let ids = selectedReminderListIDs
        guard !ids.isEmpty else {
            reminders = []
            return
        }
        loadingCount += 1
        defer { loadingCount -= 1 }
        let loaded = await service.loadReminders(listIDs: ids)
        guard !Task.isCancelled, !needsReminderAccess, ids == selectedReminderListIDs else { return }
        reminders = loaded
    }

    // MARK: Events

    func join(_ event: AgendaEvent) {
        guard let url = event.meetingURL else {
            feedback("link.badge.plus", "Нет ссылки на встречу", event.title)
            return
        }
        if NSWorkspace.shared.open(url) {
            feedback("video.fill", "Открываю встречу", event.title)
        } else {
            feedback("exclamationmark.triangle", "Не удалось открыть ссылку", url.absoluteString)
        }
    }

    func createEvent(
        title: String,
        start: Date,
        minutes: Int = 30,
        calendarID: String? = nil,
        notes: String? = nil,
        urlString: String? = nil
    ) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            feedback("exclamationmark.triangle", "Нужно название", AgendaError.invalidTitle.localizedDescription)
            return
        }
        guard !needsCalendarAccess else {
            feedback("lock.fill", "Календарь не подключён", "Подключите календарь, чтобы создавать события.")
            return
        }
        let draft = AgendaEventDraft(
            title: trimmed,
            start: start,
            minutes: max(5, minutes),
            calendarID: calendarID ?? preferredCalendarID,
            notes: notes,
            urlString: urlString
        )
        do {
            try await service.saveEvent(draft)
            feedback("calendar.badge.plus", "Событие создано", trimmed)
            await reloadEvents()
        } catch {
            feedback("exclamationmark.triangle", "Не удалось создать событие", Self.message(for: error))
        }
    }

    // MARK: Reminders

    func complete(_ reminder: AgendaReminder) async {
        guard !needsReminderAccess else { return }
        do {
            try await service.completeReminder(id: reminder.id)
            feedback("checkmark.circle.fill", "Напоминание выполнено", reminder.title)
            await reloadReminders()
        } catch {
            feedback("exclamationmark.triangle", "Не удалось выполнить", Self.message(for: error))
        }
    }

    func openReminder(_ reminder: AgendaReminder) {
        if openApplication(Self.remindersBundleIdentifier) {
            feedback("checklist", "Открываю Напоминания", reminder.title)
        } else {
            feedback("exclamationmark.triangle", "Не удалось открыть Напоминания", reminder.title)
        }
    }

    func postpone(_ reminder: AgendaReminder, by postponement: AgendaPostponement) async {
        guard !needsReminderAccess else { return }
        let base = reminder.due ?? clock()
        let target = postponement.date(from: base)
        do {
            try await service.postponeReminder(id: reminder.id, to: target, calendar: .current)
            feedback(
                "clock.arrow.circlepath",
                "Напоминание отложено",
                "\(reminder.title) · \(AgendaFormat.reminderDue(target))"
            )
            await reloadReminders()
        } catch {
            feedback("exclamationmark.triangle", "Не удалось отложить", Self.message(for: error))
        }
    }

    func createReminder(title: String, due: Date? = nil, listID: String? = nil) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            feedback("exclamationmark.triangle", "Нужно название", AgendaError.invalidTitle.localizedDescription)
            return
        }
        guard !needsReminderAccess else {
            feedback("lock.fill", "Напоминания не подключены", "Подключите напоминания, чтобы их создавать.")
            return
        }
        let draft = AgendaReminderDraft(
            title: trimmed,
            due: due,
            listID: listID ?? preferredReminderListID
        )
        do {
            try await service.createReminder(draft)
            feedback("checklist", "Напоминание создано", trimmed)
            await reloadReminders()
        } catch {
            feedback("exclamationmark.triangle", "Не удалось создать напоминание", Self.message(for: error))
        }
    }

    // MARK: Pomodoro

    func updatePomodoroDurations(
        focusMinutes: Int,
        shortBreakMinutes: Int,
        longBreakMinutes: Int,
        cycles: Int? = nil
    ) {
        pomodoroConfig = AgendaPomodoroConfig(
            focus: Double(max(1, focusMinutes)) * 60,
            shortBreak: Double(max(1, shortBreakMinutes)) * 60,
            longBreak: Double(max(1, longBreakMinutes)) * 60,
            cyclesBeforeLongBreak: max(1, cycles ?? pomodoroConfig.cyclesBeforeLongBreak)
        )
        if !pomodoro.isRunning {
            pomodoro.remaining = pomodoroConfig.duration(for: pomodoro.phase)
        }
        persist()
    }

    func startPomodoro() {
        guard !pomodoro.isRunning else { return }
        let date = clock()
        advance(to: date)
        pomodoro.start(now: date, config: pomodoroConfig)
        feedback(
            pomodoro.phase.symbol,
            "\(pomodoro.phase.title) начат",
            AgendaFormat.countdown(pomodoro.remaining)
        )
        persist()
        updateTicking()
    }

    func resumePomodoro() {
        guard !pomodoro.isRunning else { return }
        let date = clock()
        advance(to: date)
        pomodoro.start(now: date, config: pomodoroConfig)
        feedback(pomodoro.phase.symbol, "\(pomodoro.phase.title) продолжен", AgendaFormat.countdown(pomodoro.remaining))
        persist()
        updateTicking()
    }

    func pausePomodoro() {
        guard pomodoro.isRunning else { return }
        let date = clock()
        advance(to: date)
        pomodoro.pause(now: date)
        feedback("pause.fill", "Пауза", "Осталось \(AgendaFormat.countdown(pomodoro.remaining))")
        persist()
        updateTicking()
    }

    func skipPomodoroPhase() {
        let date = clock()
        advance(to: date)
        let skipped = pomodoro.skipPhase(now: date, config: pomodoroConfig)
        feedback("forward.fill", "Фаза пропущена", "\(skipped.title) → \(pomodoro.phase.title)")
        persist()
        updateTicking()
    }

    func resetPomodoro() {
        pomodoro.reset(config: pomodoroConfig)
        feedback(
            "arrow.counterclockwise",
            "Помодоро сброшен",
            "Фокус \(AgendaFormat.minutes(pomodoroConfig.focus))"
        )
        persist()
        updateTicking()
    }

    // MARK: Countdown timers

    @discardableResult
    func addTimer(label: String, seconds: Double) -> AgendaTimer {
        let date = clock()
        advance(to: date)
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let timer = AgendaTimer(
            label: trimmed.isEmpty ? "Таймер \(timers.count + 1)" : trimmed,
            duration: seconds,
            now: date
        )
        timers.append(timer)
        feedback("timer", "Таймер запущен", "\(timer.label) · \(AgendaFormat.time(timer.duration))")
        persist()
        updateTicking()
        return timer
    }

    @discardableResult
    func addTimer(label: String, minutes: Int) -> AgendaTimer {
        addTimer(label: label, seconds: Double(max(1, minutes)) * 60)
    }

    func pauseTimer(_ id: UUID) {
        let date = clock()
        advance(to: date)
        guard let index = timers.firstIndex(where: { $0.id == id }), timers[index].isRunning else { return }
        timers[index].pause(now: date)
        feedback("pause.fill", "Таймер на паузе", timers[index].label)
        persist()
        updateTicking()
    }

    func resumeTimer(_ id: UUID) {
        let date = clock()
        advance(to: date)
        guard let index = timers.firstIndex(where: { $0.id == id }), !timers[index].isRunning else { return }
        timers[index].resume(now: date)
        feedback("play.fill", "Таймер продолжен", timers[index].label)
        persist()
        updateTicking()
    }

    func cancelTimer(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        let label = timers[index].label
        timers.remove(at: index)
        feedback("xmark.circle", "Таймер отменён", label)
        persist()
        updateTicking()
    }

    /// Silent removal used by the inline list.
    func deleteTimer(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        timers.remove(at: index)
        persist()
        updateTicking()
    }

    // MARK: Stopwatch

    func startStopwatch() {
        guard !stopwatch.isRunning else { return }
        let date = clock()
        advance(to: date)
        stopwatch.start(now: date)
        feedback("stopwatch", "Секундомер запущен", AgendaFormat.time(stopwatch.elapsed(at: date)))
        persist()
        updateTicking()
    }

    func pauseStopwatch() {
        guard stopwatch.isRunning else { return }
        let date = clock()
        stopwatch.pause(now: date)
        feedback("pause.fill", "Секундомер на паузе", AgendaFormat.time(stopwatch.accumulated))
        persist()
        updateTicking()
    }

    func lapStopwatch() {
        guard stopwatch.isRunning else { return }
        let date = clock()
        stopwatch.lap(at: date)
        let count = stopwatch.laps.count
        feedback("flag", "Круг \(count)", AgendaFormat.time(stopwatch.laps.last ?? 0))
        persist()
    }

    /// Saves the current run into history when it is long enough, then clears.
    func resetStopwatch() {
        let date = clock()
        let elapsed = stopwatch.elapsed(at: date)
        stopwatch.reset()
        if elapsed >= 1 {
            record(.stopwatch, title: "Секундомер", seconds: elapsed, at: date)
            feedback("stopwatch", "Секундомер сохранён", AgendaFormat.time(elapsed))
        } else {
            feedback("arrow.counterclockwise", "Секундомер сброшен", "Круги очищены")
        }
        persist()
        updateTicking()
    }

    func clearHistory() {
        history.removeAll()
        feedback("trash", "История очищена", "Список пуст")
        persist()
    }

    // MARK: Ticking

    /// Normalises state after a restart, records anything that expired while closed.
    private func recover(at date: Date) {
        var recovered: [String] = []

        let expiredTimers = timers.filter { timer in
            timer.isRunning && (timer.endDate.map { date >= $0 } ?? false)
        }
        if !expiredTimers.isEmpty {
            let ids = Set(expiredTimers.map(\.id))
            timers.removeAll { ids.contains($0.id) }
            for timer in expiredTimers {
                record(.timer, title: timer.label, seconds: timer.duration, at: date)
                recovered.append(timer.label)
            }
        }

        if let finished = pomodoro.recover(now: date, config: pomodoroConfig) {
            if finished == .focus {
                record(.pomodoro, title: "Фокус", seconds: pomodoroConfig.focus, at: date)
            }
            recovered.append(finished == .focus ? "Помодоро" : "Перерыв")
        }

        if !recovered.isEmpty {
            feedback(
                "clock.badge.checkmark",
                "Завершено без вас",
                recovered.joined(separator: ", ")
            )
        }
    }

    /// Deterministic one-second step: completes expired pomodoro/timers.
    func advance(to date: Date) {
        now = date
        var changed = false

        if pomodoro.isRunning, let end = pomodoro.endDate, date >= end {
            let finished = pomodoro.completePhase(now: date, config: pomodoroConfig)
            if finished == .focus {
                record(.pomodoro, title: "Фокус", seconds: pomodoroConfig.focus, at: date)
            }
            feedback(
                pomodoro.phase.symbol,
                finished == .focus ? "Фокус завершён" : "Перерыв закончен",
                "Дальше: \(pomodoro.phase.title) \(AgendaFormat.minutes(pomodoroConfig.duration(for: pomodoro.phase)))"
            )
            changed = true
        }

        let expired = timers.filter { timer in
            timer.isRunning && (timer.endDate.map { date >= $0 } ?? false)
        }
        if !expired.isEmpty {
            let ids = Set(expired.map(\.id))
            timers.removeAll { ids.contains($0.id) }
            for timer in expired {
                record(.timer, title: timer.label, seconds: timer.duration, at: date)
            }
            if expired.count == 1, let timer = expired.first {
                feedback("bell.badge.fill", "Таймер завершён", timer.label)
            } else {
                feedback("bell.badge.fill", "Таймеры завершены", expired.map(\.label).joined(separator: ", "))
            }
            changed = true
        }

        if changed {
            persist()
        }
        updateTicking()
    }

    /// Runs a 1-second loop only while started and something is counting.
    private func updateTicking() {
        guard started else { return }
        guard isActive else {
            tickTask?.cancel()
            tickTask = nil
            return
        }
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.advance(to: self.clock())
            }
        }
    }

    // MARK: EventKit change observation

    private func observeStoreChanges() {
        guard changeObserver == nil else { return }
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshConnections()
            }
        }
    }

    func refreshConnections() {
        guard started else { return }
        calendarAccess = service.access(.events)
        remindersAccess = service.access(.reminders)
        if !needsCalendarAccess && statusMessage == AgendaError.accessDenied(.events).localizedDescription
            || !needsReminderAccess && statusMessage == AgendaError.accessDenied(.reminders).localizedDescription {
            statusMessage = nil
        }
        reloadCalendars()
        reloadReminderLists()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.reloadEvents()
            await self.reloadReminders()
        }
    }

    // MARK: Persistence

    private func persist() {
        storage.save(
            AgendaStoredState(
                config: pomodoroConfig,
                pomodoro: pomodoro,
                timers: timers,
                stopwatch: stopwatch,
                history: history
            )
        )
    }

    private func record(
        _ kind: AgendaHistoryEntry.Kind,
        title: String,
        seconds: Double,
        at date: Date
    ) {
        let entry = AgendaHistoryEntry(
            kind: kind,
            title: title,
            seconds: max(0, seconds),
            finishedAt: date
        )
        history.insert(entry, at: 0)
        if history.count > 80 {
            history.removeLast(history.count - 80)
        }
    }

    private func saveSelection(_ selected: Set<String>, available: [AgendaCalendar], key: String) {
        // A temporarily unavailable account must survive edits to the visible sources.
        let missing = Self.selection(defaults: defaults, key: key).subtracting(available.map(\.id))
        defaults.set(Array(selected.union(missing)), forKey: key)
    }

    private static func selection(defaults: UserDefaults, key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    private static func message(for error: Error) -> String {
        if let agendaError = error as? AgendaError {
            return agendaError.localizedDescription
        }
        return error.localizedDescription
    }
}
