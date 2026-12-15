import AppKit
import Observation

@MainActor @Observable final class Hub {
    let media = MediaModel()
    let controls = ControlsModel()
    let shelf = ShelfModel()
    let external = ExternalPlayerStore()
    let agents = Agents()
    let hooks = HookInbox()
    let mirror = BannerMirror()
    let agenda = AgendaModel()
    let capture = CaptureModel()
    @ObservationIgnored lazy var bridge = MediaBridge(store: external)
    @ObservationIgnored lazy var upcoming = Upcoming(agenda: agenda, surface: surface)
    let updates = Updates()
    let surface: Surface
    let menuBar: MenuBarPreference
    let dashboard: DashboardConfig
    let sounds: SoundSettings
    @ObservationIgnored var openSettings: () -> Void

    init(defaults: UserDefaults = .standard, playSounds: Bool = true) {
        let surface = Surface(defaults: defaults)
        self.surface = surface
        menuBar = MenuBarPreference(defaults: defaults)
        dashboard = DashboardConfig(defaults: defaults)
        if playSounds {
            sounds = SoundSettings(defaults: defaults)
        } else {
            sounds = SoundSettings(defaults: defaults, playSound: { _ in })
        }
        openSettings = { [weak surface] in
            surface?.open(.settings)
        }
        dashboard.onLayoutChange = { [weak surface] in
            surface?.onLayoutChange()
        }
    }
    var shortcutAvailable = false
    var isOpen = false

    private var isSoundSuppressed: Bool {
        surface.privateMode || surface.suspended || surface.quiet
    }

    func start(manageHUD: Bool = false) {
        surface.rules.start()
        media.feedback = { [weak self] icon, title, text in
            guard icon == "exclamationmark.triangle" || icon == "lock.fill" else { return }
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .now, priority: 4))
        }
        controls.showLevel = { [weak self] hud in
            self?.surface.receive(hud.activity)
        }
        controls.feedback = { [weak self] icon, title, text in
            let isError = icon == "exclamationmark.triangle" || icon == "lock.fill"
            self?.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .now,
                priority: 0,
                includeInNotifications: isError
            ))
        }
        shelf.feedback = { [weak self] icon, title, text in
            let isImportant = icon == "exclamationmark.triangle" || icon == "externaldrive"
            self?.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .files,
                includeInNotifications: isImportant
            ))
        }
        agents.feedback = { [weak self] icon, title, text in
            guard let self else { return }
            self.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .agents,
                priority: 1,
                source: title + text,
                bundleIdentifier: NotificationApplication.orca
            ))
            self.sounds.play(for: .agents, suppressed: self.isSoundSuppressed)
        }
        hooks.notify = { [weak self] icon, title, text in
            guard let self else { return }
            self.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .agents,
                priority: 1,
                source: title + text,
                bundleIdentifier: NotificationApplication.bundleIdentifier(forProvider: title)
            ))
            self.sounds.play(for: .agents, suppressed: self.isSoundSuppressed)
        }
        mirror.notify = { [weak self] banner in
            self?.surface.receive(.init(
                symbol: banner.symbol,
                title: banner.title,
                detail: banner.detail,
                section: .inbox,
                source: banner.title,
                bundleIdentifier: banner.bundleIdentifier,
                action: banner.action
            ))
        }
        upcoming.onAlert = { [weak self] category in
            guard let self else { return }
            self.sounds.play(for: category, suppressed: self.isSoundSuppressed)
        }
        agenda.feedback = { [weak self] icon, title, text in
            let isAlert = ["bell.badge.fill", "clock.badge.checkmark", "lock.fill", "exclamationmark.triangle"].contains(icon)
                || title.contains("завершён")
                || title.contains("завершены")
                || title.contains("закончен")
                || title.contains("Завершено")
            self?.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .day,
                priority: 2,
                includeInNotifications: isAlert
            ))
        }
        capture.feedback = { [weak self] icon, title, text in
            let isError = icon == "exclamationmark.triangle" || icon == "lock.fill"
            self?.surface.receive(.init(
                symbol: icon,
                title: title,
                detail: text,
                section: .capture,
                includeInNotifications: isError
            ))
            self?.surface.toast(title)
        }
        agents.start()
        hooks.restart()
        mirror.restart()
        bridge.feedback = media.feedback
        bridge.restart()
        updates.start()
        agenda.start()
        upcoming.start()
        capture.start()
        media.start()
        controls.start(manageHUD: manageHUD)
        if manageHUD {
            controls.keys.perform = { [weak self] key, fine in
                guard let self, !surface.suspended, !surface.privateMode,
                      surface.mode != .drop, surface.rules[.controls] == .card else { return false }
                return controls.handleKey(key, fine: fine)
            }
            controls.keys.refresh()
        }
        shelf.start()
    }

    func captureText(_ text: String) {
        guard !text.isEmpty else { return }
        if !capture.draft.body.isEmpty { capture.draft.body += "\n\n" }
        capture.draft.body += text
        capture.persistDraft()
        surface.open(.capture)
    }

    func stop() {
        surface.rules.stop()
        agents.stop()
        hooks.task?.cancel()
        mirror.stop()
        bridge.stop()
        upcoming.stop()
        agenda.stop()
        capture.stop()
        shelf.stop()
        media.stop()
        controls.stop()
    }
}
