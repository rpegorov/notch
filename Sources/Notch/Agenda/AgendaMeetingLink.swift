import Foundation

/// Extracts real meeting links out of calendar payloads without touching EventKit.
///
/// An explicit HTTP(S) event URL always wins. Otherwise the location and notes are
/// scanned for known meeting hosts (Zoom, Google Meet, Teams, FaceTime, Webex,
/// Jitsi, Whereby) so a plain "Ссылка: https://meet.google.com/..." note works too.
enum AgendaMeetingLink {
    /// Host suffixes that identify a meeting provider.
    nonisolated static let meetingHostSuffixes: [String] = [
        "zoom.us",
        "zoomgov.com",
        "meet.google.com",
        "teams.microsoft.com",
        "teams.live.com",
        "facetime.apple.com",
        "webex.com",
        "jit.si",
        "whereby.com",
        "8x8.vc"
    ]

    /// Resolves the meeting URL for one calendar payload.
    nonisolated static func resolve(eventURL: URL?, location: String?, notes: String?) -> URL? {
        if let eventURL, isHTTP(eventURL) {
            return eventURL
        }
        if let link = firstLink(in: location) {
            return link
        }
        return firstLink(in: notes)
    }

    /// Finds the first meeting link in free text.
    nonisolated static func firstLink(in text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        let pattern = """
        (?i)(?:https?://)?(?:[a-z0-9-]+\\.)*(?:zoom\\.us|zoomgov\\.com|meet\\.google\\.com|\
        teams\\.microsoft\\.com|teams\\.live\\.com|facetime\\.apple\\.com|webex\\.com|jit\\.si|\
        whereby\\.com|8x8\\.vc)(?:[/?#][^\\s<>"']*)?
        """
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else {
            return nil
        }
        var raw = trimTrailingPunctuation(source.substring(with: match.range))
        guard !raw.isEmpty else { return nil }
        if !raw.lowercased().hasPrefix("http") {
            raw = "https://" + raw
        }
        guard let url = URL(string: raw), isHTTP(url), isMeetingHost(url.host) else { return nil }
        return url
    }

    /// True when the host belongs to a known meeting provider.
    nonisolated static func isMeetingHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return meetingHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix("." + suffix)
        }
    }

    /// HTTP(S) is the only scheme the panel opens.
    nonisolated static func isHTTP(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private nonisolated static func trimTrailingPunctuation(_ value: String) -> String {
        var trimmed = value
        let trailing = CharacterSet(charactersIn: ".,;:!?)»>\"'")
        while let last = trimmed.unicodeScalars.last, trailing.contains(last) {
            trimmed.unicodeScalars.removeLast()
        }
        return trimmed
    }
}
