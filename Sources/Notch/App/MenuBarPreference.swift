import Foundation
import Observation

@MainActor @Observable final class MenuBarPreference {
    private let defaults: UserDefaults
    private static let key = "showMenuBarIcon"
    @ObservationIgnored private var apply: ((Bool) -> Void)?

    var visible: Bool {
        didSet {
            guard visible != oldValue else { return }
            defaults.set(visible, forKey: Self.key)
            apply?(visible)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        visible = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func bind(_ apply: ((Bool) -> Void)?) {
        self.apply = apply
        apply?(visible)
    }
}
