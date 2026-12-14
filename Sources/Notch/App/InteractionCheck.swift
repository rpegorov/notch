import AppKit

/// In-process events only. Keep the panel transparent, unavailable for system input,
/// and completely outside every screen throughout the exercise.
@MainActor final class InteractionCheck {
    private let hub: Hub
    private let controller: PanelController
    private var window: NotchPanel { controller.panel }
    private var sequence = 0

    private let defaults: UserDefaults

    init(hub: Hub, defaults: UserDefaults) {
        self.defaults = defaults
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
        let topBarHeight = max(hub.surface.screenInset, 34)
        let expandedEar = NotchShape.expandedEarFillet
        let closedEar = NotchShape.closedEarFillet

        click(x: window.frame.midX - window.frame.minX, fromTop: window.frame.height / 2)
        print("After open", window.frame.size, hub.surface.section.rawValue)
        check(hub.surface.mode == .hub && hub.surface.section == .now, "notch click did not open Hub")
        check(
            window.frame.width == 920 + 2 * expandedEar && window.frame.height == topBarHeight + 258,
            "wrong expanded frame"
        )

        // Verify live resize via DashboardConfig while Hub is open.
        hub.dashboard.calendarMode = .month
        settle()
        check(window.frame.height == topBarHeight + 274, "month calendar mode did not resize Hub")
        hub.dashboard.setEnabled(.notifications, false)
        settle()
        check(window.frame.width == 720 + 2 * expandedEar, "disabling widget did not resize Hub")
        hub.dashboard.resetDefaults()
        settle()
        check(
            window.frame.width == 920 + 2 * expandedEar && window.frame.height == topBarHeight + 258,
            "resetDefaults did not restore Hub frame"
        )

        // Click "Полка" tab on the left of the top bar.
        click(x: 118, fromTop: topBarHeight / 2)
        check(hub.surface.section == .files, "file tab did not open")
        check(
            window.frame.width == 680 + 2 * expandedEar && window.frame.height == topBarHeight + 360,
            "wrong secondary section frame"
        )

        // Click close button (✕) on the right of the top bar.
        click(x: window.frame.width - 39, fromTop: topBarHeight / 2)
        check(hub.surface.mode == .idle, "close did not dismiss")
        print("After close", window.frame.size)
        check(
            window.frame.width < 348 && window.frame.height == max(5, hub.surface.screenInset),
            "idle frame did not recover"
        )

        hub.surface.receive(.init(symbol: "timer", title: "Fixture", detail: "", section: .day))
        settle()
        check(
            window.frame.width == 348 + 2 * closedEar && window.frame.height == hub.surface.screenInset + 64,
            "wrong card frame"
        )
        click(x: 100, fromTop: hub.surface.screenInset + 28)
        check(hub.surface.section == .day && hub.surface.mode == .hub, "card routing failed")

        // Switch DayView segmented control to "Фокус" and toggle Pomodoro.
        click(x: 119, fromTop: topBarHeight + 22)
        click(x: 44, fromTop: topBarHeight + 110)
        check(hub.agenda.pomodoro.isRunning, "Pomodoro did not start")
        let deadline = hub.agenda.pomodoro.endDate
        click(x: 44, fromTop: topBarHeight + 110)
        check(!hub.agenda.pomodoro.isRunning && hub.agenda.pomodoroRemaining > 0, "Pomodoro did not pause")
        check(deadline != nil && hub.agenda.pomodoroRemaining < 25 * 60, "elapsed time not accounted for")
        print("Focus tab: timer started and paused")

        window.cancelOperation(nil)
        settle()
        check(hub.surface.mode == .idle, "cancel did not dismiss")

        var paused = false
        hub.external.send = { id, command in
            if case .pause = command { paused = id == "sample" }
        }
        hub.external.players = [
            .init(
                id: "sample",
                source: "IINA",
                title: "Fixture",
                artist: "",
                isPlaying: true,
                position: 50,
                duration: 120,
                updated: Date()
            )
        ]
        settle()
        guard case .card(let card) = hub.surface.mode, card.track != nil else {
            check(false, "track did not appear")
            return
        }
        click(x: window.frame.width - 45, fromTop: hub.surface.screenInset + 32)
        check(paused, "compact pause did not reach the selected source")

        checkLocalKeys()
        settle()
        checkLocalKeys(brightness: true)
        settle()
        if hub.surface.screenInset >= 24 {
            check(
                window.frame.width == hub.surface.cameraWidth + 2 * HUDStyle.inline.earWidth + 2 * closedEar
                    && window.frame.height == max(hub.surface.screenInset, 32),
                "wrong inline HUD frame"
            )
            click(x: 50, fromTop: window.frame.height / 2)
        } else {
            check(window.frame.width == 216 && window.frame.height == 34, "wrong fallback pill HUD frame")
            click(x: 100, fromTop: 17)
        }
        check(hub.surface.section == .now && hub.surface.mode == .hub, "HUD routing failed")
        print("Playback card, pause dispatch and HUD routing OK")

        hub.surface.open(.settings)
        settle()
        click(x: window.frame.width - 80, fromTop: topBarHeight + 333)
        check(!hub.menuBar.visible && !MenuBarPreference(defaults: defaults).visible, "menu icon did not stay hidden")
        controller.close()
        settle()
        click(x: window.frame.width / 2, fromTop: window.frame.height / 2)
        check(hub.surface.mode == .hub, "hidden icon disabled the notch")
        hub.surface.open(.settings)
        settle()
        click(x: window.frame.width - 80, fromTop: topBarHeight + 333)
        check(hub.menuBar.visible && MenuBarPreference(defaults: defaults).visible, "menu icon did not return")
        print("Menu icon preference, notch access and restoration OK")

        controller.close()
        settle()
        let expectedMusicWidth = hub.surface.cameraWidth + 2 * MusicIndicator.line.shoulder + 2 * closedEar
        let expectedMusicHeight = max(30, hub.surface.screenInset)
        check(
            window.frame.width == expectedMusicWidth && window.frame.height == expectedMusicHeight,
            "missing or overhanging music shoulders"
        )
        paused = false
        click(x: window.frame.width - closedEar - 18, fromTop: window.frame.height / 2)
        check(paused, "music shoulder did not send pause")
        click(x: closedEar + 18, fromTop: window.frame.height / 2)
        check(hub.surface.mode == .mini, "artwork did not expand the mini player")
        click(x: window.frame.width / 2, fromTop: 16)
        check(hub.surface.mode == .hub && hub.surface.section == .now, "mini player did not open Hub")

        hub.surface.transition(.quick)
        settle()
        click(x: 70, fromTop: 66)
        check(hub.surface.mode == .hub && hub.surface.section == .now, "quick menu did not open Hub")

        hub.surface.privateMode = true
        controller.close()
        settle()
        check(window.frame.width == hub.surface.cameraWidth, "private mode exposed music")
        print("Music shoulders, mini player, quick menu and privacy OK")
        controller.stop()
        print("Offscreen panel clicks and restored geometry OK")
    }

    // Construct the same AppKit packet as a media key without posting a global event.
    private func checkLocalKeys(brightness: Bool = false) {
        let code = brightness ? 0x20a00 : 0x00a00
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: code,
            data2: -1
        )?.cgEvent else { exit(14) }
        var keys = HUDKeySequence()
        let handled = keys.consume(event: event) { key, fine in
            let level = LevelHUD(key.isDisplay ? .brightness : .volume, key.adjusted(0.5, fine: fine))
            hub.surface.receive(level.activity)
            return key == (brightness ? .brighter : .louder)
        }
        check(handled, "system key event decoding")
        guard case .card(let event) = hub.surface.mode, event.hud?.level == 0.5625 else {
            check(false, "missing HUD")
            return
        }
    }

    private func check(_ condition: Bool, _ message: String) {
        guard condition else {
            print(
                "Interaction failure:",
                message,
                window.frame,
                "alpha",
                window.alphaValue,
                "ignores",
                window.ignoresMouseEvents,
                "active",
                NSApp.isActive,
                "key",
                window.isKeyWindow
            )
            window.orderOut(nil)
            exit(12)
        }
    }

    private func assertSafe() {
        check(
            window.alphaValue == 0 && window.ignoresMouseEvents && !NSApp.isActive
                && NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) },
            "offscreen boundary"
        )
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
            guard let event = NSEvent.mouseEvent(
                with: type,
                location: NSPoint(x: x, y: window.frame.height - fromTop),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: sequence,
                clickCount: 1,
                pressure: 1
            ) else { exit(13) }
            return event
        }
        let down = event(.leftMouseDown)
        let up = event(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(down)
        if let released = NSApp.nextEvent(
            matching: .leftMouseUp,
            until: .distantPast,
            inMode: .default,
            dequeue: true
        ), released.windowNumber == window.windowNumber {
            window.sendEvent(released)
        }
        settle()
    }
}
