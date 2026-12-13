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
}
