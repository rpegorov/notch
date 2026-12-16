import AppKit
import Observation

struct UpcomingItem: Equatable {
    let kind: AgendaSourceKind
    let key: String
    let due: Date
    let latest: Date
    let card: Activity

    static func plan(
        events: [AgendaEvent],
        reminders: [AgendaReminder],
        now: Date,
        leadSeconds: TimeInterval = 300
    ) -> [Self] {
        let lead = max(60, leadSeconds)
        let meetings = events.compactMap { event -> Self? in
            guard !event.isAllDay, event.start > now else { return nil }
            let key = "event-\(event.id)-\(event.start.timeIntervalSince1970)"
            return Self(
                kind: .events,
                key: key,
                due: event.start.addingTimeInterval(-lead),
                latest: event.start,
                card: Activity(
                    symbol: "calendar",
                    title: event.title,
                    detail: event.start.formatted(date: .omitted, time: .shortened) + " · " + event.calendarTitle,
                    section: .day,
                    priority: 2,
                    source: key,
                    bundleIdentifier: NotificationApplication.calendar
                )
            )
        }
        let tasks = reminders.compactMap { reminder -> Self? in
            guard let due = reminder.due, due.addingTimeInterval(60) > now else { return nil }
            let key = "task-\(reminder.id)-\(due.timeIntervalSince1970)"
            return Self(kind: .reminders, key: key, due: due, latest: due.addingTimeInterval(60),
                        card: Activity(symbol: "checklist", title: reminder.title, detail: reminder.listTitle,
                                       section: .day, priority: 2, source: key,
                                       bundleIdentifier: NotificationApplication.reminders))
        }
        return (meetings + tasks).sorted { $0.due < $1.due }
    }
}

@MainActor final class Upcoming: NSObject {
    private let agenda: AgendaModel
    private let surface: Surface
    private var seen: [String: Date] = [:]
    private var timer: Task<Void, Never>?
    private var isRunning = false
    var onAlert: ((AlertSoundCategory) -> Void)?
    init(agenda: AgendaModel, surface: Surface) {
        self.agenda = agenda
        self.surface = surface
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reload),
            name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload),
            name: .NSCalendarDayChanged, object: nil)
        observe()
    }

    @objc private nonisolated func reload() {
        // Calendar day changes can be posted from a background queue.
        Task { @MainActor [weak self] in
            guard let self, self.isRunning else { return }
            self.agenda.advance(to: Date())
            self.agenda.refreshConnections()
        }
    }

    private func observe() {
        guard isRunning else { return }
        let items = withObservationTracking {
            let _ = agenda.meetingAlerts
            let _ = agenda.meetingCountdownInNotch
            let _ = agenda.reminderAlerts
            return UpcomingItem.plan(
                events: agenda.events,
                reminders: agenda.reminders,
                now: Date(),
                leadSeconds: agenda.meetingLeadMinutes.seconds
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        timer?.cancel()
        timer = Task { [weak self] in
            for item in items {
                let delta = min(31_536_000, item.due.timeIntervalSinceNow)
                if delta > 0 { try? await Task.sleep(for: .seconds(delta)) }
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                seen = seen.filter { $0.value > now }
                guard item.due <= now, now < item.latest, seen[item.key] == nil else { continue }
                seen[item.key] = item.latest
                switch item.kind {
                case .events:
                    if agenda.meetingAlerts && !agenda.needsCalendarAccess {
                        agenda.advance(to: now)
                        surface.receive(item.card)
                        onAlert?(.calendar)
                    }
                case .reminders:
                    if agenda.reminderAlerts && !agenda.needsReminderAccess {
                        surface.receive(item.card)
                        onAlert?(.reminders)
                    }
                }
            }
        }
    }

    func stop() {
        isRunning = false
        timer?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
}
