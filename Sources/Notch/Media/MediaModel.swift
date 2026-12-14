import AppKit
import Foundation
import Observation

@MainActor @Observable final class MediaModel {
    var feedback: Feedback = { _, _, _ in }

    nonisolated static let optInDefaultsKey = "media.appleEventsEnabled"
    nonisolated static let pausedHideMinutesKey = "media.pausedHideMinutes"
    nonisolated static let defaultPausedHideMinutes = 5
    nonisolated static let defaultPausedHideTimeout: TimeInterval = TimeInterval(defaultPausedHideMinutes * 60)

    private(set) var isOptedIn: Bool
    private(set) var nativePlayers: [NativeMediaApp: NativePlaybackSnapshot] = [:]
    private(set) var runningApps: Set<NativeMediaApp> = []
    private(set) var deniedApps: Set<NativeMediaApp> = []
    private(set) var lastPlayingID: String?
    var statusMessage: String?
    var pinnedPlayerID: String?

    private let defaults: UserDefaults
    private let optInKey: String
    private let environment: MediaEnvironment

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    private var artworkImages: [String: NSImage] = [:]
    @ObservationIgnored private var artworkOrder: [String] = []
    @ObservationIgnored private var artworkAttempts: Set<String> = []
    @ObservationIgnored private var artworkAttemptOrder: [String] = []

    init(
        defaults: UserDefaults = .standard,
        optInKey: String = MediaModel.optInDefaultsKey,
        environment: MediaEnvironment = .live
    ) {
        self.defaults = defaults
        self.optInKey = optInKey
        self.environment = environment
        self.isOptedIn = defaults.bool(forKey: optInKey)
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollOnce()
                guard !Task.isCancelled else { return }
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
            }
        }
    }

    func stop() {
        started = false
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Opt-in

    func enableAppleEvents() {
        guard !isOptedIn else { return }
        defaults.set(true, forKey: optInKey)
        isOptedIn = true
        deniedApps.removeAll()
        statusMessage = nil
        if started {
            Task { await pollOnce() }
        }
    }

    func disableAppleEvents() {
        guard isOptedIn else { return }
        defaults.removeObject(forKey: optInKey)
        isOptedIn = false
        deniedApps.removeAll()
        statusMessage = nil
        nativePlayers.removeAll()
    }

    var automationHint: String? {
        guard let app = deniedApps.sorted(by: { $0.rawValue < $1.rawValue }).first else { return nil }
        return "macOS не разрешает Notch управлять \(app.name). Откройте Системные настройки → Конфиденциальность и безопасность → Автоматизация и включите Notch."
    }

    func retryAutomation() {
        deniedApps.removeAll()
        statusMessage = nil
        if started {
            Task { await pollOnce() }
        }
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Polling

    /// One deterministic pass used by the loop and by tests.
    func pollOnce() async {
        let bundleIDs = await environment.runningBundleIDs()
        guard !Task.isCancelled else { return }

        let running = Set(NativeMediaApp.allCases.filter { bundleIDs.contains($0.bundleID) })
        runningApps = running
        for app in NativeMediaApp.allCases where !running.contains(app) {
            nativePlayers.removeValue(forKey: app)
        }

        guard isOptedIn else { return }
        guard !running.isEmpty else { return }

        for app in NativeMediaApp.allCases where running.contains(app) && !deniedApps.contains(app) {
            guard !Task.isCancelled else { return }
            let result = await environment.runAppleScript(MediaScript.snapshot(app))
            guard !Task.isCancelled else { return }

            if let code = result.errorCode {
                if Self.isPermissionDenial(code) {
                    handleDenial(for: app)
                } else if code != -600 && code != -609 {
                    statusMessage = "\(app.name) не отвечает. Попробуйте ещё раз."
                }
                continue
            }

            guard let snapshot = Self.parseNativeSnapshot(result.text ?? "", app: app) else {
                if (result.text ?? "").isEmpty { continue }
                statusMessage = "Не удалось прочитать состояние \(app.name)."
                continue
            }
            statusMessage = nil
            apply(snapshot)
            await loadArtworkIfNeeded(snapshot)
        }
    }

    /// Applies a native snapshot. Public inside the module so tests can seed fixtures.
    func apply(_ snapshot: NativePlaybackSnapshot) {
        var snapshot = snapshot
        let previous = nativePlayers[snapshot.app]
        let observed = snapshot.updated
        let changed = previous.map {
            $0.isPlaying != snapshot.isPlaying
                || $0.title != snapshot.title
                || $0.artist != snapshot.artist
                || $0.album != snapshot.album
                || $0.duration != snapshot.duration
        } ?? true
        if !changed, let previous {
            snapshot.updated = previous.updated
        }

        if snapshot.isPlaying {
            if previous?.isPlaying == true {
                snapshot.playingSince = previous?.playingSince ?? snapshot.playingSince ?? observed
            } else {
                snapshot.playingSince = snapshot.playingSince ?? observed
                lastPlayingID = snapshot.app.rawValue
            }
            snapshot.pausedSince = nil
        } else {
            snapshot.playingSince = nil
            if previous?.isPlaying == false, previous?.title == snapshot.title {
                snapshot.pausedSince = previous?.pausedSince ?? snapshot.pausedSince ?? observed
            } else {
                snapshot.pausedSince = snapshot.pausedSince ?? observed
            }
        }

        nativePlayers[snapshot.app] = snapshot
        if snapshot.isRunning {
            runningApps.insert(snapshot.app)
        } else {
            runningApps.remove(snapshot.app)
        }
    }

    // MARK: - Selection

    func players(externalPlayers: [ExternalPlayer]) -> [UnifiedPlayer] {
        var result = NativeMediaApp.allCases.compactMap { app -> UnifiedPlayer? in
            guard runningApps.contains(app) else { return nil }
            let snapshot = nativePlayers[app] ?? NativePlaybackSnapshot(app: app)
            return UnifiedPlayer(
                id: app.rawValue,
                source: app == .spotify ? .spotify : .appleMusic,
                name: app.name,
                title: snapshot.title,
                artist: snapshot.artist,
                isPlaying: snapshot.isPlaying,
                position: snapshot.position,
                duration: snapshot.duration,
                artworkURL: snapshot.artworkURL,
                trackKey: snapshot.trackKey,
                updated: snapshot.updated,
                lastPlayedAt: snapshot.playingSince,
                pausedSince: snapshot.pausedSince,
                isAvailable: true,
                externalID: nil
            )
        }

        result += externalPlayers.map { player in
            UnifiedPlayer(
                id: "external:\(player.id)",
                source: .external,
                name: player.source.isEmpty ? "Внешний плеер" : player.source,
                title: player.title,
                artist: player.artist,
                isPlaying: player.isPlaying,
                position: player.position,
                duration: player.duration,
                artworkURL: nil,
                trackKey: "",
                updated: player.updated,
                lastPlayedAt: player.isPlaying ? player.updated : nil,
                pausedSince: player.isPlaying ? nil : player.updated,
                isAvailable: true,
                externalID: player.id
            )
        }
        return result
    }

    func resolveActive(externalPlayers: [ExternalPlayer]) -> UnifiedPlayer? {
        Self.pick(
            from: players(externalPlayers: externalPlayers),
            pinnedID: pinnedPlayerID,
            lastPlayingID: lastPlayingID
        )
    }

    /// Unpinned: most recently playing source, then most recently updated active player.
    /// Pinned: stay on the pin while it is available, otherwise fall back automatically.
    nonisolated static func pick(
        from players: [UnifiedPlayer],
        pinnedID: String?,
        lastPlayingID: String? = nil
    ) -> UnifiedPlayer? {
        let available = players.filter(\.isAvailable)
        if let pinnedID, let pinned = available.first(where: { $0.id == pinnedID }) {
            return pinned
        }

        let candidates = available.filter(\.hasTrack)
        let playing = candidates.filter(\.isPlaying)
        if !playing.isEmpty {
            let ranked = playing.sorted { lhs, rhs in
                let left = lhs.lastPlayedAt ?? lhs.updated
                let right = rhs.lastPlayedAt ?? rhs.updated
                if left == right, let lastPlayingID {
                    if lhs.id == lastPlayingID { return true }
                    if rhs.id == lastPlayingID { return false }
                }
                return left > right
            }
            return ranked.first
        }

        let active = candidates.filter { $0.position > 0 || $0.duration > 0 }
        let pool = active.isEmpty ? candidates : active
        return pool.max { $0.updated < $1.updated }
    }

    func togglePin(_ player: UnifiedPlayer) {
        if pinnedPlayerID == player.id {
            pinnedPlayerID = nil
            feedback("pin.slash", "Источник откреплён", player.name)
        } else {
            pinnedPlayerID = player.id
            feedback("pin.fill", "Источник закреплён", player.name)
        }
    }

    // MARK: - Commands

    func perform(
        _ control: MediaControl,
        on player: UnifiedPlayer,
        dispatch: @MainActor (String, PlaybackCommand) -> Void = { _, _ in }
    ) async {
        guard player.isAvailable else {
            feedback("exclamationmark.triangle", "Плеер недоступен", "\(player.name) не запущен.")
            return
        }

        if let externalID = player.externalID {
            let command: PlaybackCommand
            let target: Double
            switch control {
            case .toggle:
                command = player.isPlaying ? .pause : .play
                target = player.position
            case .previous:
                command = .previous
                target = player.position
            case .next:
                command = .next
                target = player.position
            case .seek(let seconds):
                target = Self.clampSeek(seconds, duration: player.duration)
                command = .seek(target)
            case .open:
                command = .open
                target = player.position
            }
            dispatch(externalID, command)
            announce(control, player: player, seconds: target)
            return
        }

        guard let app = player.source.nativeApp else { return }

        if control == .open {
            activate(app)
            return
        }

        guard isOptedIn else {
            statusMessage = "Сначала включите управление плеерами."
            return
        }

        if deniedApps.contains(app) {
            statusMessage = Self.automationGuidance(for: app)
            return
        }

        guard runningApps.contains(app) else {
            statusMessage = "\(app.name) не запущен. Запустите приложение вручную."
            feedback("exclamationmark.triangle", "Плеер не запущен", "Запустите \(app.name) и повторите.")
            return
        }

        let script: String
        var seekTarget = player.position
        switch control {
        case .toggle:
            script = player.isPlaying ? MediaScript.pause(app) : MediaScript.play(app)
        case .previous:
            script = MediaScript.previous(app)
        case .next:
            script = MediaScript.next(app)
        case .seek(let seconds):
            seekTarget = Self.clampSeek(seconds, duration: player.duration)
            script = MediaScript.seek(app, seconds: seekTarget)
        case .open:
            return
        }

        let result = await environment.runAppleScript(script)
        if let code = result.errorCode {
            if Self.isPermissionDenial(code) {
                handleDenial(for: app)
            } else {
                statusMessage = "\(app.name) не отвечает. Попробуйте ещё раз."
                feedback("exclamationmark.triangle", "Не удалось управлять \(app.name)", Self.russianError(code))
            }
            return
        }

        applyOptimistic(control, app: app, target: seekTarget)
        announce(control, player: player, seconds: seekTarget)
    }

    private func activate(_ app: NativeMediaApp) {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first else {
            statusMessage = "\(app.name) не запущен. Запустите приложение вручную."
            feedback("exclamationmark.triangle", "Плеер не запущен", "Запустите \(app.name) и повторите.")
            return
        }
        if running.activate(options: []) {
            feedback("arrow.up.forward.app", "Плеер открыт", app.name)
        } else {
            feedback("exclamationmark.triangle", "Не удалось открыть \(app.name)", "Попробуйте ещё раз.")
        }
    }

    private func applyOptimistic(_ control: MediaControl, app: NativeMediaApp, target: Double) {
        guard var snapshot = nativePlayers[app] else { return }
        let now = Date()
        switch control {
        case .toggle:
            snapshot.isPlaying.toggle()
            snapshot.playingSince = snapshot.isPlaying ? now : nil
            snapshot.pausedSince = snapshot.isPlaying ? nil : now
            if snapshot.isPlaying { lastPlayingID = app.rawValue }
        case .seek:
            snapshot.position = Self.clampSeek(target, duration: snapshot.duration)
        case .previous, .next, .open:
            break
        }
        snapshot.updated = now
        nativePlayers[app] = snapshot
    }

    private func announce(_ control: MediaControl, player: UnifiedPlayer, seconds: Double) {
        switch control {
        case .toggle:
            if player.isPlaying {
                feedback("pause.fill", "Пауза", player.name)
            } else {
                feedback("play.fill", "Воспроизведение", player.name)
            }
        case .previous:
            feedback("backward.fill", "Предыдущий трек", player.hasTrack ? player.title : player.name)
        case .next:
            feedback("forward.fill", "Следующий трек", player.hasTrack ? player.title : player.name)
        case .seek:
            feedback(
                "timeline.selection",
                "Позиция изменена",
                "\(Self.timeText(seconds)) / \(Self.timeText(player.duration))"
            )
        case .open:
            feedback("arrow.up.forward.app", "Плеер открыт", player.name)
        }
    }

    // MARK: - Artwork

    func artwork(for player: UnifiedPlayer) -> NSImage? {
        guard !player.trackKey.isEmpty else { return nil }
        return artworkImages[player.trackKey]
    }

    private func loadArtworkIfNeeded(_ snapshot: NativePlaybackSnapshot) async {
        let key = snapshot.trackKey
        guard !key.isEmpty, artworkImages[key] == nil, !artworkAttempts.contains(key) else { return }

        switch snapshot.app {
        case .spotify:
            guard let url = snapshot.artworkURL else { return }
            markArtworkAttempt(key)
            guard let data = await environment.loadData(url), !Task.isCancelled else { return }
            if let image = NSImage(data: data) {
                storeArtwork(image, for: key)
            }
        case .appleMusic:
            markArtworkAttempt(key)
            let result = await environment.runAppleScript(MediaScript.artwork(.appleMusic))
            guard !Task.isCancelled else { return }
            if let code = result.errorCode, Self.isPermissionDenial(code) {
                handleDenial(for: .appleMusic)
                return
            }
            var data = result.data
            if data == nil {
                let fallback = await environment.runAppleScript(MediaScript.artworkFallback(.appleMusic))
                guard !Task.isCancelled else { return }
                if let code = fallback.errorCode, Self.isPermissionDenial(code) {
                    handleDenial(for: .appleMusic)
                    return
                }
                data = fallback.data
            }
            if let data, let image = NSImage(data: data) {
                storeArtwork(image, for: key)
            }
        }
    }

    private func storeArtwork(_ image: NSImage, for key: String) {
        if artworkImages[key] == nil {
            artworkOrder.append(key)
        }
        artworkImages[key] = image
        while artworkOrder.count > 16 {
            let oldest = artworkOrder.removeFirst()
            artworkImages.removeValue(forKey: oldest)
        }
    }

    private func markArtworkAttempt(_ key: String) {
        guard artworkAttempts.insert(key).inserted else { return }
        artworkAttemptOrder.append(key)
        while artworkAttemptOrder.count > 64 {
            artworkAttempts.remove(artworkAttemptOrder.removeFirst())
        }
    }

    // MARK: - Permission handling

    private func handleDenial(for app: NativeMediaApp) {
        guard deniedApps.insert(app).inserted else { return }
        statusMessage = Self.automationGuidance(for: app)
        feedback(
            "lock.fill",
            "Нет доступа к управлению \(app.name)",
            "Откройте Системные настройки → Конфиденциальность и безопасность → Автоматизация и разрешите Notch."
        )
    }

    nonisolated static func isPermissionDenial(_ code: Int) -> Bool { code == -1743 }

    nonisolated static func automationGuidance(for app: NativeMediaApp) -> String {
        "macOS не разрешает Notch управлять \(app.name). Откройте Системные настройки → Конфиденциальность и безопасность → Автоматизация и включите Notch."
    }

    // MARK: - Parsing

    nonisolated static func parseNativeSnapshot(
        _ text: String,
        app: NativeMediaApp,
        now: Date = Date()
    ) -> NativePlaybackSnapshot? {
        let fields = text.components(separatedBy: MediaScript.fieldSeparator)
        guard fields.count >= 7 else { return nil }

        let state = fields[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard state == "playing" || state == "paused" || state == "stopped" else { return nil }

        // AppleScript formats real numbers using the user's decimal separator.
        func secondsField(_ field: String) -> Double {
            Double(field.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: ".")) ?? 0
        }
        let durationMilliseconds = secondsField(fields[4])
        let position = secondsField(fields[5])
        let artworkText = fields[6].trimmingCharacters(in: .whitespacesAndNewlines)
        let artworkURL: URL? = URL(string: artworkText).flatMap { url -> URL? in
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
            return url
        }

        return NativePlaybackSnapshot(
            app: app,
            isPlaying: state == "playing",
            title: fields[1].trimmingCharacters(in: .whitespacesAndNewlines),
            artist: fields[2].trimmingCharacters(in: .whitespacesAndNewlines),
            album: fields[3].trimmingCharacters(in: .whitespacesAndNewlines),
            position: position.isFinite ? max(0, position) : 0,
            duration: durationMilliseconds.isFinite ? max(0, durationMilliseconds / 1000) : 0,
            artworkURL: artworkURL,
            updated: now
        )
    }

    // MARK: - Formatting

    nonisolated static func clampSeek(_ seconds: Double, duration: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let lower = max(0, seconds)
        guard duration.isFinite, duration > 0 else { return lower }
        return min(lower, duration)
    }

    nonisolated static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainder)
        }
        return String(format: "%d:%02d", minutes, remainder)
    }

    private nonisolated static func russianError(_ code: Int) -> String {
        "Код ошибки \(code). Проверьте, что плеер запущен и доступ к автоматизации разрешён."
    }
}
