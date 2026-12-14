import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class NotchHost<Content: View>: NSHostingView<Content> {
    var onHoverChanged: (Bool) -> Void = { _ in }
    private var hoverTrackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        if let window, window.frame.contains(NSEvent.mouseLocation) {
            options.insert(.assumeInside)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: options,
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged(false)
    }
}

final class NotchPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command && event.charactersIgnoringModifiers == "," {
            openSettings()
            return true
        }
        if flags == .command,
           let editor = firstResponder as? NSTextView {
            switch Int(event.keyCode) {
            case 0: editor.selectAll(nil)
            case 6: editor.undoManager?.undo()
            case 7: editor.cut(nil)
            case 8: editor.copy(nil)
            case 9: editor.paste(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    var allowsKeyInput = true
    override var canBecomeKey: Bool { allowsKeyInput }
    override var canBecomeMain: Bool { false }
    var closeHub: () -> Void = {}
    var openSettings: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { closeHub() }
}

struct TopEdge {
    let frame: CGRect
    let inset: CGFloat
    let leftEnd: CGFloat?
    let rightStart: CGFloat?

    var center: CGFloat {
        guard let leftEnd, let rightStart else { return frame.midX }
        return (leftEnd + rightStart) / 2
    }

    var cameraWidth: CGFloat { max(84, (rightStart ?? 0) - (leftEnd ?? 0)) }

    func effectiveHUDStyle(_ style: HUDStyle = .current) -> HUDStyle {
        if style == .inline && inset < 24 {
            return .pill
        }
        return style
    }

    func rect(
        _ mode: Surface.Mode,
        shoulder: CGFloat = 0,
        hubSize: CGSize = CGSize(width: 920, height: 258),
        hudStyle: HUDStyle? = nil
    ) -> CGRect {
        let raw: CGSize
        switch mode {
        case .idle:
            if shoulder > 0 {
                raw = .init(
                    width: cameraWidth + 2 * shoulder + 2 * NotchShape.closedEarFillet,
                    height: max(inset, 30)
                )
            } else {
                raw = .init(width: cameraWidth, height: max(inset, 5))
            }
        case .mini:
            raw = .init(
                width: max(356, cameraWidth + 2 * shoulder) + 2 * NotchShape.closedEarFillet,
                height: max(inset, 30) + 124
            )
        case .quick:
            raw = .init(width: 336, height: 262)
        case .hub:
            raw = .init(
                width: hubSize.width + 2 * NotchShape.expandedEarFillet,
                height: hubSize.height + max(inset, 34)
            )
        case .card(let event):
            if event.hud != nil {
                let style = effectiveHUDStyle(hudStyle ?? .current)
                switch style {
                case .inline:
                    raw = .init(
                        width: cameraWidth + 2 * style.earWidth + 2 * NotchShape.closedEarFillet,
                        height: max(inset, 32)
                    )
                case .pill:
                    raw = .init(width: 216, height: 34)
                case .bottomBar:
                    raw = .init(
                        width: max(cameraWidth + 24, 224) + 2 * NotchShape.closedEarFillet,
                        height: max(inset, 28) + 20
                    )
                }
            } else {
                raw = .init(
                    width: 348 + 2 * NotchShape.closedEarFillet,
                    height: 64 + inset
                )
            }
        case .drop:
            raw = .init(
                width: 410 + 2 * NotchShape.expandedEarFillet,
                height: 118 + inset
            )
        }
        let width = min(raw.width, frame.width)
        let height = min(raw.height, frame.height)
        return CGRect(x: (center - width / 2).rounded(), y: frame.maxY - height, width: width, height: height)
    }
}

@MainActor final class PanelController: NSObject {
    let hub: Hub
    private let offscreen: Bool
    let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
    private var currentScreen: NSScreen?
    private var outside: Any?
    private var local: Any?
    private var keyboard: Keyboard?
    private var dragObserver: Any?
    private var item: NSStatusItem?
    private var hoverTask: Task<Void, Never>?
    private var autoHideTask: Task<Void, Never>?

    enum AutoHideDecision: Equatable {
        case ignore
        case deferWhileBusy
        case close
    }

    nonisolated static func autoHideDecision(
        offscreen: Bool,
        enabled: Bool,
        mode: Surface.Mode,
        pointerInsidePanel: Bool,
        isEditingText: Bool,
        hasTransientOverlay: Bool,
        mouseButtonsPressed: Bool
    ) -> AutoHideDecision {
        guard !offscreen, enabled, mode == .hub || mode == .mini,
              !pointerInsidePanel, !isEditingText else {
            return .ignore
        }
        if hasTransientOverlay || mouseButtonsPressed {
            return .deferWhileBusy
        }
        return .close
    }

    init(hub: Hub, offscreen: Bool = false) {
        self.offscreen = offscreen
        self.hub = hub
        super.init()
        let surface = hub.surface
        panel.allowsKeyInput = !offscreen
        panel.title = "Notch"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        let host = NotchHost(rootView: NotchRoot().environment(hub))
        host.onHoverChanged = { [weak self] hovering in
            self?.handleNotchHover(hovering)
        }
        panel.contentView = host
        panel.closeHub = { [weak self] in self?.close() }
        panel.openSettings = { [weak self] in self?.hub.openSettings() }
        surface.change = { [weak self] in self?.display($0) }
        surface.dismiss = { [weak self] in self?.close() }
        surface.onLayoutChange = { [weak self] in
            guard let self, self.hub.surface.mode == .hub else { return }
            self.display(.hub)
        }
    }

    private func setMenuBarIcon(_ visible: Bool) {
        guard visible else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Notch")
        item.button?.target = self
        item.button?.action = #selector(showMenu)
        self.item = item
    }

    func install() {
        hub.menuBar.bind { [weak self] in self?.setMenuBarIcon($0) }
        hub.dashboard.onLayoutChange = { [weak self] in
            guard let self, self.hub.surface.mode == .hub else { return }
            self.display(.hub)
        }
        keyboard = Keyboard { [weak self] in self?.toggle() }
        hub.shortcutAvailable = keyboard?.register() == true
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfOpen() }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let handled = MainActor.assumeIsolated {
                if self?.panel.isKeyWindow == true { self?.close(); return true }
                return false
            }
            return handled ? nil : event
        }
        dragObserver = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let kind = event.type
            MainActor.assumeIsolated { self?.drag(kind) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reposition),
            name: NSWorkspace.didWakeNotification, object: nil)
        display(.idle)
    }

    private func drag(_ type: NSEvent.EventType) {
        let location = NSEvent.mouseLocation
        if hub.surface.mode == .drop {
            if type == .leftMouseUp || !panel.frame.insetBy(dx: -20, dy: -25).contains(location) {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(130))
                    if let self, self.hub.surface.mode == .drop,
                       type == .leftMouseUp || !self.panel.frame.contains(NSEvent.mouseLocation) { self.close() }
                }
            }
        } else if hub.surface.mode == .idle, type == .leftMouseDragged,
                  let s = screenUnderPointer, location.y >= s.frame.maxY - 16,
                  abs(location.x - s.frame.midX) < 124,
                  !(NSPasteboard(name: .drag).types ?? []).isEmpty {
            hub.surface.transition(.drop)
        }
    }

    private var screenUnderPointer: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
    }

    @objc private func showMenu() {
        guard UserDefaults.standard.object(forKey: "style.quickMenu") as? Bool ?? true else { toggle(); return }
        if hub.surface.mode == .quick { close() }
        else {
            currentScreen = item?.button?.window?.screen
            hub.surface.transition(.quick)
        }
    }

    @objc private func toggle() {
        if hub.surface.mode == .hub { close() } else { hub.surface.open(.now) }
    }
    @objc private func reposition() {
        currentScreen = nil
        display(hub.surface.mode)
    }
    private func closeIfOpen() {
        guard panel.attachedSheet == nil, panel.childWindows?.isEmpty != false,
              !NSApp.windows.contains(where: { $0 != panel && $0.isVisible && $0.isKeyWindow }) else { return }
        if hub.surface.mode != .idle { close() }
    }

    func close() {
        autoHideTask?.cancel()
        autoHideTask = nil
        hub.surface.transition(.idle)
        if panel.isKeyWindow { panel.resignKey() }
    }

    private var hasTransientOverlay: Bool {
        panel.attachedSheet != nil
            || (panel.childWindows ?? []).contains(where: \.isVisible)
            || NSApp.windows.contains {
                $0 !== panel && $0.isVisible && $0.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
            }
    }

    private func handleNotchHover(_ hovering: Bool) {
        hoverTask?.cancel()
        hoverTask = nil
        if hovering {
            autoHideTask?.cancel()
            autoHideTask = nil
            guard !offscreen, hub.surface.mode == .idle else { return }
            let expandOnHover = UserDefaults.standard.object(forKey: "expandOnHover") as? Bool ?? true
            guard expandOnHover else { return }
            let storedDelay = UserDefaults.standard.double(forKey: "hoverOpenDelay")
            let delay = (0.3...1.5).contains(storedDelay) ? storedDelay : 0.6
            hoverTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      let self,
                      self.hub.surface.mode == .idle,
                      NSEvent.pressedMouseButtons == 0,
                      self.panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) else {
                    return
                }
                self.hub.surface.open(.now)
            }
        } else {
            scheduleAutoHide()
        }
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = nil
        let autoHideEnabled = UserDefaults.standard.object(forKey: "autoHideOnMouseExit") as? Bool ?? true
        let mode = hub.surface.mode
        guard !offscreen, autoHideEnabled, mode == .hub || mode == .mini else { return }
        autoHideTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(450))
            } catch {
                return
            }
            while !Task.isCancelled {
                guard let self else { return }
                let enabled = UserDefaults.standard.object(forKey: "autoHideOnMouseExit") as? Bool ?? true
                let decision = Self.autoHideDecision(
                    offscreen: self.offscreen,
                    enabled: enabled,
                    mode: self.hub.surface.mode,
                    pointerInsidePanel: self.panel.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation),
                    isEditingText: self.panel.isKeyWindow && self.panel.firstResponder is NSTextView,
                    hasTransientOverlay: self.hasTransientOverlay,
                    mouseButtonsPressed: NSEvent.pressedMouseButtons != 0
                )
                switch decision {
                case .ignore:
                    return
                case .deferWhileBusy:
                    do {
                        try await Task.sleep(for: .milliseconds(250))
                    } catch {
                        return
                    }
                case .close:
                    self.close()
                    return
                }
            }
        }
    }

    private func display(_ mode: Surface.Mode) {
        if mode != .idle {
            hoverTask?.cancel()
            hoverTask = nil
        } else {
            autoHideTask?.cancel()
            autoHideTask = nil
        }
        let builtIn = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        let active = screenUnderPointer ?? NSScreen.main
        guard let s = mode == .idle ? (builtIn ?? active) : (currentScreen ?? active ?? builtIn) else { return }
        currentScreen = mode == .idle ? nil : s
        let edge = TopEdge(frame: s.frame, inset: s.safeAreaInsets.top,
                           leftEnd: s.auxiliaryTopLeftArea?.maxX, rightStart: s.auxiliaryTopRightArea?.minX)
        hub.surface.screenInset = edge.inset
        hub.isOpen = mode == .hub
        hub.surface.cameraWidth = edge.cameraWidth
        let hubSize = hub.dashboard.contentSize(for: hub.surface.section)
        let hudStyle = HUDStyle.current
        var rect = edge.rect(
            mode,
            shoulder: hub.surface.musicShoulder,
            hubSize: hubSize,
            hudStyle: hudStyle
        )
        if mode == .quick {
            hub.surface.screenInset = 0
            let status = item?.button?.window?.frame
            let anchor = status?.midX ?? s.frame.midX
            rect.origin.x = max(s.frame.minX, min(anchor - rect.width / 2, s.frame.maxX - rect.width))
            rect.origin.y = (status?.minY ?? s.visibleFrame.maxY) - rect.height - 4
        }
        if case .card(let item) = mode, item.hud != nil {
            let effectiveStyle = edge.effectiveHUDStyle(hudStyle)
            if effectiveStyle == .pill {
                let position = HUDPosition.current == .notch ? .floating : HUDPosition.current
                let visible = s.visibleFrame.intersection(s.frame.insetBy(dx: 0, dy: edge.inset))
                rect = position.rect(size: CGSize(width: 216, height: 34), visible: visible)
                hub.surface.screenInset = 0
            }
        }
        if offscreen {
            rect.origin.x = (NSScreen.screens.map { $0.frame.minX }.min() ?? 0) - 4096
            rect.origin.y = (NSScreen.screens.map { $0.frame.minY }.min() ?? 0) - 4096
        }
        panel.setFrame(rect, display: true)
        guard !offscreen else { return }
        panel.orderFrontRegardless()
        if mode == .hub || mode == .quick { panel.makeKey() }
    }

    func stop() {
        hoverTask?.cancel()
        hoverTask = nil
        autoHideTask?.cancel()
        autoHideTask = nil
        hub.menuBar.bind(nil)
        setMenuBarIcon(false)
        keyboard?.stop()
        for monitor in [outside, local, dragObserver].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        outside = nil
        local = nil
        dragObserver = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        panel.orderOut(nil)
    }
}
