import AppKit
import Foundation
import Observation

/// Lane D model: real calendar/reminders through EventKit plus pomodoro,
/// concurrent countdown timers and a stopwatch that survive an app restart.
@MainActor @Observable final class AgendaModel {
    var feedback: Feedback = { _, _, _ in }

    // MARK: Calendar and reminders state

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

    @ObservationIgnored private var started = false
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var changeObserver: (any NSObjectProtocol)?

    private enum Keys {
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
        clock: (@MainActor () -> Date)? = nil
    ) {
        let resolvedClock: @MainActor () -> Date = clock ?? { Date() }
        let resolvedService: any AgendaCalendarServicing = service ?? EventKitAgendaService()
        let storage = AgendaStorage(directory: storageDirectory ?? AgendaStorage.standardDirectory)
        let stored = storage.load()

        self.storage = storage
        self.defaults = userDefaults
        self.service = resolvedService
        self.clock = resolvedClock
        self.pomodoroConfig = stored.config
        self.pomodoro = stored.pomodoro
        self.timers = stored.timers
        self.stopwatch = stored.stopwatch
        self.history = stored.history
        self.now = resolvedClock()
        self.calendarAccess = resolvedService.access(.events)
        self.remindersAccess = resolvedService.access(.reminders)
        self.selectedCalendarIDs = Self.selection(defaults: userDefaults, key: Keys.calendarSelection)
        self.selectedReminderListIDs = Self.selection(defaults: userDefaults, key: Keys.listSelection)
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        let date = clock()
        now = date

        calendarAccess = service.access(.events)
        remindersAccess = service.access(.reminders)
        reloadCalendars()
        reloadReminderLists()
        recover(at: date)
        observeStoreChanges()

        if calendarAccess.isGranted || remindersAccess.isGranted {
            refreshTask?.cancel()
            refreshTask = Task { [weak self] in
                guard let self else { return }
                if self.calendarAccess.isGranted {
                    await self.reloadEvents()
                }
                if self.remindersAccess.isGranted {
                    await self.reloadReminders()
                }
            }
        }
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

    var needsCalendarAccess: Bool { !calendarAccess.isGranted }

    var needsReminderAccess: Bool { !remindersAccess.isGranted }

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

    func connectCalendars() async {
        calendarAccess = await service.requestAccess(.events)
        guard calendarAccess.isGranted else {
            statusMessage = AgendaError.accessDenied(.events).localizedDescription
            feedback("lock.fill", "Нет доступа к календарю", statusMessage ?? "")
            return
        }
        statusMessage = nil
        reloadCalendars()
        await reloadEvents()
        feedback("calendar.badge.checkmark", "Календарь подключён", "События загружены.")
    }

    func connectReminders() async {
        remindersAccess = await service.requestAccess(.reminders)
        guard remindersAccess.isGranted else {
            statusMessage = AgendaError.accessDenied(.reminders).localizedDescription
            feedback("lock.fill", "Нет доступа к напоминаниям", statusMessage ?? "")
            return
        }
        statusMessage = nil
        reloadReminderLists()
        await reloadReminders()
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
        guard calendarAccess.isGranted else {
            calendars = []
            return
        }
        calendars = service.calendars(.events)
        let ids = Set(calendars.map(\.id))
        guard !ids.isEmpty else { return }
        if defaults.bool(forKey: Keys.calendarSelectionReady) {
            selectedCalendarIDs.formIntersection(ids)
        } else {
            selectedCalendarIDs = ids
            defaults.set(true, forKey: Keys.calendarSelectionReady)
            persistSelection()
        }
    }

    func reloadReminderLists() {
        guard remindersAccess.isGranted else {
            reminderLists = []
            return
        }
        reminderLists = service.calendars(.reminders)
        let ids = Set(reminderLists.map(\.id))
        guard !ids.isEmpty else { return }
        if defaults.bool(forKey: Keys.listSelectionReady) {
            selectedReminderListIDs.formIntersection(ids)
        } else {
            selectedReminderListIDs = ids
            defaults.set(true, forKey: Keys.listSelectionReady)
            persistSelection()
        }
    }

    func toggleCalendar(_ id: String) {
        if selectedCalendarIDs.contains(id) {
            selectedCalendarIDs.remove(id)
        } else {
            selectedCalendarIDs.insert(id)
        }
        persistSelection()
        Task { [weak self] in await self?.reloadEvents() }
    }

    func toggleReminderList(_ id: String) {
        if selectedReminderListIDs.contains(id) {
            selectedReminderListIDs.remove(id)
        } else {
            selectedReminderListIDs.insert(id)
        }
        persistSelection()
        Task { [weak self] in await self?.reloadReminders() }
    }

    // MARK: Loading

    func reloadEvents() async {
        guard calendarAccess.isGranted else {
            events = []
            return
        }
        let ids = selectedCalendarIDs
        guard !ids.isEmpty else {
            events = []
            return
        }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: clock())
        let end = calendar.date(byAdding: .day, value: 2, to: start)
            ?? start.addingTimeInterval(2 * 24 * 60 * 60)
        loadingCount += 1
        defer { loadingCount -= 1 }
        let loaded = await service.loadEvents(calendarIDs: ids, from: start, to: end)
        guard !Task.isCancelled, ids == selectedCalendarIDs else { return }
        events = loaded.sorted { $0.start < $1.start }
    }

    func reloadReminders() async {
        guard remindersAccess.isGranted else {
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
        guard !Task.isCancelled, ids == selectedReminderListIDs else { return }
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
        guard calendarAccess.isGranted else {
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
        do {
            try await service.completeReminder(id: reminder.id)
            feedback("checkmark.circle.fill", "Напоминание выполнено", reminder.title)
            await reloadReminders()
        } catch {
            feedback("exclamationmark.triangle", "Не удалось выполнить", Self.message(for: error))
        }
    }

    func postpone(_ reminder: AgendaReminder, by postponement: AgendaPostponement) async {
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
        guard remindersAccess.isGranted else {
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
                self?.handleStoreChange()
            }
        }
    }

    private func handleStoreChange() {
        guard started else { return }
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

    private func persistSelection() {
        defaults.set(Array(selectedCalendarIDs), forKey: Keys.calendarSelection)
        defaults.set(Array(selectedReminderListIDs), forKey: Keys.listSelection)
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
