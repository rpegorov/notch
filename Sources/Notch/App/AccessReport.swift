import AppKit
import ApplicationServices
import SwiftUI

/// Report prerequisites without opening applications, sending automation commands or requesting TCC access.
struct AccessReport: Identifiable, Sendable {
    enum State: String, Sendable {
        case granted = "Доступ есть"
        case denied = "Доступ закрыт"
        case needsConsent = "Нужно разрешение"
        case notRunning = "Не запущено"
        case limited = "Доступ ограничен"
        case unknown = "Не удалось проверить"
    }
    let id: String
    let state: State

    static func automationStatus(_ code: OSStatus) -> State {
        switch Int(code) {
        case Int(noErr): .granted
        case Int(errAEEventWouldRequireUserConsent): .needsConsent
        case Int(errAEEventNotPermitted): .denied
        case Int(procNotFound): .notRunning
        default: .unknown
        }
    }

    private static func calendarState(_ status: AgendaAccess) -> State {
        switch status {
        case .denied: .denied
        case .granted: .granted
        case .restricted, .writeOnly: .limited
        case .notDetermined: .needsConsent
        }
    }

    @MainActor static func read() async -> [AccessReport] {
        let calendar = EventKitAgendaService()
        var rows = [
            AccessReport(id: "Календарь", state: calendarState(calendar.access(.events))),
            AccessReport(id: "Напоминания", state: calendarState(calendar.access(.reminders))),
            AccessReport(id: "Универсальный доступ", state: AXIsProcessTrusted() ? .granted : .needsConsent)
        ]
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let targets = NativeMediaApp.allCases.map { ($0.name, $0.bundleID) } +
            [("Заметки", CaptureBundleID.notes), ("Почта", CaptureBundleID.mail)]
        for (name, bundle) in targets {
            guard running.contains(bundle) else {
                rows.append(.init(id: name, state: .notRunning))
                continue
            }
            let status = await Task.detached(priority: .utility) {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
                return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
            }.value
            rows.append(.init(id: name, state: automationStatus(status)))
        }
        return rows
    }
}

struct AccessReportView: View {
    @State private var reports: [AccessReport] = []
    @State private var loading = false
    @State private var expanded = false
    var body: some View {
        DisclosureGroup("Доступ к приложениям", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(reports) { report in
                    HStack {
                        Text(report.id)
                        Spacer()
                        Text(report.state.rawValue).foregroundStyle(report.state == .granted ? Color.mint : .secondary)
                    }
                }
                Button(loading ? "Проверка…" : "Проверить без запроса разрешений") {
                    loading = true
                    Task {
                        reports = await AccessReport.read()
                        loading = false
                    }
                }.disabled(loading)
            }.padding(.top, 6)
        }
    }
}
