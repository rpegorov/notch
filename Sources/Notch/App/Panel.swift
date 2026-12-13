import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class NotchHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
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

    func rect(_ mode: Surface.Mode, shoulder: CGFloat = 0) -> CGRect {
        let raw: CGSize
        switch mode {
        case .idle:
            raw = .init(width: cameraWidth + 2 * shoulder, height: shoulder > 0 ? max(inset, 30) + 4 : max(inset, 5))
        case .mini: raw = .init(width: max(380, cameraWidth + 2 * shoulder), height: max(inset, 30) + 154)
        case .quick: raw = .init(width: 336, height: 262)
        case .hub: raw = .init(width: 496, height: 462 + inset)
        case .card(let event):
            let size = event.hud == nil ? CGSize(width: 348, height: 64) : HUDStyle.current.size
            raw = .init(width: size.width, height: size.height + inset)
        case .drop: raw = .init(width: 410, height: 118 + inset)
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
        panel.contentView = NotchHost(rootView: NotchRoot().environment(hub))
        panel.closeHub = { [weak self] in self?.close() }
        surface.change = { [weak self] in self?.display($0) }
        surface.dismiss = { [weak self] in self?.close() }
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
        hub.surface.transition(.idle)
        if panel.isKeyWindow { panel.resignKey() }
    }

    private func display(_ mode: Surface.Mode) {
        let builtIn = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        let active = screenUnderPointer ?? NSScreen.main
        guard let s = mode == .idle ? (builtIn ?? active) : (currentScreen ?? active ?? builtIn) else { return }
        currentScreen = mode == .idle ? nil : s
        let edge = TopEdge(frame: s.frame, inset: s.safeAreaInsets.top,
                           leftEnd: s.auxiliaryTopLeftArea?.maxX, rightStart: s.auxiliaryTopRightArea?.minX)
        hub.surface.screenInset = edge.inset
        hub.isOpen = mode == .hub
        hub.surface.cameraWidth = edge.cameraWidth
        var rect = edge.rect(mode, shoulder: hub.surface.musicShoulder)
        if mode == .quick {
            hub.surface.screenInset = 0
            let status = item?.button?.window?.frame
            let anchor = status?.midX ?? s.frame.midX
            rect.origin.x = max(s.frame.minX, min(anchor - rect.width / 2, s.frame.maxX - rect.width))
            rect.origin.y = (status?.minY ?? s.visibleFrame.maxY) - rect.height - 4
        }
        if case .card(let item) = mode, item.hud != nil, HUDPosition.current != .notch {
            let visible = s.visibleFrame.intersection(s.frame.insetBy(dx: 0, dy: edge.inset))
            rect = HUDPosition.current.rect(size: HUDStyle.current.size, visible: visible)
            hub.surface.screenInset = 0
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
