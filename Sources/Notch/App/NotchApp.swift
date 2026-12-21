import SwiftUI
import AppKit

@main struct NotchApp {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        if args.contains("--check-updates") {
            probeUpdates()
            return
        }
        if args.contains("--native-media") {
            NativeMedia.serve()
            return
        }
        if args.contains("--check-access") {
            _ = NSApplication.shared
            for row in await AccessReport.read() { print(row.id, "·", row.state.rawValue) }
            return
        }
        if args.contains("--check-controls") {
            probeControls()
            return
        }
        if let i = args.firstIndex(of: "--check-drafta"), args.indices.contains(i + 1) {
            do {
                if try await !CaptureProbe.check(query: args[i + 1]) { exit(2) }
            } catch { print("Drafta unavailable"); exit(1) }
            return
        }
        if args.contains("--check-orca") {
            do {
                let client = Orca()
                for host in try await client.hosts() {
                    let result = try await client.list(host)
                    print("\(host.name): \(result.agents.count) sessions, truncated=\(result.truncated)")
                }
            } catch { print(error.localizedDescription); exit(1) }
            return
        }
        launch(args)
    }

    @MainActor private static func probeUpdates() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let updates = Updates()
        updates.start()
        guard updates.available else { print("No configured update channel"); exit(2) }
        updates.inspect()
        let deadline = Date().addingTimeInterval(50)
        while updates.inspectResult == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard let result = updates.inspectResult else { print("Sparkle check timed out"); exit(3) }
        print(result)
        if !result.hasPrefix("Verified") { exit(4) }
    }

    @MainActor static func probeControls() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controls = ControlsModel()
        controls.start()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        if let id = controls.builtInID, let value = BuiltInBrightness.shared?.read(id) {
            print("DisplayServices readback", Int((value * 100).rounded()))
        }
        print("audio inputs=\(controls.inputs.count) outputs=\(controls.outputs.count) adjustable=\(controls.isVolumeAdjustable)")
        print("screens=\(controls.displays.count) brightness=\(controls.brightnessAvailable ? String(controls.brightnessPercent) : "unavailable") \(controls.betterDisplay.detail)")
        controls.stop()
    }

    @MainActor static func launch(_ args: [String]) {
        let application = NSApplication.shared
        application.setActivationPolicy(args.contains("--check-ui") ? .prohibited : .accessory)
        if args.contains("--check-ui") {
            let suite = "notch-smoke-" + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: suite) else { exit(2) }
            defer { defaults.removePersistentDomain(forName: suite) }
            // SwiftUI views and HUDStyle.current read standard defaults; keep the
            // offscreen interaction check independent of the user's HUD preferences.
            UserDefaults.standard.setVolatileDomain([
                "hud.style": HUDStyle.inline.rawValue,
                "hud.position": HUDPosition.notch.rawValue,
                "style.notch": Skin.obsidian.rawValue,
                "style.hub": Skin.obsidian.rawValue,
                "style.menu": Skin.obsidian.rawValue,
                "style.indicator": MusicIndicator.automatic.rawValue,
                "expandOnHover": true,
                "autoHideOnMouseExit": true,
                "style.quickMenu": true
            ], forName: UserDefaults.argumentDomain)
            InteractionCheck(hub: Hub(defaults: defaults, playSounds: false), defaults: defaults).run()
            return
        }
        let silent = args.contains("--smoke") || args.contains("--render")
        let delegate = NotchDelegate(playSounds: !silent)
        if args.contains("--smoke") {
            delegate.smoke()
            return
        }
        if let i = args.firstIndex(of: "--render"), args.indices.contains(i + 1) {
            delegate.render(path: args[i + 1], example: args.contains("--player-example"))
            return
        }
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor final class NotchDelegate: NSObject, NSApplicationDelegate {
    let hub: Hub
    var controller: PanelController?
    var settingsController: SettingsWindowController?

    init(playSounds: Bool = true) {
        self.hub = Hub(playSounds: playSounds)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = PanelController(hub: hub)
        controller = panel
        let settings = SettingsWindowController(hub: hub)
        settings.onBeforeShow = { [weak panel] in panel?.close() }
        settingsController = settings
        hub.openSettings = { [weak self] in self?.openSettingsMenu() }
        installMainMenu()
        hub.surface.hideSecondary = { NSApp.currentSystemPresentationOptions.contains(.fullScreen) }
        panel.install()
        hub.start(manageHUD: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hide),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hide),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        for name in [
            NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumeChanged(_:)), name: name, object: nil)
        }
    }

    @objc func openSettingsMenu() {
        settingsController?.show()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Настройки…", action: #selector(openSettingsMenu), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Завершить Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Правка")
        editMenu.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Повторить", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Окно")
        windowMenu.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func volumeChanged(_ note: Notification) {
        guard UserDefaults.standard.bool(forKey: "showVolumes"),
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
              url.path.hasPrefix("/Volumes/") else { return }
        let mounted = note.name == NSWorkspace.didMountNotification
        hub.surface.receive(.init(symbol: "externaldrive", title: url.lastPathComponent,
                                  detail: mounted ? "Диск подключён" : "Диск извлечён", section: .files, priority: 4))
    }

    @objc func resume() {
        hub.surface.suspended = false
        hub.controls.handleSystemWake()
    }

    @objc func hide() {
        hub.surface.suspended = true
        hub.surface.clearHistory()
        controller?.close()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let session = hub.controls.hudSession
        guard session.needsRestore else { return .terminateNow }
        Task {
            await session.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        hub.stop()
    }

    /// Exercise the actual SwiftUI hierarchy in an unordered host, without stealing focus.
    func render(path: String, example: Bool) {
        let container = URL(fileURLWithPath: path, isDirectory: true)
        let defaults = UserDefaults.standard
        let trackedKeys = [
            "style.notch",
            "style.hub",
            "style.menu",
            "style.indicator",
            "hud.style",
            "hud.position",
            "hud.tint",
            "hud.motion",
            "hud.percent",
            "hud.duration"
        ]
        let savedValues = Dictionary(uniqueKeysWithValues: trackedKeys.map { ($0, defaults.object(forKey: $0)) })
        let savedCalendarMode = hub.dashboard.calendarMode
        defer {
            for (key, value) in savedValues {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            hub.dashboard.calendarMode = savedCalendarMode
        }

        defaults.set(Skin.obsidian.rawValue, forKey: "style.notch")
        defaults.set(Skin.obsidian.rawValue, forKey: "style.hub")
        defaults.set(Skin.obsidian.rawValue, forKey: "style.menu")
        defaults.set(MusicIndicator.line.rawValue, forKey: "style.indicator")
        defaults.set(HUDStyle.inline.rawValue, forKey: "hud.style")
        defaults.set(HUDPosition.notch.rawValue, forKey: "hud.position")
        defaults.set(HUDTint.auto.rawValue, forKey: "hud.tint")
        defaults.set(HUDMotion.smooth.rawValue, forKey: "hud.motion")
        defaults.set(true, forKey: "hud.percent")
        defaults.set(1.2, forKey: "hud.duration")
        hub.dashboard.calendarMode = .week

        if example || hub.external.players.isEmpty {
            hub.external.players = [
                .init(
                    id: "sample",
                    source: "IINA",
                    title: "Night Train",
                    artist: "Live Session",
                    isPlaying: true,
                    position: 97,
                    duration: 249,
                    updated: Date()
                )
            ]
        }
        if !example {
            hub.controls.start()
        }
        defer { hub.controls.stop() }
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))

        let edge = TopEdge(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            inset: 32,
            leftEnd: 628,
            rightStart: 812
        )
        let initialSize = edge.rect(.hub, hubSize: hub.dashboard.contentSize(for: .now)).size
        let window = NSPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let view = NSHostingView(rootView: NotchRoot().environment(hub))
        window.contentView = view
        hub.surface.screenInset = edge.inset
        hub.surface.cameraWidth = edge.cameraWidth

        hub.surface.open(.now)
        hub.surface.receive(.init(
            symbol: "terminal",
            title: "Codex · запрос подтверждения",
            detail: "Запустить swift test в eider",
            section: .agents,
            priority: 1,
            source: "sample.agent"
        ))
        hub.surface.receive(.init(
            symbol: "calendar",
            title: "Синк команды через 5 мин",
            detail: "Google Meet · 11:00",
            section: .day,
            priority: 2,
            source: "sample.day"
        ))
        hub.surface.receive(.init(
            symbol: "bell",
            title: "Telegram · Анна",
            detail: "Посмотри макет уведомлений",
            section: .inbox,
            priority: 3,
            source: "sample.banner"
        ))
        hub.surface.receive(.init(
            symbol: "externaldrive",
            title: "SSD Backup подключён",
            detail: "Доступно 412 ГБ",
            section: .files,
            priority: 3,
            source: "sample.disk"
        ))

        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            func capture(_ name: String) throws {
                RunLoop.current.run(until: Date().addingTimeInterval(example ? 0.35 : 0.28))
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
                try png.write(to: container.appending(path: name))
            }

            for (i, section) in SectionID.allCases.enumerated() {
                window.setContentSize(edge.rect(.hub, hubSize: hub.dashboard.contentSize(for: section)).size)
                hub.surface.open(section)
                try capture("screen-\(i).png")
            }

            if let player = hub.media.resolveActive(externalPlayers: hub.external.players) {
                hub.surface.screenInset = edge.inset
                hub.surface.musicShoulder = MusicIndicator.line.shoulder
                window.setContentSize(edge.rect(.idle, shoulder: hub.surface.musicShoulder).size)
                hub.surface.transition(.idle)
                try capture("compact.png")

                window.setContentSize(edge.rect(.mini, shoulder: hub.surface.musicShoulder).size)
                hub.surface.transition(.mini)
                try capture("mini.png")

                hub.surface.screenInset = 0
                window.setContentSize(edge.rect(.quick).size)
                hub.surface.transition(.quick)
                try capture("menu.png")

                hub.surface.screenInset = edge.inset
                let trackEvent = Activity(
                    symbol: "play.rectangle",
                    title: player.title,
                    detail: player.name,
                    section: .now,
                    track: TrackIdentity(player)
                )
                window.setContentSize(edge.rect(.card(trackEvent)).size)
                hub.surface.transition(.card(trackEvent))
                try capture("track.png")
            }

            let inlineHUD = LevelHUD(.volume, 0.65).activity
            defaults.set(HUDStyle.inline.rawValue, forKey: "hud.style")
            hub.surface.screenInset = edge.inset
            window.setContentSize(edge.rect(.card(inlineHUD), hudStyle: .inline).size)
            hub.surface.transition(.card(inlineHUD))
            try capture("hud-inline.png")

            let pillHUD = LevelHUD(.brightness, 0.42).activity
            defaults.set(HUDStyle.pill.rawValue, forKey: "hud.style")
            hub.surface.screenInset = 0
            window.setContentSize(edge.rect(.card(pillHUD), hudStyle: .pill).size)
            hub.surface.transition(.card(pillHUD))
            try capture("hud-pill.png")

            let bottomBarHUD = LevelHUD(.volume, 0.72).activity
            defaults.set(HUDStyle.bottomBar.rawValue, forKey: "hud.style")
            hub.surface.screenInset = edge.inset
            window.setContentSize(edge.rect(.card(bottomBarHUD), hudStyle: .bottomBar).size)
            hub.surface.transition(.card(bottomBarHUD))
            try capture("hud-bottombar.png")

            defaults.set(HUDStyle.inline.rawValue, forKey: "hud.style")
            hub.surface.screenInset = edge.inset
            hub.dashboard.calendarMode = .month
            window.setContentSize(edge.rect(.hub, hubSize: hub.dashboard.contentSize(for: .now)).size)
            hub.surface.open(.now)
            try capture("hub-month.png")

            hub.dashboard.calendarMode = .week
            defaults.set(Skin.glass.rawValue, forKey: "style.hub")
            window.setContentSize(edge.rect(.hub, hubSize: hub.dashboard.contentSize(for: .now)).size)
            hub.surface.open(.now)
            try capture("theme-glass.png")

            defaults.set(Skin.light.rawValue, forKey: "style.hub")
            window.setContentSize(edge.rect(.hub, hubSize: hub.dashboard.contentSize(for: .now)).size)
            hub.surface.open(.now)
            try capture("theme-light.png")

            let settings = NSHostingView(
                rootView: HUDSettings(expanded: true)
                    .padding(20)
                    .frame(width: 680)
                    .background(.black)
                    .foregroundStyle(.white)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.mint)
                    .environment(\.colorScheme, .dark)
                    .environment(hub)
            )
            window.contentView = settings
            window.setContentSize(settings.fittingSize)
            RunLoop.current.run(until: Date().addingTimeInterval(0.45))
            settings.layoutSubtreeIfNeeded()
            guard let rep = settings.bitmapImageRepForCachingDisplay(in: settings.bounds) else { exit(1) }
            settings.cacheDisplay(in: settings.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: container.appending(path: "hud-settings.png"))

            func captureView<V: View>(_ root: V, size: NSSize, name: String) throws {
                let host = NSHostingView(
                    rootView: root
                        .environment(\.colorScheme, .dark)
                        .environment(hub)
                )
                window.contentView = host
                window.setContentSize(size)
                RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: container.appending(path: name))
            }

            let sampleEvent = AgendaEvent(
                id: "sample-meeting",
                title: "Дизайн-ревью Notch",
                start: Date().addingTimeInterval(272),
                end: Date().addingTimeInterval(2072),
                isAllDay: false,
                location: nil,
                notes: nil,
                calendarTitle: "Работа",
                color: nil,
                url: nil,
                meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")
            )
            let sampleCountdown = ActiveMeetingCountdown(event: sampleEvent, leadSeconds: 300, remaining: 272)
            let countdownShape = NotchShape(topCornerRadius: NotchShape.closedEarFillet, bottomCornerRadius: 14)
            try captureView(
                MeetingCountdownNotch(countdown: sampleCountdown, skin: .obsidian, gap: edge.cameraWidth)
                    .frame(height: edge.inset)
                    .padding(.horizontal, NotchShape.closedEarFillet)
                    .background(Color.black, in: countdownShape)
                    .clipShape(countdownShape),
                size: edge.rect(.idle, shoulder: MeetingCountdownNotch.shoulder).size,
                name: "countdown.png"
            )

            defaults.set(Skin.obsidian.rawValue, forKey: "style.hub")
            for (tab, filename) in [
                (SettingsTab.general, "settings-window.png"),
                (SettingsTab.appearance, "settings-appearance.png"),
                (SettingsTab.notifications, "settings-notifications.png")
            ] {
                let nav = SettingsNavigationState()
                nav.selectedTab = tab
                try captureView(
                    SettingsWindowView(navigation: nav)
                        .frame(width: 780, height: 560),
                    size: NSSize(width: 780, height: 560),
                    name: filename
                )
            }
        } catch { print(error); exit(1) }
    }
}
