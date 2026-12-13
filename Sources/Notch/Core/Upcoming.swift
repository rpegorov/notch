import AppKit
import Observation

struct UpcomingItem: Equatable {
    let kind: AgendaSourceKind
    let key: String
    let due: Date
    let latest: Date
    let card: Activity

    static func plan(events: [AgendaEvent], reminders: [AgendaReminder], now: Date) -> [Self] {
        let meetings = events.compactMap { event -> Self? in
            guard !event.isAllDay, event.start > now else { return nil }
            let key = "event-\(event.id)-\(event.start.timeIntervalSince1970)"
            return Self(kind: .events, key: key, due: event.start.addingTimeInterval(-300), latest: event.start,
                        card: Activity(symbol: "calendar", title: event.title,
                                       detail: event.start.formatted(date: .omitted, time: .shortened) + " · " + event.calendarTitle,
                                       section: .day, priority: 2, source: key))
        }
        let tasks = reminders.compactMap { reminder -> Self? in
            guard let due = reminder.due, due.addingTimeInterval(60) > now else { return nil }
            let key = "task-\(reminder.id)-\(due.timeIntervalSince1970)"
            return Self(kind: .reminders, key: key, due: due, latest: due.addingTimeInterval(60),
                        card: Activity(symbol: "checklist", title: reminder.title, detail: reminder.listTitle,
                                       section: .day, priority: 2, source: key))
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

    @objc private func reload() {
        agenda.advance(to: Date())
        agenda.refreshConnections()
    }

    private func observe() {
        guard isRunning else { return }
        let items = withObservationTracking {
            UpcomingItem.plan(events: agenda.events, reminders: agenda.reminders, now: Date())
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
                let enabled = switch item.kind {
                case .events: agenda.meetingAlerts && !agenda.needsCalendarAccess
                case .reminders: agenda.reminderAlerts && !agenda.needsReminderAccess
                }
                if enabled { surface.receive(item.card) }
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
