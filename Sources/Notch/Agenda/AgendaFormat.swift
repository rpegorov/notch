import Foundation

/// Russian formatting shared by the day panel and feedback strings.
enum AgendaFormat {
    private static let locale = Locale(identifier: "ru_RU")

    /// Stopwatch / elapsed style: 0:07, 4:05, 1:02:03.
    nonisolated static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainder)
        }
        return String(format: "%d:%02d", minutes, remainder)
    }

    /// Countdown style, rounded up so 24:59.2 still reads 25:00.
    nonisolated static func countdown(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        return time(seconds.rounded(.up))
    }

    /// Short human duration for badges and feedback: 25 мин.
    nonisolated static func minutes(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 мин" }
        return "\(Int((seconds / 60).rounded())) мин"
    }

    nonisolated static func timeOfDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }

    nonisolated static func shortDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    nonisolated static func dayLabel(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Сегодня" }
        if calendar.isDateInTomorrow(date) { return "Завтра" }
        return shortDate(date)
    }

    nonisolated static func timeRange(_ event: AgendaEvent) -> String {
        if event.isAllDay { return "Весь день" }
        return "\(timeOfDay(event.start)) – \(timeOfDay(event.end))"
    }

    nonisolated static func reminderDue(_ date: Date, calendar: Calendar = .current) -> String {
        "\(dayLabel(date, calendar: calendar)), \(timeOfDay(date))"
    }

    nonisolated static func historyStamp(_ date: Date, calendar: Calendar = .current) -> String {
        "\(dayLabel(date, calendar: calendar)) \(timeOfDay(date))"
    }
}
