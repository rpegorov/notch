import AppKit
import Foundation

// MARK: - Bundle identifiers

enum CaptureBundleID {
    nonisolated static let notes = "com.apple.Notes"
    nonisolated static let mail = "com.apple.mail"
}

// MARK: - Script result and runner

struct CaptureScriptResult: Sendable, Equatable {
    var text: String?
    var errorCode: Int?
    var errorMessage: String?

    init(text: String? = nil, errorCode: Int? = nil, errorMessage: String? = nil) {
        self.text = text
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    static func failure(_ code: Int, _ message: String = "") -> Self {
        Self(errorCode: code, errorMessage: message)
    }
}

/// Serial off-main executor for `NSAppleScript`, mirroring the media lane.
actor CaptureScriptRunner {
    static let shared = CaptureScriptRunner()

    func run(_ source: String) -> CaptureScriptResult {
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
        return CaptureScriptResult(text: descriptor.stringValue)
    }
}

/// Injected side effects keep Apple Events out of model logic and tests.
struct CaptureAppleEvents: Sendable {
    var runAppleScript: @Sendable (String) async -> CaptureScriptResult
    var runningBundleIDs: @Sendable () async -> Set<String>

    static let live = CaptureAppleEvents(
        runAppleScript: { source in
            await CaptureScriptRunner.shared.run(source)
        },
        runningBundleIDs: {
            await MainActor.run {
                Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            }
        }
    )
}

// MARK: - AppleScript string escaping

enum AppleScriptEscaping {
    /// Escapes backslashes and quotes for a double-quoted literal. Newlines and
    /// other text (including Russian Unicode) pass through unchanged.
    nonisolated static func literal(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Full quoted expression for a possibly multi-line string. Each line is
    /// escaped and joined with `linefeed`, so newlines never sit raw inside a
    /// quoted literal.
    nonisolated static func multilineExpression(_ string: String) -> String {
        let normalized = string
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if normalized.isEmpty { return "\"\"" }
        let lines = normalized.components(separatedBy: "\n")
        let quoted = lines.map { "\"" + literal($0) + "\"" }
        return quoted.joined(separator: " & linefeed & ")
    }
}

// MARK: - Scripts

enum CaptureScript {
    /// Creates a note in Apple Notes. The running guard lives in the model;
    /// the inline `if application "Notes" is running` is defence in depth, so
    /// this script never launches the app on its own.
    nonisolated static func createNote(title: String, body: String) -> String {
        let normalizedTitle = title
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let firstLine = normalizedTitle.components(separatedBy: "\n")
            .first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let scriptTitle = (firstLine?.isEmpty ?? true) ? "Быстрая заметка" : firstLine!
        let escapedTitle = AppleScriptEscaping.literal(scriptTitle)
        let bodyExpression = AppleScriptEscaping.multilineExpression(body)
        return """
        if application "Notes" is running then
        tell application "Notes"
            make new note with properties {name: "\(escapedTitle)", body: \(bodyExpression)}
        end tell
        end if
        """
    }

    /// Returns newline-delimited unread inbox messages, each line with fields
    /// separated by the unit separator: id, subject, sender, date, snippet.
    nonisolated static func unreadMessages(limit: Int = 10) -> String {
        """
        if application "Mail" is running then
        set sep to (ASCII character 31)
        set outText to ""
        tell application "Mail"
            set msgList to (every message of inbox whose read status is false)
            set total to (count of msgList)
            if total > \(limit) then set total to \(limit)
            repeat with i from 1 to total
                set theMessage to item i of msgList
                set mid to ""
                set subj to ""
                set fromWho to ""
                set whenTxt to ""
                set snip to ""
                try
                    set mid to (id of theMessage) as text
                    set subj to (subject of theMessage) as text
                    set fromWho to (sender of theMessage) as text
                    set whenTxt to (date received of theMessage) as text
                end try
                try
                    set snip to (text 1 thru 180 of (content of theMessage))
                end try
                set outText to outText & mid & sep & subj & sep & fromWho & sep & whenTxt & sep & snip & (ASCII character 10)
            end repeat
            return outText
        end tell
        end if
        return ""
        """
    }

    /// Opens a message previously selected by integer id. The model only calls
    /// this after confirming Mail is running.
    nonisolated static func openMessage(messageID: String) -> String {
        """
        if application "Mail" is running then
        tell application "Mail"
            set targetList to (every message of inbox whose id is \(messageID))
            if (count of targetList) > 0 then
                open (item 1 of targetList)
            end if
        end tell
        end if
        """
    }
}

// MARK: - Mail message model and parser

struct MailMessage: Identifiable, Sendable, Equatable {
    let messageID: String
    let subject: String
    let sender: String
    let dateText: String
    let snippet: String

    var id: String { messageID }
}

enum MailParser {
    nonisolated static let fieldSeparator = "\u{1F}"

    nonisolated static func parseUnread(_ text: String) -> [MailMessage] {
        text.split(whereSeparator: { $0.isNewline })
            .compactMap { parseLine(String($0)) }
    }

    nonisolated static func parseLine(_ line: String) -> MailMessage? {
        let fields = line.components(separatedBy: fieldSeparator)
        guard fields.count >= 4 else { return nil }
        let messageID = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !messageID.isEmpty else { return nil }
        let subject = fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let sender = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let dateText = fields.count > 3 ? fields[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let snippet = fields.count > 4 ? fields[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return MailMessage(messageID: messageID, subject: subject, sender: sender, dateText: dateText, snippet: snippet)
    }
}
