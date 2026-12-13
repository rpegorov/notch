import Foundation
import Testing
@testable import Notch

@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOTCH_BROWSER_FIXTURE"] != nil))
@MainActor struct BrowserPlaybackTests {
    @Test func browserRoundTrip() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NOTCH_BROWSER_FIXTURE"])
        let root = URL(fileURLWithPath: path, isDirectory: true)
        try #require(root.lastPathComponent.hasPrefix("notch-browser-"))
        let store = ExternalPlayerStore()
        let bridge = MediaBridge(store: store)
        bridge.connect(folders: [root.appending(path: "Library/Application Support/Notch/Media")])
        defer { bridge.stop() }
        let playing = try await observe(store) { $0.isPlaying && $0.source == "www.youtube.com" && $0.title == "Notch media fixture" }
        store.send(playing.id, .pause)
        _ = try await observe(store) { $0.id == playing.id && !$0.isPlaying }
        store.send(playing.id, .seek(13.25))
        _ = try await observe(store) { $0.id == playing.id && abs($0.position - 13.25) < 0.1 }
        store.send(playing.id, .play)
        _ = try await observe(store) { $0.id == playing.id && $0.isPlaying && $0.position > 13.25 }
    }

    private func observe(_ store: ExternalPlayerStore, where condition: (ExternalPlayer) -> Bool) async throws -> ExternalPlayer {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while ContinuousClock.now < deadline {
            if let player = store.players.first(where: condition) { return player }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CocoaError(.fileReadUnknown)
    }
}
