import AppKit
import Observation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "Общие"
    case appearance = "Оформление"
    case dashboard = "Главное окно"
    case audioHUD = "Звук и яркость"
    case notifications = "Календарь и звук"
    case integrations = "Интеграции"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintpalette.fill"
        case .dashboard: "square.grid.2x2.fill"
        case .audioHUD: "speaker.wave.2.fill"
        case .notifications: "bell.badge.fill"
        case .integrations: "puzzlepiece.extension.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: .blue
        case .appearance: .purple
        case .dashboard: .cyan
        case .audioHUD: .mint
        case .notifications: .orange
        case .integrations: .indigo
        }
    }
}

@MainActor @Observable final class SettingsNavigationState {
    var selectedTab: SettingsTab = .general
}

@MainActor final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let hub: Hub
    private let offscreen: Bool
    private let state = SettingsNavigationState()
    private var window: NSWindow?
    var onBeforeShow: () -> Void = {}

    init(hub: Hub, offscreen: Bool = false) {
        self.hub = hub
        self.offscreen = offscreen
        super.init()
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            state.selectedTab = tab
        }
        onBeforeShow()
        guard !offscreen else { return }
        let target = ensureWindow()
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.minSize = NSSize(width: 700, height: 480)
        created.title = "Настройки Notch"
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.contentViewController = NSHostingController(
            rootView: SettingsWindowView(navigation: state).environment(hub)
        )
        created.center()
        self.window = created
        return created
    }
}
