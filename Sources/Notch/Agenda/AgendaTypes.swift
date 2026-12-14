import Foundation

/// Lead time before a meeting when the countdown timer and alert activate.
enum MeetingLeadMinutes: Int, CaseIterable, Identifiable, Codable, Sendable {
    case five = 5
    case ten = 10
    case fifteen = 15

    var id: Int { rawValue }
    var title: String { "\(rawValue) мин" }
    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
}

/// Active meeting countdown displayed inside the closed notch before start.
struct ActiveMeetingCountdown: Equatable, Sendable {
    let event: AgendaEvent
    let leadSeconds: TimeInterval
    let remaining: TimeInterval

    var key: String {
        "\(event.id)-\(Int(event.start.timeIntervalSince1970))"
    }

    var progress: Double {
        min(1, max(0, remaining / max(1, leadSeconds)))
    }

    var isUrgent: Bool {
        remaining <= 120
    }

    var countdownText: String {
        AgendaFormat.countdown(remaining)
    }
}

/// Access state for one EventKit source.
enum AgendaAccess: String, Sendable {
    case notDetermined
    case granted
    case denied
    case restricted
    case writeOnly

    var isGranted: Bool { self == .granted }
}

/// The two EventKit sources the agenda owns.
enum AgendaSourceKind: String, Sendable {
    case events
    case reminders
}

/// Platform independent RGB color of an EventKit calendar.
struct AgendaColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
}

/// A calendar or reminder list the user can show in the panel.
struct AgendaCalendar: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let color: AgendaColor?
    let kind: AgendaSourceKind
}

/// One calendar event prepared for display.
struct AgendaEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    let calendarTitle: String
    let color: AgendaColor?
    let url: URL?
    let meetingURL: URL?
}

/// One open reminder prepared for display.
struct AgendaReminder: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let due: Date?
    let priority: Int
    let listTitle: String
    let notes: String?
}

/// Values needed to create a real event.
struct AgendaEventDraft: Equatable, Sendable {
    var title: String
    var start: Date
    var minutes: Int
    var calendarID: String?
    var notes: String?
    var location: String?
    var urlString: String?

    init(
        title: String,
        start: Date,
        minutes: Int = 30,
        calendarID: String? = nil,
        notes: String? = nil,
        location: String? = nil,
        urlString: String? = nil
    ) {
        self.title = title
        self.start = start
        self.minutes = minutes
        self.calendarID = calendarID
        self.notes = notes
        self.location = location
        self.urlString = urlString
    }

    var duration: Double { Double(max(1, minutes)) * 60 }
}

/// Values needed to create a real reminder.
struct AgendaReminderDraft: Equatable, Sendable {
    var title: String
    var due: Date?
    var listID: String?
    var notes: String?

    init(title: String, due: Date? = nil, listID: String? = nil, notes: String? = nil) {
        self.title = title
        self.due = due
        self.listID = listID
        self.notes = notes
    }
}

/// Errors surfaced to the user as Russian feedback.
enum AgendaError: LocalizedError, Sendable {
    case accessDenied(AgendaSourceKind)
    case calendarMissing
    case itemMissing
    case invalidTitle
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied(.events):
            "Нет доступа к календарю. Разрешите Notch доступ в Системных настройках."
        case .accessDenied(.reminders):
            "Нет доступа к напоминаниям. Разрешите Notch доступ в Системных настройках."
        case .calendarMissing:
            "Не найден календарь для сохранения."
        case .itemMissing:
            "Элемент больше не существует в Календаре."
        case .invalidTitle:
            "Введите название."
        case .saveFailed(let reason):
            "Календарь вернул ошибку: \(reason)"
        }
    }
}
