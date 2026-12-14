import AppKit
import Foundation

/// Native players that can be inspected and controlled through Apple Events.
enum NativeMediaApp: String, CaseIterable, Identifiable, Sendable {
    case spotify
    case appleMusic = "apple-music"

    var id: String { rawValue }

    var bundleID: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        }
    }

    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        }
    }

    var applicationName: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Music"
        }
    }

    var symbol: String {
        switch self {
        case .spotify: "music.note"
        case .appleMusic: "music.note.list"
        }
    }
}

/// Result of one AppleScript execution. Data is used for Apple Music artwork.
struct AppleScriptResult: Sendable, Equatable {
    var text: String?
    var data: Data?
    var errorCode: Int?
    var errorMessage: String?

    init(text: String? = nil, data: Data? = nil, errorCode: Int? = nil, errorMessage: String? = nil) {
        self.text = text
        self.data = data
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    static func failure(_ code: Int, _ message: String = "") -> Self {
        Self(errorCode: code, errorMessage: message)
    }

}

/// A snapshot of one native player produced by a poll.
struct NativePlaybackSnapshot: Sendable, Equatable {
    var app: NativeMediaApp
    var isRunning = true
    var isPlaying = false
    var title = ""
    var artist = ""
    var album = ""
    var position: Double = 0
    var duration: Double = 0
    var artworkURL: URL?
    var updated = Date()
    var playingSince: Date?
    var pausedSince: Date? = nil

    var trackKey: String {
        guard !title.isEmpty else { return "" }
        return "\(app.rawValue)|\(title)|\(artist)|\(album)"
    }
}

/// A player shown in the media strip. Native and bridge players are merged here.
struct UnifiedPlayer: Identifiable, Sendable, Equatable {
    enum Source: Sendable, Equatable {
        case spotify
        case appleMusic
        case external

        var symbol: String {
            switch self {
            case .spotify, .appleMusic: "music.note"
            case .external: "globe"
            }
        }

        var nativeApp: NativeMediaApp? {
            switch self {
            case .spotify: .spotify
            case .appleMusic: .appleMusic
            case .external: nil
            }
        }
    }

    let id: String
    let source: Source
    let name: String
    let title: String
    let artist: String
    let isPlaying: Bool
    let position: Double
    let duration: Double
    let artworkURL: URL?
    let trackKey: String
    let updated: Date
    let lastPlayedAt: Date?
    var pausedSince: Date? = nil
    let isAvailable: Bool
    let externalID: String?

    var hasTrack: Bool { !title.isEmpty }
    var displayArtist: String { artist.isEmpty ? name : artist }

    func isVisibleInNotch(
        now: Date = Date(),
        pausedTimeout: TimeInterval = MediaModel.defaultPausedHideTimeout
    ) -> Bool {
        guard hasTrack else { return false }
        if isPlaying { return true }
        guard pausedTimeout > 0 else { return true }
        let since = pausedSince ?? updated
        return now.timeIntervalSince(since) < pausedTimeout
    }
}

/// Commands the media UI can send to either a native or a bridged player.
enum MediaControl: Sendable, Equatable {
    case toggle
    case previous
    case next
    case seek(Double)
    case open
}

/// Injected side effects keep the model testable without Apple Events or user defaults.
struct MediaEnvironment: Sendable {
    var runningBundleIDs: @Sendable () async -> Set<String>
    var runAppleScript: @Sendable (String) async -> AppleScriptResult
    var loadData: @Sendable (URL) async -> Data?

    static let live = MediaEnvironment(
        runningBundleIDs: {
            await MainActor.run {
                Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            }
        },
        runAppleScript: { source in
            await AppleScriptRunner.shared.run(source)
        },
        loadData: { url in
            guard let (data, response) = try? await URLSession.shared.data(from: url) else {
                return nil
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            return data
        }
    )
}

/// Serial off-main executor for NSAppleScript. UI never waits on the main actor.
actor AppleScriptRunner {
    static let shared = AppleScriptRunner()

    func run(_ source: String) -> AppleScriptResult {
        guard let script = NSAppleScript(source: source) else {
            return .failure(-1, "AppleScript compilation failed")
        }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
            let message = error[NSAppleScript.errorMessage] as? String ?? ""
            return .failure(code, message)
        }
        return AppleScriptResult(text: descriptor.stringValue, data: descriptor.data)
    }
}

/// AppleScript sources used by the model. Field separator is ASCII unit separator.
enum MediaScript {
    static let fieldSeparator = "\u{1F}"

    static func snapshot(_ app: NativeMediaApp) -> String {
        switch app {
        case .spotify: spotifySnapshot
        case .appleMusic: musicSnapshot
        }
    }

    static func artwork(_ app: NativeMediaApp) -> String {
        switch app {
        case .spotify: ""
        case .appleMusic: musicArtwork
        }
    }

    static func artworkFallback(_ app: NativeMediaApp) -> String {
        switch app {
        case .spotify: ""
        case .appleMusic: musicArtworkFallback
        }
    }

    static func play(_ app: NativeMediaApp) -> String {
        guarded(app, command: "play")
    }

    static func pause(_ app: NativeMediaApp) -> String {
        guarded(app, command: "pause")
    }

    static func previous(_ app: NativeMediaApp) -> String {
        guarded(app, command: "previous track")
    }

    static func next(_ app: NativeMediaApp) -> String {
        guarded(app, command: "next track")
    }

    static func seek(_ app: NativeMediaApp, seconds: Double) -> String {
        guarded(app, command: "set player position to \(seconds)")
    }

    /// The running check never launches the app; without it a race could.
    private static func guarded(_ app: NativeMediaApp, command: String) -> String {
        """
        if application "\(app.applicationName)" is running then
            tell application "\(app.applicationName)" to \(command)
        end if
        """
    }

    private static let spotifySnapshot = """
    if application "Spotify" is running then
    set sep to (ASCII character 31)
    tell application "Spotify"
        if player state is playing then
            set stateText to "playing"
        else if player state is paused then
            set stateText to "paused"
        else
            set stateText to "stopped"
        end if
        set trackName to ""
        set trackArtist to ""
        set trackAlbum to ""
        set trackLength to 0
        set trackPosition to 0
        set artworkText to ""
        try
            set trackName to (name of current track)
            set trackArtist to (artist of current track)
            set trackAlbum to (album of current track)
            set trackLength to (duration of current track)
            set trackPosition to (player position)
            try
                set artworkText to (artwork url of current track)
            end try
        end try
        return stateText & sep & trackName & sep & trackArtist & sep & trackAlbum & sep & (trackLength as string) & sep & (trackPosition as string) & sep & artworkText
    end tell
    end if
    """

    private static let musicSnapshot = """
    if application "Music" is running then
    set sep to (ASCII character 31)
    tell application "Music"
        if player state is playing then
            set stateText to "playing"
        else if player state is paused then
            set stateText to "paused"
        else
            set stateText to "stopped"
        end if
        set trackName to ""
        set trackArtist to ""
        set trackAlbum to ""
        set trackLength to 0
        set trackPosition to 0
        try
            set trackName to (name of current track)
            set trackArtist to (artist of current track)
            set trackAlbum to (album of current track)
            set trackLength to (((duration of current track) as real) * 1000)
            set trackPosition to (player position)
        end try
        return stateText & sep & trackName & sep & trackArtist & sep & trackAlbum & sep & (trackLength as string) & sep & (trackPosition as string) & sep
    end tell
    end if
    """

    private static let musicArtwork = """
    set artworkData to missing value
    if application "Music" is running then
    tell application "Music"
        try
            set artworkData to (raw data of artwork 1 of current track)
        end try
    end tell
    end if
    return artworkData
    """

    private static let musicArtworkFallback = """
    set artworkData to missing value
    if application "Music" is running then
    tell application "Music"
        try
            set artworkData to (data of artwork 1 of current track)
        end try
    end tell
    end if
    return artworkData
    """
}
