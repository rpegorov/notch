import AppKit
import Foundation

/// Opens a macOS application by bundle identifier without prompting.
enum ApplicationLauncher {
    @MainActor static func open(bundleIdentifier: String) -> Bool {
        for candidate in Self.candidates(for: bundleIdentifier) {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: candidate).first {
                if running.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) else {
                continue
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
            return true
        }
        return false
    }

    nonisolated static func candidates(for bundleIdentifier: String) -> [String] {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [String] = []
        switch trimmed {
        case "com.apple.MobileSMSiMessage", "com.apple.MobileSMSSMS":
            result.append("com.apple.MobileSMS")
        default:
            break
        }
        if !result.contains(trimmed) {
            result.append(trimmed)
        }
        return result
    }
}

/// Known source applications for internal notifications and hook requests.
enum NotificationApplication {
    nonisolated static let orca = "com.stablyai.orca"
    nonisolated static let t3Code = "com.t3tools.t3code"
    nonisolated static let reminders = "com.apple.reminders"
    nonisolated static let calendar = "com.apple.iCal"

    nonisolated static func bundleIdentifier(forProvider provider: String) -> String? {
        let value = provider.lowercased()
        if value.contains("t3") { return t3Code }
        if value.contains("orca") { return orca }
        return nil
    }
}
