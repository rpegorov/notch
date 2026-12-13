import AppKit
import Observation

/// Events use SF Symbol name, title and detail.
typealias Feedback = @MainActor (_ symbol: String, _ title: String, _ detail: String) -> Void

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
    let surface = Surface()
    var shortcutAvailable = false
    var isOpen = false

    func start() {
        surface.rules.start()
        media.feedback = { [weak self] icon, title, text in
            self?.surface.receive(.init(symbol: icon, title: title, detail: text, section: .now, priority: 4))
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
        controls.start()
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

struct ExternalPlayer: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let source: String
    let title: String
    let artist: String
    let isPlaying: Bool
    let position: Double
    let duration: Double
    let updated: Date
}

enum PlaybackCommand: Codable, Sendable {
    case play, pause, previous, next, open, seek(Double)
}

@MainActor @Observable final class ExternalPlayerStore {
    var players: [ExternalPlayer] = []
    var send: @MainActor (String, PlaybackCommand) -> Void = { _, _ in }
    // Example: hub.external.send(player.id, .pause)
}
