import Foundation
import Observation

/// Events use SF Symbol name, title and detail.
typealias Feedback = @MainActor (_ symbol: String, _ title: String, _ detail: String) -> Void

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
