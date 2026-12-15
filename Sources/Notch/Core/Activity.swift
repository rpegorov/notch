import Foundation
import Observation

enum SectionID: String, CaseIterable, Identifiable, Codable {
    case now = "Сейчас", files = "Файлы", agents = "Агенты", day = "День"
    case capture = "Заметки", inbox = "Входящие", settings = "Настройки"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .now: "waveform"
        case .files: "tray"
        case .agents: "terminal"
        case .day: "calendar"
        case .capture: "square.and.pencil"
        case .inbox: "bell"
        case .settings: "gearshape"
        }
    }

    var tabTitle: String {
        switch self {
        case .now: "Главная"
        case .files: "Полка"
        case .agents: "Агенты"
        case .day: "Фокус"
        case .capture: "Заметки"
        case .inbox: "Входящие"
        case .settings: "Настройки"
        }
    }
}

struct Activity: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let title: String
    let detail: String
    let section: SectionID
    let date = Date()
    var priority: Int = 3
    var source: String?
    var hud: LevelHUD?
    var track: TrackIdentity?
    var includeInNotifications: Bool = true
    var bundleIdentifier: String?
    var action: ActivityAction?
    var key: String { source ?? symbol }
}

/// A deferred action attached to a mirrored notification, e.g. pressing its
/// original Accessibility banner so the source application opens the item.
struct ActivityAction: Equatable {
    private let id = UUID()
    private let run: @MainActor () -> Bool

    init(_ run: @escaping @MainActor () -> Bool) {
        self.run = run
    }

    @MainActor func perform() -> Bool {
        run()
    }

    static func == (lhs: ActivityAction, rhs: ActivityAction) -> Bool {
        lhs.id == rhs.id
    }
}

struct ActivityQueue {
    private(set) var pending: [Activity] = []
    private(set) var history: [Activity] = []

    mutating func add(_ item: Activity, present: Bool) {
        pending.removeAll { $0.key == item.key }
        if let last = history.first, last.key == item.key, item.date.timeIntervalSince(last.date) < 1 {
            history.removeFirst()
        }
        history.insert(item, at: 0)
        history = Array(history.prefix(80))
        guard present else { return }
        let index = pending.firstIndex { $0.priority > item.priority } ?? pending.endIndex
        pending.insert(item, at: index)
        pending = Array(pending.prefix(6))
    }

    mutating func pop() -> Activity? { pending.isEmpty ? nil : pending.removeFirst() }
    mutating func remove(_ item: Activity) {
        history.removeAll { $0.id == item.id }
        pending.removeAll { $0.id == item.id }
    }
    mutating func clear() { history.removeAll(); pending.removeAll() }
    mutating func acknowledge() { pending.removeAll() }
}

@MainActor @Observable final class Surface {
    enum Mode: Equatable { case idle, card(Activity), hub, drop, mini, quick }
    var mode = Mode.idle
    var section = SectionID.now
    var history = ActivityQueue()
    let rules = ActivityRules()
    private var levelDuration: Double {
        let value = defaults.double(forKey: "hud.duration")
        return (0.6...3).contains(value) ? value : 1.2
    }
    var cameraWidth: CGFloat = 84
    var musicShoulder: CGFloat = 0 {
        didSet { if oldValue != musicShoulder && (mode == .idle || mode == .mini) { change(mode) } }
    }
    var screenInset: CGFloat = 0
    var quiet: Bool {
        didSet { defaults.set(quiet, forKey: "quiet") }
    }
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        quiet = defaults.bool(forKey: "quiet")
        privateMode = defaults.bool(forKey: "privacy")
    }
    var privateMode: Bool {
        didSet { defaults.set(privateMode, forKey: "privacy") }
    }
    var suspended = false
    var hideSecondary: () -> Bool = { false }
    private var snoozed: [UUID: Task<Void, Never>] = [:]
    private(set) var inlineHUD: LevelHUD?
    private var levelExpiry: Task<Void, Never>?
    var banner: String?
    var change: (Mode) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var openApplication: @MainActor (String) -> Bool = { ApplicationLauncher.open(bundleIdentifier: $0) }
    var onLayoutChange: () -> Void = {}
    private var expiry: Task<Void, Never>?
    private var statusExpiry: Task<Void, Never>?

    func open(_ section: SectionID) {
        self.section = section
        history.acknowledge()
        transition(.hub)
    }

    func open(_ item: Activity) {
        if let action = item.action, action.perform() {
            history.acknowledge()
            dismiss()
            return
        }
        if let bundleIdentifier = item.bundleIdentifier,
           !bundleIdentifier.isEmpty,
           openApplication(bundleIdentifier) {
            history.acknowledge()
            dismiss()
            return
        }
        open(item.section)
    }

    func transition(_ newMode: Mode) {
        expiry?.cancel()
        levelExpiry?.cancel()
        inlineHUD = nil
        mode = newMode
        change(newMode)
    }

    func toast(_ message: String) {
        statusExpiry?.cancel()
        banner = message
        statusExpiry = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { banner = nil }
        }
    }

    func snooze(_ item: Activity, duration: Duration = .seconds(600)) {
        history.remove(item)
        snoozed[item.id]?.cancel()
        snoozed[item.id] = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            self.snoozed[item.id] = nil
            self.receive(Activity(symbol: item.symbol, title: item.title, detail: item.detail,
                                  section: item.section, priority: item.priority, source: item.source, hud: item.hud,
                                  track: item.track, includeInNotifications: item.includeInNotifications,
                                  bundleIdentifier: item.bundleIdentifier, action: item.action))
        }
    }

    func clearHistory() {
        snoozed.values.forEach { $0.cancel() }
        snoozed.removeAll()
        history.clear()
    }

    private var isCard: Bool {
        if case .card = mode { return true }
        return false
    }

    func receive(_ item: Activity) {
        guard !privateMode, !suspended, rules[item.channel] != .off else { return }
        let allowed = rules[item.channel] == .card && (mode == .idle || isCard) && (item.priority <= 2 || (!quiet && !hideSecondary()))
        if mode == .hub, rules[item.channel] == .card, let hud = item.hud {
            inlineHUD = hud
            levelExpiry?.cancel()
            levelExpiry = Task { [weak self, levelDuration] in
                try? await Task.sleep(for: .seconds(levelDuration))
                if !Task.isCancelled { self?.inlineHUD = nil }
            }
        }
        history.add(item, present: allowed)
        guard allowed else { return }
        if case .card(let active) = mode {
            if active.key == item.key || item.priority < active.priority { advance() }
        } else if mode == .idle { advance() }
    }

    func advance() {
        guard let first = history.pop() else { transition(.idle); return }
        transition(.card(first))
        expiry = Task {
            try? await Task.sleep(for: .seconds(first.hud != nil ? levelDuration : (first.priority == 0 ? 1.2 : 3.5)))
            guard !Task.isCancelled else { return }
            advance()
        }
    }
}
