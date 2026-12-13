import AppKit

/// In-process events only. Keep the panel transparent, unavailable for system input,
/// and completely outside every screen throughout the exercise.
@MainActor final class InteractionCheck {
    private let hub: Hub
    private let controller: PanelController
    private var window: NotchPanel { controller.panel }
    private var sequence = 0

    init(hub: Hub) {
        self.hub = hub
        self.controller = PanelController(hub: hub, offscreen: true)
    }

    func run() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard home.lastPathComponent.hasPrefix("notch-smoke-"),
              home.path == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else { exit(2) }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        hub.surface.transition(.idle)
        assertSafe()
        window.orderFrontRegardless()
        settle()
        print("Idle", window.frame.size)
        click(x: window.frame.midX - window.frame.minX, fromTop: window.frame.height / 2)
        print("After open", window.frame.size, hub.surface.section.rawValue)
        check(hub.surface.mode == .hub, "notch click did not open Hub")
        check(window.frame.width == 496 && window.frame.height == hub.surface.screenInset + 462, "wrong expanded frame")
        click(x: 117, fromTop: hub.surface.screenInset + 24)
        check(hub.surface.section == .files, "file tab did not open")
        click(x: window.frame.width - 32, fromTop: hub.surface.screenInset + 24)
        check(hub.surface.mode == .idle, "close did not dismiss")
        print("After close", window.frame.size)
        check(window.frame.width < 348 && window.frame.height == max(5, hub.surface.screenInset), "idle frame did not recover")
        hub.surface.receive(.init(symbol: "timer", title: "Fixture", detail: "", section: .day))
        settle()
        check(window.frame.width == 348 && window.frame.height == hub.surface.screenInset + 64, "wrong card frame")
        click(x: 100, fromTop: hub.surface.screenInset + 28)
        check(hub.surface.section == .day && hub.surface.mode == .hub, "card routing failed")
        click(x: 109, fromTop: hub.surface.screenInset + 72)
        click(x: 34, fromTop: hub.surface.screenInset + 160)
        check(hub.agenda.pomodoro.isRunning, "Pomodoro did not start")
        let deadline = hub.agenda.pomodoro.endDate
        click(x: 34, fromTop: hub.surface.screenInset + 160)
        check(!hub.agenda.pomodoro.isRunning && hub.agenda.pomodoroRemaining > 0, "Pomodoro did not pause")
        check(deadline != nil && hub.agenda.pomodoroRemaining < 25 * 60, "elapsed time not accounted for")
        print("Focus tab: timer started and paused")
        window.cancelOperation(nil)
        settle()
        check(hub.surface.mode == .idle, "cancel did not dismiss")
        controller.stop()
        print("Offscreen panel clicks and restored geometry OK")
    }

    private func check(_ condition: Bool, _ message: String) {
        guard condition else {
            print("Interaction failure:", message, window.frame, "alpha", window.alphaValue,
                  "ignores", window.ignoresMouseEvents, "active", NSApp.isActive, "key", window.isKeyWindow)
            window.orderOut(nil)
            exit(12)
        }
    }

    private func assertSafe() {
        check(window.alphaValue == 0 && window.ignoresMouseEvents && !NSApp.isActive &&
              NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) }, "offscreen boundary")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.32))
        window.contentView?.layoutSubtreeIfNeeded()
        assertSafe()
    }

    private func click(x: CGFloat, fromTop: CGFloat) {
        assertSafe()
        func event(_ type: NSEvent.EventType) -> NSEvent {
            sequence += 1
            guard let event = NSEvent.mouseEvent(with: type,
                location: NSPoint(x: x, y: window.frame.height - fromTop), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: sequence, clickCount: 1, pressure: 1) else { exit(13) }
            return event
        }
        let down = event(.leftMouseDown)
        let up = event(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(down)
        if let released = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true),
           released.windowNumber == window.windowNumber { window.sendEvent(released) }
        settle()
    }
}
