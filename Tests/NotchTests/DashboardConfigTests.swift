import Foundation
import Testing
@testable import Notch

private func makeDashboardDefaults() -> (UserDefaults, String) {
    let suite = "NotchDashboardConfigTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (defaults, suite)
}

@Suite("DashboardConfig")
@MainActor
struct DashboardConfigTests {
    @Test func defaultsAndMetadata() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        #expect(config.order == [.notifications, .music, .calendar, .agenda])
        #expect(config.enabled == Set(DashboardWidget.allCases))
        #expect(config.activeWidgets == [.notifications, .music, .calendar, .agenda])
        #expect(config.calendarMode == .week)
        #expect(config.hideTransientHUDInNotifications)
        #expect(config.showRemindersInAgenda)
        #expect(config.showPastEvents)

        #expect(DashboardWidget.notifications.title == "Уведомления")
        #expect(DashboardWidget.notifications.symbol == "bell")
        #expect(DashboardWidget.music.title == "Музыка")
        #expect(DashboardWidget.music.symbol == "music.note")
        #expect(DashboardWidget.calendar.title == "Календарь")
        #expect(DashboardWidget.calendar.symbol == "calendar")
        #expect(DashboardWidget.agenda.title == "Встречи и дела")
        #expect(DashboardWidget.agenda.symbol == "checklist")

        #expect(CalendarDisplayMode.week.title == "Неделя")
        #expect(CalendarDisplayMode.week.shortTitle == "Нед")
        #expect(CalendarDisplayMode.month.title == "Месяц")
        #expect(CalendarDisplayMode.month.shortTitle == "Мес")
    }

    @Test func persistenceRoundTrip() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let initial = DashboardConfig(defaults: defaults)
        initial.move(.agenda, by: -2)
        initial.setEnabled(.music, false)
        initial.calendarMode = .month
        initial.hideTransientHUDInNotifications = false
        initial.showRemindersInAgenda = false
        initial.showPastEvents = false

        let reloaded = DashboardConfig(defaults: defaults)
        #expect(reloaded.order == [.notifications, .agenda, .music, .calendar])
        #expect(reloaded.enabled == [.notifications, .calendar, .agenda])
        #expect(reloaded.activeWidgets == [.notifications, .agenda, .calendar])
        #expect(reloaded.calendarMode == .month)
        #expect(!reloaded.hideTransientHUDInNotifications)
        #expect(!reloaded.showRemindersInAgenda)
        #expect(!reloaded.showPastEvents)
    }

    @Test func cannotDisableLastRemainingWidget() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        var layoutChanges = 0
        config.onLayoutChange = { layoutChanges += 1 }

        config.setEnabled(.notifications, false)
        config.setEnabled(.music, false)
        config.setEnabled(.calendar, false)
        #expect(config.activeWidgets == [.agenda])
        #expect(layoutChanges == 3)

        config.setEnabled(.agenda, false)
        #expect(config.isEnabled(.agenda))
        #expect(config.activeWidgets == [.agenda])
        #expect(layoutChanges == 3, "blocking last widget disable must not trigger layout change")

        let reloaded = DashboardConfig(defaults: defaults)
        #expect(reloaded.activeWidgets == [.agenda])
    }

    @Test func moveReordersAndIgnoresOutOfBounds() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        var layoutChanges = 0
        config.onLayoutChange = { layoutChanges += 1 }

        #expect(!config.canMove(.notifications, by: -1))
        #expect(!config.canMove(.agenda, by: 1))
        #expect(!config.canMove(.music, by: 0))
        #expect(config.canMove(.music, by: -1))
        #expect(config.canMove(.music, by: 1))

        config.move(.notifications, by: -1)
        config.move(.agenda, by: 1)
        config.move(.music, by: 0)
        #expect(config.order == [.notifications, .music, .calendar, .agenda])
        #expect(layoutChanges == 0)

        config.move(.music, by: -1)
        #expect(config.order == [.music, .notifications, .calendar, .agenda])
        #expect(layoutChanges == 1)

        config.move(.music, by: 10)
        #expect(config.order == [.notifications, .calendar, .agenda, .music])
        #expect(layoutChanges == 2)
    }

    @Test func contentSizeByActiveCountCalendarModeAndSection() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        #expect(config.contentSize(for: .now) == CGSize(width: 920, height: 258))

        config.calendarMode = .month
        #expect(config.contentSize(for: .now) == CGSize(width: 920, height: 274))

        config.setEnabled(.notifications, false)
        #expect(config.contentSize(for: .now) == CGSize(width: 720, height: 274))

        config.setEnabled(.music, false)
        #expect(config.contentSize(for: .now) == CGSize(width: 520, height: 274))

        config.setEnabled(.calendar, false)
        #expect(config.contentSize(for: .now) == CGSize(width: 340, height: 258))

        for section in [SectionID.files, .agents, .day, .capture, .inbox] {
            #expect(config.contentSize(for: section) == CGSize(width: 680, height: 360))
        }
        #expect(config.contentSize(for: .settings) == CGSize(width: 680, height: 400))
    }

    @Test func resetDefaultsRestoresEverything() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        config.move(.agenda, by: -3)
        config.setEnabled(.notifications, false)
        config.calendarMode = .month
        config.hideTransientHUDInNotifications = false
        config.showRemindersInAgenda = false
        config.showPastEvents = false

        var layoutChanges = 0
        config.onLayoutChange = { layoutChanges += 1 }
        config.resetDefaults()

        #expect(layoutChanges == 1)
        #expect(config.order == [.notifications, .music, .calendar, .agenda])
        #expect(config.enabled == Set(DashboardWidget.allCases))
        #expect(config.calendarMode == .week)
        #expect(config.hideTransientHUDInNotifications)
        #expect(config.showRemindersInAgenda)
        #expect(config.showPastEvents)

        let reloaded = DashboardConfig(defaults: defaults)
        #expect(reloaded.order == [.notifications, .music, .calendar, .agenda])
        #expect(reloaded.enabled == Set(DashboardWidget.allCases))
        #expect(reloaded.calendarMode == .week)
        #expect(reloaded.hideTransientHUDInNotifications)
        #expect(reloaded.showRemindersInAgenda)
        #expect(reloaded.showPastEvents)
    }

    @Test func corruptedPersistedValuesNormalizeSafely() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(["agenda", "unknown", "agenda", "music"], forKey: "dashboard.order")
        defaults.set(["unknown"], forKey: "dashboard.enabled")

        let config = DashboardConfig(defaults: defaults)
        #expect(config.order == [.agenda, .music, .notifications, .calendar])
        #expect(config.enabled == Set(DashboardWidget.allCases))
    }

    @Test func notificationChannelFiltersPersistAndReset() {
        let (defaults, suite) = makeDashboardDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = DashboardConfig(defaults: defaults)
        #expect(config.isNotificationChannelEnabled(.agents))
        #expect(config.isNotificationChannelEnabled(.day))
        #expect(config.isNotificationChannelEnabled(.banners))
        #expect(config.isNotificationChannelEnabled(.disks))
        #expect(!config.isNotificationChannelEnabled(.media))
        #expect(!config.isNotificationChannelEnabled(.controls))

        config.setNotificationChannel(.agents, enabled: false)
        config.setNotificationChannel(.files, enabled: true)

        let reloaded = DashboardConfig(defaults: defaults)
        #expect(!reloaded.isNotificationChannelEnabled(.agents))
        #expect(reloaded.isNotificationChannelEnabled(.files))

        reloaded.resetDefaults()
        #expect(reloaded.isNotificationChannelEnabled(.agents))
        #expect(!reloaded.isNotificationChannelEnabled(.files))
    }
}
