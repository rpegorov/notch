import AppKit
import EventKit
import Foundation

/// The calendar/reminders operations the agenda model needs.
/// Tests inject a stub so no test ever touches real personal data.
@MainActor
protocol AgendaCalendarServicing: AnyObject {
    func access(_ kind: AgendaSourceKind) -> AgendaAccess
    func requestAccess(_ kind: AgendaSourceKind) async -> AgendaAccess
    func calendars(_ kind: AgendaSourceKind) -> [AgendaCalendar]
    func loadEvents(calendarIDs: Set<String>, from: Date, to: Date) async -> [AgendaEvent]
    func loadReminders(listIDs: Set<String>) async -> [AgendaReminder]
    func saveEvent(_ draft: AgendaEventDraft) async throws
    func completeReminder(id: String) async throws
    func postponeReminder(id: String, to date: Date, calendar: Calendar) async throws
    func createReminder(_ draft: AgendaReminderDraft) async throws
}

/// Real EventKit implementation. Permission prompts only happen when the model
/// explicitly asks for access; constructing this service never prompts.
@MainActor
final class EventKitAgendaService: AgendaCalendarServicing {
    private let store = EKEventStore()

    // MARK: Access

    func access(_ kind: AgendaSourceKind) -> AgendaAccess {
        Self.map(EKEventStore.authorizationStatus(for: kind.entityType))
    }

    func requestAccess(_ kind: AgendaSourceKind) async -> AgendaAccess {
        do {
            switch kind {
            case .events:
                _ = try await store.requestFullAccessToEvents()
            case .reminders:
                _ = try await store.requestFullAccessToReminders()
            }
        } catch {
            return access(kind)
        }
        return access(kind)
    }

    // MARK: Calendars

    func calendars(_ kind: AgendaSourceKind) -> [AgendaCalendar] {
        store.calendars(for: kind.entityType)
            .map { calendar in
                AgendaCalendar(
                    id: calendar.calendarIdentifier,
                    title: calendar.title,
                    color: Self.color(from: calendar),
                    kind: kind
                )
            }
            .filter { !$0.id.isEmpty }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Events

    func loadEvents(calendarIDs: Set<String>, from: Date, to: Date) async -> [AgendaEvent] {
        // An explicit empty selection must show nothing: EventKit treats
        // `calendars: nil` as "all calendars", which would be a privacy surprise.
        guard !calendarIDs.isEmpty else { return [] }
        let available = store.calendars(for: .event)
        let selected = available.filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty else { return [] }

        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: selected)
        return store.events(matching: predicate)
            .compactMap { event in
                guard let start = event.startDate else { return nil }
                let end = event.endDate ?? start
                let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return AgendaEvent(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: title.isEmpty ? "Без названия" : title,
                    start: start,
                    end: end,
                    isAllDay: event.isAllDay,
                    location: event.location?.nilIfBlank,
                    notes: event.notes?.nilIfBlank,
                    calendarTitle: event.calendar?.title ?? "",
                    color: event.calendar.flatMap(Self.color(from:)),
                    url: event.url,
                    meetingURL: AgendaMeetingLink.resolve(
                        eventURL: event.url,
                        location: event.location,
                        notes: event.notes
                    )
                )
            }
            .sorted { $0.start < $1.start }
    }

    // MARK: Reminders

    func loadReminders(listIDs: Set<String>) async -> [AgendaReminder] {
        // Never fall back to every list when the user selected none.
        guard !listIDs.isEmpty else { return [] }
        let available = store.calendars(for: .reminder)
        let selected = available.filter { listIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty else { return [] }

        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: selected
        )
        let fetched: [AgendaReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let mapped = (reminders ?? []).map(Self.agendaReminder(from:))
                continuation.resume(returning: mapped)
            }
        }
        return fetched.sorted(by: Self.reminderOrder)
    }

    private nonisolated static func agendaReminder(from reminder: EKReminder) -> AgendaReminder {
        let title = reminder.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AgendaReminder(
            id: reminder.calendarItemIdentifier,
            title: title.isEmpty ? "Без названия" : title,
            due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
            priority: Int(reminder.priority),
            listTitle: reminder.calendar?.title ?? "",
            notes: reminder.notes?.nilIfBlank
        )
    }

    private static func reminderOrder(_ lhs: AgendaReminder, _ rhs: AgendaReminder) -> Bool {
        switch (lhs.due, rhs.due) {
        case let (left?, right?):
            return left < right
        case (nil, .some):
            return false
        case (.some, nil):
            return true
        case (nil, nil):
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: Mutations

    func saveEvent(_ draft: AgendaEventDraft) async throws {
        guard access(.events).isGranted else { throw AgendaError.accessDenied(.events) }
        guard let calendar = targetCalendar(for: draft.calendarID) else { throw AgendaError.calendarMissing }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.start.addingTimeInterval(draft.duration)
        event.notes = draft.notes?.nilIfBlank
        event.location = draft.location?.nilIfBlank
        if let urlString = draft.urlString?.nilIfBlank, let url = URL(string: urlString), AgendaMeetingLink.isHTTP(url) {
            event.url = url
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw AgendaError.saveFailed(error.localizedDescription)
        }
    }

    func completeReminder(id: String) async throws {
        guard access(.reminders).isGranted else { throw AgendaError.accessDenied(.reminders) }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw AgendaError.itemMissing
        }
        reminder.isCompleted = true
        reminder.completionDate = Date()
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw AgendaError.saveFailed(error.localizedDescription)
        }
    }

    func postponeReminder(id: String, to date: Date, calendar: Calendar) async throws {
        guard access(.reminders).isGranted else { throw AgendaError.accessDenied(.reminders) }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw AgendaError.itemMissing
        }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = parts.year
        components.month = parts.month
        components.day = parts.day
        components.hour = parts.hour
        components.minute = parts.minute
        components.second = 0
        reminder.dueDateComponents = components
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw AgendaError.saveFailed(error.localizedDescription)
        }
    }

    func createReminder(_ draft: AgendaReminderDraft) async throws {
        guard access(.reminders).isGranted else { throw AgendaError.accessDenied(.reminders) }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = targetList(for: draft.listID) ?? store.defaultCalendarForNewReminders()
        guard reminder.calendar != nil else { throw AgendaError.calendarMissing }
        reminder.title = draft.title
        reminder.notes = draft.notes?.nilIfBlank
        if let due = draft.due {
            let calendar = Calendar.current
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            var components = DateComponents()
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            components.year = parts.year
            components.month = parts.month
            components.day = parts.day
            components.hour = parts.hour
            components.minute = parts.minute
            reminder.dueDateComponents = components
        }
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw AgendaError.saveFailed(error.localizedDescription)
        }
    }

    // MARK: Helpers

    private func targetCalendar(for id: String?) -> EKCalendar? {
        if let id, let calendar = store.calendar(withIdentifier: id) {
            return calendar
        }
        return store.defaultCalendarForNewEvents
    }

    private func targetList(for id: String?) -> EKCalendar? {
        if let id, let calendar = store.calendar(withIdentifier: id) {
            return calendar
        }
        return nil
    }

    private static func map(_ status: EKAuthorizationStatus) -> AgendaAccess {
        switch status {
        case .fullAccess: .granted
        case .denied: .denied
        case .restricted: .restricted
        case .writeOnly: .writeOnly
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    private static func color(from calendar: EKCalendar) -> AgendaColor? {
        guard let cgColor = calendar.cgColor,
              let color = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB)
        else { return nil }
        return AgendaColor(
            red: Double(color.redComponent),
            green: Double(color.greenComponent),
            blue: Double(color.blueComponent)
        )
    }
}

private extension AgendaSourceKind {
    var entityType: EKEntityType {
        switch self {
        case .events: .event
        case .reminders: .reminder
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
