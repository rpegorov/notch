import Foundation
import Testing
@testable import Notch

// MARK: - Fixtures

@MainActor private func isolatedDefaults(optedIn: Bool = false) -> UserDefaults {
    let name = "NotchMediaTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    if optedIn {
        defaults.set(true, forKey: MediaModel.optInDefaultsKey)
    }
    return defaults
}

private func date(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: seconds)
}

private func environment(
    running: Set<String> = [],
    data: @escaping @Sendable (URL) async -> Data? = { _ in nil },
    scripts: @escaping @Sendable (String) async -> AppleScriptResult = { _ in .failure(-1, "unexpected") }
) -> MediaEnvironment {
    MediaEnvironment(
        runningBundleIDs: { running },
        runAppleScript: scripts,
        loadData: data
    )
}

private actor ScriptLog {
    private(set) var sources: [String] = []

    func record(_ source: String) {
        sources.append(source)
    }

    var count: Int { sources.count }
    var last: String? { sources.last }
}

private func snapshot(
    app: NativeMediaApp = .spotify,
    isPlaying: Bool = true,
    title: String = "Song",
    artist: String = "Artist",
    album: String = "Album",
    position: Double = 30,
    duration: Double = 180,
    artworkURL: URL? = nil,
    updated: Date = Date(timeIntervalSince1970: 1_000),
    playingSince: Date? = nil
) -> NativePlaybackSnapshot {
    NativePlaybackSnapshot(
        app: app,
        isPlaying: isPlaying,
        title: title,
        artist: artist,
        album: album,
        position: position,
        duration: duration,
        artworkURL: artworkURL,
        updated: updated,
        playingSince: playingSince
    )
}

private func unified(
    _ id: String,
    playing: Bool,
    updated: Date,
    lastPlayed: Date? = nil,
    title: String = "Track",
    source: UnifiedPlayer.Source = .external,
    externalID: String? = nil,
    position: Double = 10,
    duration: Double = 100,
    available: Bool = true
) -> UnifiedPlayer {
    UnifiedPlayer(
        id: id,
        source: source,
        name: id,
        title: title,
        artist: "Artist",
        isPlaying: playing,
        position: position,
        duration: duration,
        artworkURL: nil,
        trackKey: "",
        updated: updated,
        lastPlayedAt: lastPlayed,
        isAvailable: available,
        externalID: externalID
    )
}

private func mediaSnapshotText(
    state: String = "playing",
    title: String = "Song",
    artist: String = "Artist",
    album: String = "Album",
    durationMilliseconds: Double = 215_000,
    position: Double = 42.5,
    artwork: String = "https://example.com/art.jpg"
) -> String {
    [state, title, artist, album, String(durationMilliseconds), String(position), artwork]
        .joined(separator: MediaScript.fieldSeparator)
}

private func externalPlayer(
    id: String = "web",
    source: String = "YouTube",
    title: String = "Web track",
    artist: String = "Web artist",
    isPlaying: Bool = true,
    position: Double = 10,
    duration: Double = 100,
    updated: Date = Date(timeIntervalSince1970: 20)
) -> ExternalPlayer {
    ExternalPlayer(
        id: id,
        source: source,
        title: title,
        artist: artist,
        isPlaying: isPlaying,
        position: position,
        duration: duration,
        updated: updated
    )
}

// MARK: - Opt-in gate

@Test @MainActor func mediaRunsNoAppleEventsBeforeOptIn() async {
    let defaults = isolatedDefaults()
    let log = ScriptLog()
    let env = environment(
        running: Set(["com.spotify.client"]),
        scripts: { source in
            await log.record(source)
            return AppleScriptResult(text: mediaSnapshotText())
        }
    )
    let model = MediaModel(defaults: defaults, environment: env)

    await model.pollOnce()

    let scriptsBeforeOptIn = await log.count
    #expect(scriptsBeforeOptIn == 0)
    #expect(model.isOptedIn == false)
    #expect(model.players(externalPlayers: []).contains { $0.id == NativeMediaApp.spotify.rawValue })
    #expect(model.resolveActive(externalPlayers: []) == nil)

    model.enableAppleEvents()

    #expect(model.isOptedIn)
    #expect(defaults.bool(forKey: MediaModel.optInDefaultsKey))
    #expect(model.deniedApps.isEmpty)

    await model.pollOnce()

    let scriptCount = await log.count
    #expect(scriptCount == 1)
    #expect(model.nativePlayers[.spotify]?.title == "Song")
    #expect(model.nativePlayers[.spotify]?.duration == 215)
}

@Test @MainActor func mediaDisablesOptInAndForgetsPersistedFlag() {
    let defaults = isolatedDefaults(optedIn: true)
    let model = MediaModel(defaults: defaults, environment: environment())
    #expect(model.isOptedIn)

    model.disableAppleEvents()

    #expect(model.isOptedIn == false)
    #expect(defaults.bool(forKey: MediaModel.optInDefaultsKey) == false)
    #expect(model.nativePlayers.isEmpty)
}

@Test @MainActor func mediaBlocksNativeCommandsBeforeOptIn() async {
    let defaults = isolatedDefaults()
    let log = ScriptLog()
    let env = environment(
        running: Set(["com.spotify.client"]),
        scripts: { source in
            await log.record(source)
            return AppleScriptResult(text: mediaSnapshotText())
        }
    )
    let model = MediaModel(defaults: defaults, environment: env)
    model.apply(snapshot(duration: 100))
    let player = unified(
        NativeMediaApp.spotify.rawValue,
        playing: true,
        updated: date(10),
        source: .spotify,
        position: 30,
        duration: 100
    )

    await model.perform(.toggle, on: player)
    await model.perform(.next, on: player)
    await model.perform(.seek(50), on: player)

    let scriptCount = await log.count
    #expect(scriptCount == 0)
    #expect(model.isOptedIn == false)
    #expect(model.statusMessage == "Сначала включите управление плеерами.")
    #expect(defaults.bool(forKey: MediaModel.optInDefaultsKey) == false)
    #expect(model.nativePlayers[.spotify]?.position == 30)
}

// MARK: - Multi-player selection

@Test func mediaPicksMostRecentlyPlayingPlayer() {
    let native = unified("spotify", playing: true, updated: date(10), lastPlayed: date(10))
    let external = unified("external:web", playing: true, updated: date(20), lastPlayed: date(20))

    #expect(MediaModel.pick(from: [native, external], pinnedID: nil)?.id == "external:web")
    #expect(MediaModel.pick(from: [native, external], pinnedID: "spotify")?.id == "spotify")
}

@Test func mediaPrefersPlayingOverNewerPausedPlayer() {
    let playing = unified("spotify", playing: true, updated: date(10), lastPlayed: date(10))
    let paused = unified("external:web", playing: false, updated: date(30), position: 50)

    #expect(MediaModel.pick(from: [playing, paused], pinnedID: nil)?.id == "spotify")
}

@Test func mediaFallsBackToMostRecentlyUpdatedActivePlayer() {
    let active = unified("spotify", playing: false, updated: date(10), position: 20)
    let inactive = unified("external:web", playing: false, updated: date(30), position: 0, duration: 0)

    #expect(MediaModel.pick(from: [active, inactive], pinnedID: nil)?.id == "spotify")
}

@Test func mediaFallsBackWhenPinnedPlayerDisappears() {
    let native = unified("spotify", playing: true, updated: date(10), lastPlayed: date(10))

    #expect(MediaModel.pick(from: [native], pinnedID: "external:gone")?.id == "spotify")
    #expect(MediaModel.pick(from: [], pinnedID: "external:gone") == nil)
}

@Test @MainActor func mediaMergesNativeAndExternalPlayers() {
    let defaults = isolatedDefaults()
    let model = MediaModel(
        defaults: defaults,
        environment: environment(running: Set(["com.spotify.client"]))
    )
    model.apply(snapshot(updated: date(10), playingSince: date(10)))

    let newerExternal = externalPlayer(updated: date(20))
    let merged = model.players(externalPlayers: [newerExternal])

    #expect(merged.count == 2)
    #expect(merged.contains { $0.id == NativeMediaApp.spotify.rawValue })
    #expect(merged.contains { $0.externalID == "web" })
    #expect(model.resolveActive(externalPlayers: [newerExternal])?.externalID == "web")

    let olderExternal = externalPlayer(updated: date(5))
    #expect(model.resolveActive(externalPlayers: [olderExternal])?.id == NativeMediaApp.spotify.rawValue)
}

@Test @MainActor func mediaPinKeepsPlayerAndFallsBackAfterRemoval() {
    let model = MediaModel(defaults: isolatedDefaults(), environment: environment())
    model.apply(snapshot(updated: date(10), playingSince: date(10)))

    let older = externalPlayer(id: "older", updated: date(5))
    let newer = externalPlayer(id: "newer", updated: date(30))
    let selected = model.resolveActive(externalPlayers: [older, newer])
    #expect(selected?.externalID == "newer")

    model.togglePin(selected!)
    #expect(model.pinnedPlayerID == selected?.id)

    let evenNewer = externalPlayer(id: "even-newer", updated: date(60))
    let whilePinned = model.resolveActive(externalPlayers: [older, newer, evenNewer])
    #expect(whilePinned?.externalID == "newer")

    let afterRemoval = model.resolveActive(externalPlayers: [older, evenNewer])
    #expect(afterRemoval?.externalID == "even-newer")

    model.togglePin(afterRemoval!)
    #expect(model.pinnedPlayerID == afterRemoval?.id)
    model.togglePin(afterRemoval!)
    #expect(model.pinnedPlayerID == nil)
}

// MARK: - Apple Events parsing and permission

@Test func mediaParsesSpotifySnapshot() {
    let parsed = MediaModel.parseNativeSnapshot(
        mediaSnapshotText(),
        app: .spotify,
        now: date(50)
    )

    #expect(parsed?.app == .spotify)
    #expect(parsed?.isPlaying == true)
    #expect(parsed?.title == "Song")
    #expect(parsed?.artist == "Artist")
    #expect(parsed?.album == "Album")
    #expect(parsed?.duration == 215)
    #expect(parsed?.position == 42.5)
    #expect(parsed?.artworkURL?.absoluteString == "https://example.com/art.jpg")
    #expect(parsed?.updated == date(50))
}

@Test func mediaParsesAppleMusicSnapshotWithoutArtwork() {
    let parsed = MediaModel.parseNativeSnapshot(
        mediaSnapshotText(state: "paused", artwork: ""),
        app: .appleMusic
    )

    #expect(parsed?.isPlaying == false)
    #expect(parsed?.artworkURL == nil)
}

@Test func mediaHandlesCommaDecimalSeparator() {
    let raw = ["playing", "A", "B", "C", "3100,5", "1,25", ""].joined(separator: MediaScript.fieldSeparator)
    let parsed = MediaModel.parseNativeSnapshot(raw, app: .spotify, now: Date())
    #expect(parsed?.position == 1.25)
    #expect(parsed?.duration == 3.1005)
    #expect(MediaModel.timeText(.greatestFiniteMagnitude) == "0:00")
}

@Test func mediaRejectsMalformedAppleEventsOutput() {
    #expect(MediaModel.parseNativeSnapshot("garbage", app: .spotify) == nil)
    #expect(MediaModel.parseNativeSnapshot("unknown\u{1F}a\u{1F}b\u{1F}c\u{1F}1\u{1F}2\u{1F}", app: .spotify) == nil)
}

@Test func mediaClassifiesAutomationDenial() {
    #expect(MediaModel.isPermissionDenial(-1743))
    #expect(MediaModel.isPermissionDenial(-600) == false)
}

@Test @MainActor func mediaReportsAutomationDenialOnceWithoutScriptSpam() async {
    let defaults = isolatedDefaults(optedIn: true)
    let log = ScriptLog()
    var events: [(symbol: String, title: String, detail: String)] = []
    let env = environment(
        running: Set(["com.spotify.client"]),
        scripts: { _ in
            await log.record("denied")
            return .failure(-1743, "Not authorized to send Apple events")
        }
    )
    let model = MediaModel(defaults: defaults, environment: env)
    model.feedback = { symbol, title, detail in
        events.append((symbol: symbol, title: title, detail: detail))
    }

    await model.pollOnce()

    #expect(model.deniedApps == Set([NativeMediaApp.spotify]))
    #expect(model.automationHint?.contains("Автоматизация") == true)
    #expect(model.statusMessage?.contains("Spotify") == true)
    #expect(events.count == 1)
    #expect(events.first?.symbol == "lock.fill")

    await model.pollOnce()

    let retryCount = await log.count
    #expect(retryCount == 1)
    #expect(events.count == 1)

    model.retryAutomation()
    #expect(model.deniedApps.isEmpty)
    #expect(model.automationHint == nil)
}

// MARK: - Seek, formatting and commands

@Test func mediaClampsSeekAndFormatsTime() {
    #expect(MediaModel.clampSeek(-5, duration: 100) == 0)
    #expect(MediaModel.clampSeek(50, duration: 100) == 50)
    #expect(MediaModel.clampSeek(150, duration: 100) == 100)
    #expect(MediaModel.clampSeek(75, duration: 0) == 75)
    #expect(MediaModel.clampSeek(.nan, duration: 100) == 0)

    #expect(MediaModel.timeText(0) == "0:00")
    #expect(MediaModel.timeText(-4) == "0:00")
    #expect(MediaModel.timeText(65) == "1:05")
    #expect(MediaModel.timeText(3_661) == "1:01:01")
    #expect(MediaModel.timeText(.infinity) == "0:00")
}

@Test @MainActor func mediaDispatchesExternalCommandsAndEmitsFeedback() async {
    let model = MediaModel(defaults: isolatedDefaults(), environment: environment())
    var events: [(symbol: String, title: String, detail: String)] = []
    model.feedback = { symbol, title, detail in
        events.append((symbol: symbol, title: title, detail: detail))
    }
    let player = unified(
        "external:web",
        playing: true,
        updated: date(1),
        source: .external,
        externalID: "web"
    )

    var dispatched: [(String, PlaybackCommand)] = []
    await model.perform(.next, on: player, dispatch: { id, command in
        dispatched.append((id, command))
    })

    #expect(dispatched.count == 1)
    #expect(dispatched.first?.0 == "web")
    if let command = dispatched.first?.1 {
        if case .next = command {
            // Expected command.
        } else {
            Issue.record("Expected next command, got \(command)")
        }
    } else {
        Issue.record("No command was dispatched")
    }
    #expect(events.last?.title == "Следующий трек")

    var seeked: Double?
    await model.perform(.seek(500), on: player, dispatch: { _, command in
        if case .seek(let seconds) = command {
            seeked = seconds
        }
    })
    #expect(seeked == 100)
    #expect(events.last?.title == "Позиция изменена")
}

@Test @MainActor func mediaClampsNativeSeekBeforeRunningAppleScript() async {
    let defaults = isolatedDefaults(optedIn: true)
    let log = ScriptLog()
    let env = environment(
        running: Set(["com.spotify.client"]),
        scripts: { source in
            await log.record(source)
            return AppleScriptResult(text: mediaSnapshotText())
        }
    )
    let model = MediaModel(defaults: defaults, environment: env)
    model.apply(snapshot(duration: 100))
    let player = unified(
        NativeMediaApp.spotify.rawValue,
        playing: true,
        updated: date(10),
        source: .spotify,
        position: 30,
        duration: 100
    )

    await model.perform(.seek(250), on: player)

    let source = await log.last
    #expect(source?.contains("set player position to 100") == true)
    #expect(model.nativePlayers[.spotify]?.position == 100)
}

@Test func unifiedPlayerHidesFromNotchAfterPausedTimeout() {
    let pausedAt = date(1_000)
    var paused = unified("spotify", playing: false, updated: pausedAt, source: .spotify)
    paused.pausedSince = pausedAt

    #expect(paused.isVisibleInNotch(now: pausedAt.addingTimeInterval(299)) == true)
    #expect(paused.isVisibleInNotch(now: pausedAt.addingTimeInterval(300)) == false)
    #expect(paused.isVisibleInNotch(now: pausedAt.addingTimeInterval(7_200)) == false)
    #expect(paused.isVisibleInNotch(now: pausedAt.addingTimeInterval(7_200), pausedTimeout: 0) == true)

    let stalePlaying = unified("spotify", playing: true, updated: date(10), source: .spotify)
    #expect(stalePlaying.isVisibleInNotch(now: date(10_000)) == true)
}

@Test @MainActor func mediaModelTracksPauseDurationAcrossPollsAndResumesImmediately() {
    let model = MediaModel(defaults: isolatedDefaults(), environment: environment())
    model.apply(snapshot(isPlaying: true, updated: date(100)))

    let pauseStart = date(200)
    model.apply(snapshot(isPlaying: false, updated: pauseStart))
    model.apply(snapshot(isPlaying: false, updated: date(450)))

    guard let pausedPlayer = model.resolveActive(externalPlayers: []) else {
        Issue.record("Expected active player while paused")
        return
    }
    #expect(pausedPlayer.pausedSince == pauseStart)
    #expect(pausedPlayer.isVisibleInNotch(now: date(499)) == true)
    #expect(pausedPlayer.isVisibleInNotch(now: date(500)) == false)

    let resumedAt = date(600)
    model.apply(snapshot(isPlaying: true, updated: resumedAt))
    let resumedPlayer = model.resolveActive(externalPlayers: [])
    #expect(resumedPlayer?.pausedSince == nil)
    #expect(resumedPlayer?.isVisibleInNotch(now: date(601)) == true)
}

@Test @MainActor func optimisticPauseSetsFreshPausedTimestamp() async {
    let defaults = isolatedDefaults(optedIn: true)
    let env = environment(
        running: Set(["com.spotify.client"]),
        scripts: { _ in AppleScriptResult(text: "") }
    )
    let model = MediaModel(defaults: defaults, environment: env)
    model.apply(snapshot(isPlaying: true, updated: date(10), playingSince: date(10)))

    let beforeToggle = Date()
    let player = unified(
        NativeMediaApp.spotify.rawValue,
        playing: true,
        updated: date(10),
        source: .spotify
    )
    await model.perform(.toggle, on: player)

    guard let paused = model.nativePlayers[.spotify] else {
        Issue.record("Expected snapshot after optimistic toggle")
        return
    }
    #expect(paused.isPlaying == false)
    #expect((paused.pausedSince ?? .distantPast) >= beforeToggle.addingTimeInterval(-1))
}
