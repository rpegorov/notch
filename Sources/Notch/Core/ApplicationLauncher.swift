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
