import CoreGraphics
import Foundation
import Observation

/// Widgets available on the expanded `.now` dashboard.
enum DashboardWidget: String, CaseIterable, Identifiable, Codable, Sendable {
    case notifications
    case music
    case calendar
    case agenda

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notifications: "Уведомления"
        case .music: "Музыка"
        case .calendar: "Календарь"
        case .agenda: "Встречи и дела"
        }
    }

    var symbol: String {
        switch self {
        case .notifications: "bell"
        case .music: "music.note"
        case .calendar: "calendar"
        case .agenda: "checklist"
        }
    }
}

/// Grid density for the dashboard calendar widget.
enum CalendarDisplayMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case week
    case month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: "Неделя"
        case .month: "Месяц"
        }
    }

    var shortTitle: String {
        switch self {
        case .week: "Нед"
        case .month: "Мес"
        }
    }
}

/// Persisted widget layout, toggles, and panel sizing for the expanded hub.
@MainActor @Observable final class DashboardConfig {
    private(set) var order: [DashboardWidget]
    private(set) var enabled: Set<DashboardWidget>

    var calendarMode: CalendarDisplayMode {
        didSet {
            guard !isResetting, oldValue != calendarMode else { return }
            defaults.set(calendarMode.rawValue, forKey: Keys.calendarMode)
            onLayoutChange()
        }
    }

    var hideTransientHUDInNotifications: Bool {
        didSet {
            guard !isResetting, oldValue != hideTransientHUDInNotifications else { return }
            defaults.set(hideTransientHUDInNotifications, forKey: Keys.hideTransientHUDInNotifications)
        }
    }

    var showRemindersInAgenda: Bool {
        didSet {
            guard !isResetting, oldValue != showRemindersInAgenda else { return }
            defaults.set(showRemindersInAgenda, forKey: Keys.showRemindersInAgenda)
        }
    }

    var showPastEvents: Bool {
        didSet {
            guard !isResetting, oldValue != showPastEvents else { return }
            defaults.set(showPastEvents, forKey: Keys.showPastEvents)
        }
    }

    private(set) var notificationChannels: Set<Channel>

    static let defaultNotificationChannels: Set<Channel> = [.agents, .day, .banners, .disks]

    @ObservationIgnored var onLayoutChange: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isResetting = false

    private enum Keys {
        static let order = "dashboard.order"
        static let enabled = "dashboard.enabled"
        static let calendarMode = "dashboard.calendarMode"
        static let hideTransientHUDInNotifications = "dashboard.hideTransientHUDInNotifications"
        static let showRemindersInAgenda = "dashboard.showRemindersInAgenda"
        static let showPastEvents = "dashboard.showPastEvents"
        static let notificationChannels = "dashboard.notificationChannels"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.order = Self.normalizeOrder(defaults.stringArray(forKey: Keys.order))
        self.enabled = Self.loadEnabled(defaults: defaults)
        self.calendarMode = CalendarDisplayMode(rawValue: defaults.string(forKey: Keys.calendarMode) ?? "") ?? .week
        self.hideTransientHUDInNotifications = defaults.object(forKey: Keys.hideTransientHUDInNotifications) as? Bool ?? true
        self.showRemindersInAgenda = defaults.object(forKey: Keys.showRemindersInAgenda) as? Bool ?? true
        self.showPastEvents = defaults.object(forKey: Keys.showPastEvents) as? Bool ?? true
        self.notificationChannels = Self.loadNotificationChannels(defaults: defaults)
    }

    var activeWidgets: [DashboardWidget] {
        order.filter { enabled.contains($0) }
    }

    func isEnabled(_ widget: DashboardWidget) -> Bool {
        enabled.contains(widget)
    }

    func setEnabled(_ widget: DashboardWidget, _ value: Bool) {
        if value {
            guard enabled.insert(widget).inserted else { return }
        } else {
            // Keep at least one widget visible so the dashboard never collapses to empty.
            guard enabled.contains(widget), enabled.count > 1 else { return }
            enabled.remove(widget)
        }
        defaults.set(enabled.map(\.rawValue).sorted(), forKey: Keys.enabled)
        onLayoutChange()
    }

    func canMove(_ widget: DashboardWidget, by offset: Int) -> Bool {
        guard let index = order.firstIndex(of: widget),
              let target = targetIndex(from: index, offset: offset) else {
            return false
        }
        return target != index
    }

    func move(_ widget: DashboardWidget, by offset: Int) {
        guard let index = order.firstIndex(of: widget),
              let target = targetIndex(from: index, offset: offset),
              target != index else {
            return
        }
        order.remove(at: index)
        order.insert(widget, at: target)
        defaults.set(order.map(\.rawValue), forKey: Keys.order)
        onLayoutChange()
    }

    func isNotificationChannelEnabled(_ channel: Channel) -> Bool {
        notificationChannels.contains(channel)
    }

    func setNotificationChannel(_ channel: Channel, enabled value: Bool) {
        if value {
            guard notificationChannels.insert(channel).inserted else { return }
        } else {
            guard notificationChannels.remove(channel) != nil else { return }
        }
        defaults.set(notificationChannels.map(\.rawValue).sorted(), forKey: Keys.notificationChannels)
    }

    func showsInNotifications(_ item: Activity) -> Bool {
        if hideTransientHUDInNotifications && (item.hud != nil || !item.includeInNotifications) {
            return false
        }
        if item.symbol == "exclamationmark.triangle" || item.symbol == "lock.fill" {
            return true
        }
        return notificationChannels.contains(item.channel)
    }

    func resetDefaults() {
        isResetting = true
        order = DashboardWidget.allCases
        enabled = Set(DashboardWidget.allCases)
        calendarMode = .week
        hideTransientHUDInNotifications = true
        showRemindersInAgenda = true
        showPastEvents = true
        notificationChannels = Self.defaultNotificationChannels
        isResetting = false
        persistAll()
        onLayoutChange()
    }

    func contentSize(for section: SectionID) -> CGSize {
        switch section {
        case .now:
            let width: CGFloat = switch min(max(activeWidgets.count, 1), 4) {
            case 1: 340
            case 2: 520
            case 3: 720
            default: 920
            }
            let height: CGFloat = (isEnabled(.calendar) && calendarMode == .month) ? 274 : 258
            return CGSize(width: width, height: height)
        case .files, .agents, .day, .capture, .inbox:
            return CGSize(width: 680, height: 360)
        case .settings:
            return CGSize(width: 680, height: 400)
        }
    }

    // MARK: - Helpers

    private func targetIndex(from index: Int, offset: Int) -> Int? {
        guard offset != 0, !order.isEmpty else { return nil }
        let clampedOffset = min(max(offset, -order.count), order.count)
        return min(max(0, index + clampedOffset), order.count - 1)
    }

    private func persistAll() {
        defaults.set(order.map(\.rawValue), forKey: Keys.order)
        defaults.set(enabled.map(\.rawValue).sorted(), forKey: Keys.enabled)
        defaults.set(calendarMode.rawValue, forKey: Keys.calendarMode)
        defaults.set(hideTransientHUDInNotifications, forKey: Keys.hideTransientHUDInNotifications)
        defaults.set(showRemindersInAgenda, forKey: Keys.showRemindersInAgenda)
        defaults.set(showPastEvents, forKey: Keys.showPastEvents)
        defaults.set(notificationChannels.map(\.rawValue).sorted(), forKey: Keys.notificationChannels)
    }

    private static func normalizeOrder(_ rawValues: [String]?) -> [DashboardWidget] {
        guard let rawValues else { return DashboardWidget.allCases }
        var result: [DashboardWidget] = []
        for raw in rawValues {
            guard let widget = DashboardWidget(rawValue: raw), !result.contains(widget) else { continue }
            result.append(widget)
        }
        for widget in DashboardWidget.allCases where !result.contains(widget) {
            result.append(widget)
        }
        return result
    }

    private static func loadEnabled(defaults: UserDefaults) -> Set<DashboardWidget> {
        guard let rawValues = defaults.stringArray(forKey: Keys.enabled) else {
            return Set(DashboardWidget.allCases)
        }
        let parsed = Set(rawValues.compactMap(DashboardWidget.init(rawValue:)))
        return parsed.isEmpty ? Set(DashboardWidget.allCases) : parsed
    }

    private static func loadNotificationChannels(defaults: UserDefaults) -> Set<Channel> {
        guard let rawValues = defaults.array(forKey: Keys.notificationChannels) as? [NSNumber] else {
            return defaultNotificationChannels
        }
        return Set(rawValues.compactMap { Channel(rawValue: $0.int32Value) })
    }
}
