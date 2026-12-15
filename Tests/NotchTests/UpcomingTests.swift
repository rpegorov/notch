import Foundation
import Testing
@testable import Notch

@Test func upcomingSkipsExpiredAndAllDayEvents() {
    let now = Date(timeIntervalSinceReferenceDate: 1_000)
    func event(_ offset: Double, allDay: Bool = false) -> AgendaEvent {
        .init(id: String(offset), title: "Meeting", start: now.addingTimeInterval(offset),
              end: now.addingTimeInterval(offset + 1800), isAllDay: allDay, location: nil, notes: nil,
              calendarTitle: "Work", color: nil, url: nil, meetingURL: nil)
    }
    let reminders = [AgendaReminder(id: "a", title: "A", due: now.addingTimeInterval(20),
                                   priority: 1, listTitle: "Home", notes: nil)]
    let items = UpcomingItem.plan(events: [event(-10), event(360), event(600, allDay: true)],
                                  reminders: reminders, now: now)
    #expect(items.map(\.due) == [now.addingTimeInterval(20), now.addingTimeInterval(60)])
    #expect(items.map(\.card.title) == ["A", "Meeting"])
    #expect(items.map(\.card.bundleIdentifier) == ["com.apple.reminders", "com.apple.iCal"])
}

@Test func upcomingRespectsConfigurableLeadTime() {
    let now = Date(timeIntervalSinceReferenceDate: 2_000)
    let event = AgendaEvent(
        id: "ev-lead",
        title: "Синк",
        start: now.addingTimeInterval(900),
        end: now.addingTimeInterval(2700),
        isAllDay: false,
        location: nil,
        notes: nil,
        calendarTitle: "Работа",
        color: nil,
        url: nil,
        meetingURL: nil
    )

    let five = UpcomingItem.plan(events: [event], reminders: [], now: now, leadSeconds: MeetingLeadMinutes.five.seconds)
    let ten = UpcomingItem.plan(events: [event], reminders: [], now: now, leadSeconds: MeetingLeadMinutes.ten.seconds)
    let fifteen = UpcomingItem.plan(events: [event], reminders: [], now: now, leadSeconds: MeetingLeadMinutes.fifteen.seconds)

    #expect(five.first?.due == now.addingTimeInterval(600))
    #expect(ten.first?.due == now.addingTimeInterval(300))
    #expect(fifteen.first?.due == now)
}

@Test func notificationApplicationMapsProviderNames() {
    #expect(NotificationApplication.bundleIdentifier(forProvider: "Orca") == "com.stablyai.orca")
    #expect(NotificationApplication.bundleIdentifier(forProvider: "T3 Code") == "com.t3tools.t3code")
    #expect(NotificationApplication.bundleIdentifier(forProvider: "claude") == nil)
}
