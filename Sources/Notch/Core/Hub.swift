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

    init(defaults: UserDefaults = .standard) {
        surface = Surface(defaults: defaults)
        menuBar = MenuBarPreference(defaults: defaults)
        dashboard = DashboardConfig(defaults: defaults)
        dashboard.onLayoutChange = { [weak surface] in
            surface?.onLayoutChange()
        }
    }
    var shortcutAvailable = false
    var isOpen = false

    func start(manageHUD: Bool = false) {
        surface.rules.start()
        media.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .now, priority: 4))
        }
        controls.showLevel = { [weak self] hud in
            self?.surface.receive(hud.activity)
        }
        controls.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .now, priority: 0))
        }
        shelf.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .files))
        }
        agents.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .agents, priority: 1, source: title + text))
        }
        hooks.notify = agents.feedback
        mirror.notify = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .inbox, source: title))
        }
        agenda.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .day, priority: 2))
        }
        capture.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .capture))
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
