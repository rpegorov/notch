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
            InteractionCheck(hub: Hub(defaults: defaults), defaults: defaults).run()
            return
        }
        let delegate = NotchDelegate()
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
    let hub = Hub()
    var controller: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = PanelController(hub: hub)
        controller = panel
        hub.surface.hideSecondary = { NSApp.currentSystemPresentationOptions.contains(.fullScreen) }
        panel.install()
        hub.start(manageHUD: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hide),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hide),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumeChanged(_:)), name: name, object: nil)
        }
    }

    @objc func volumeChanged(_ note: Notification) {
        guard UserDefaults.standard.bool(forKey: "showVolumes"),
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
              url.path.hasPrefix("/Volumes/") else { return }
        let mounted = note.name == NSWorkspace.didMountNotification
        hub.surface.receive(.init(symbol: "externaldrive", title: url.lastPathComponent,
                                  detail: mounted ? "Диск подключён" : "Диск извлечён", section: .files, priority: 4))
    }

    @objc func resume() { hub.surface.suspended = false }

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
        if example {
            hub.external.players = [.init(id: "sample", source: "IINA", title: "Night Train",
                                          artist: "Live Session", isPlaying: true, position: 97,
                                          duration: 249, updated: Date())]
        } else { hub.controls.start() }
        defer { hub.controls.stop() }
        RunLoop.current.run(until: Date().addingTimeInterval(1.6))
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 496, height: 494),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: NotchRoot().environment(hub))
        window.contentView = view
        hub.surface.screenInset = 32
        hub.surface.cameraWidth = 184
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            func capture(_ name: String) throws {
                if example { RunLoop.current.run(until: Date().addingTimeInterval(0.35)) }
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
                try png.write(to: container.appending(path: name))
            }
            for (i, section) in SectionID.allCases.enumerated() {
                hub.surface.open(section)
                try capture("screen-\(i).png")
            }
            if example, let player = hub.media.resolveActive(externalPlayers: hub.external.players) {
                let width = hub.surface.cameraWidth + hub.surface.musicShoulder * 2
                window.setContentSize(NSSize(width: width, height: 36))
                hub.surface.transition(.idle)
                try capture("compact.png")
                window.setContentSize(NSSize(width: 380, height: 186))
                hub.surface.transition(.mini)
                try capture("mini.png")
                hub.surface.screenInset = 0
                window.setContentSize(NSSize(width: 336, height: 262))
                hub.surface.transition(.quick)
                try capture("menu.png")
                hub.surface.screenInset = 32
                window.setContentSize(NSSize(width: 348, height: 96))
                hub.surface.transition(.card(.init(symbol: "play.rectangle", title: player.title,
                                                    detail: player.name, section: .now, track: TrackIdentity(player))))
                try capture("track.png")
                let size = HUDStyle.current.size
                hub.surface.screenInset = HUDPosition.current == .notch ? 32 : 0
                window.setContentSize(NSSize(width: size.width, height: size.height + hub.surface.screenInset))
                hub.surface.transition(.card(LevelHUD(.volume, 0.65).activity))
                try capture("volume.png")
                hub.surface.transition(.card(LevelHUD(.brightness, 0.42).activity))
                try capture("brightness.png")
                let settings = NSHostingView(rootView: HUDSettings(expanded: true)
                    .padding(20).frame(width: 496).background(.black).foregroundStyle(.white)
                    .toggleStyle(.switch).controlSize(.small).tint(.mint)
                    .environment(\.colorScheme, .dark).environment(hub))
                window.contentView = settings
                window.setContentSize(settings.fittingSize)
                settings.layoutSubtreeIfNeeded()
                guard let rep = settings.bitmapImageRepForCachingDisplay(in: settings.bounds) else { exit(1) }
                settings.cacheDisplay(in: settings.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: container.appending(path: "hud-settings.png"))
            }
        } catch { print(error); exit(1) }
    }
}
