import AppKit
import Foundation
import Observation

/// Categories of events that can trigger an audible chime.
enum AlertSoundCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case calendar
    case reminders
    case agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calendar: "События календаря"
        case .reminders: "Напоминания"
        case .agents: "Агенты и запросы"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .agents: "terminal"
        }
    }
}

/// Built-in macOS system alert sounds offered for Notch notifications.
enum AlertSoundPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case glass = "Glass"
    case ping = "Ping"
    case pop = "Pop"
    case tink = "Tink"
    case hero = "Hero"
    case submarine = "Submarine"
    case basso = "Basso"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Стекло"
        case .ping: "Пинг"
        case .pop: "Поп"
        case .tink: "Тинк"
        case .hero: "Аккорд"
        case .submarine: "Глубина"
        case .basso: "Бас"
        }
    }
}

/// Persisted sound notification preferences and safe playback dispatcher.
@MainActor @Observable final class SoundSettings {
    var calendarEnabled: Bool {
        didSet {
            guard oldValue != calendarEnabled else { return }
            defaults.set(calendarEnabled, forKey: Keys.calendarEnabled)
        }
    }

    var remindersEnabled: Bool {
        didSet {
            guard oldValue != remindersEnabled else { return }
            defaults.set(remindersEnabled, forKey: Keys.remindersEnabled)
        }
    }

    var agentsEnabled: Bool {
        didSet {
            guard oldValue != agentsEnabled else { return }
            defaults.set(agentsEnabled, forKey: Keys.agentsEnabled)
        }
    }

    var calendarSound: AlertSoundPreset {
        didSet {
            guard oldValue != calendarSound else { return }
            defaults.set(calendarSound.rawValue, forKey: Keys.calendarPreset)
        }
    }

    var remindersSound: AlertSoundPreset {
        didSet {
            guard oldValue != remindersSound else { return }
            defaults.set(remindersSound.rawValue, forKey: Keys.remindersPreset)
        }
    }

    var agentsSound: AlertSoundPreset {
        didSet {
            guard oldValue != agentsSound else { return }
            defaults.set(agentsSound.rawValue, forKey: Keys.agentsPreset)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let playSound: @MainActor (String) -> Void

    private enum Keys {
        static let calendarEnabled = "sound.calendar"
        static let remindersEnabled = "sound.reminders"
        static let agentsEnabled = "sound.agents"
        static let calendarPreset = "sound.calendar.preset"
        static let remindersPreset = "sound.reminders.preset"
        static let agentsPreset = "sound.agents.preset"
    }

    init(
        defaults: UserDefaults = .standard,
        playSound: (@MainActor (String) -> Void)? = nil
    ) {
        self.defaults = defaults
        self.playSound = playSound ?? { name in
            NSSound(named: NSSound.Name(name))?.play()
        }
        self.calendarEnabled = defaults.object(forKey: Keys.calendarEnabled) as? Bool ?? true
        self.remindersEnabled = defaults.object(forKey: Keys.remindersEnabled) as? Bool ?? true
        self.agentsEnabled = defaults.object(forKey: Keys.agentsEnabled) as? Bool ?? true
        self.calendarSound = AlertSoundPreset(rawValue: defaults.string(forKey: Keys.calendarPreset) ?? "") ?? .glass
        self.remindersSound = AlertSoundPreset(rawValue: defaults.string(forKey: Keys.remindersPreset) ?? "") ?? .ping
        self.agentsSound = AlertSoundPreset(rawValue: defaults.string(forKey: Keys.agentsPreset) ?? "") ?? .pop
    }

    func isEnabled(_ category: AlertSoundCategory) -> Bool {
        switch category {
        case .calendar: calendarEnabled
        case .reminders: remindersEnabled
        case .agents: agentsEnabled
        }
    }

    func setEnabled(_ category: AlertSoundCategory, _ enabled: Bool) {
        switch category {
        case .calendar: calendarEnabled = enabled
        case .reminders: remindersEnabled = enabled
        case .agents: agentsEnabled = enabled
        }
    }

    func preset(for category: AlertSoundCategory) -> AlertSoundPreset {
        switch category {
        case .calendar: calendarSound
        case .reminders: remindersSound
        case .agents: agentsSound
        }
    }

    func setPreset(_ preset: AlertSoundPreset, for category: AlertSoundCategory) {
        switch category {
        case .calendar: calendarSound = preset
        case .reminders: remindersSound = preset
        case .agents: agentsSound = preset
        }
    }

    func play(for category: AlertSoundCategory, suppressed: Bool = false) {
        guard !suppressed, isEnabled(category) else { return }
        playSound(preset(for: category).rawValue)
    }

    func preview(_ preset: AlertSoundPreset) {
        playSound(preset.rawValue)
    }
}
