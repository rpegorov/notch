import AppKit

extension NotchDelegate {
    /// Run the real controller, store and shelf with no window ordering and a disposable home.
    func smoke() {
        let root = FileManager.default.homeDirectoryForCurrentUser
        guard root.lastPathComponent.hasPrefix("notch-smoke-"),
              root.path == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else {
            print("Use Scripts/check-app with a disposable home.")
            exit(2)
        }
        let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let panel = PanelController(hub: hub, offscreen: true)
        hub.start()
        hub.surface.transition(.idle)
        let clock = ContinuousClock()
        let start = clock.now
        hub.surface.open(.files)
        panel.panel.contentView?.layoutSubtreeIfNeeded()
        print("Offscreen first layout:", start.duration(to: clock.now))
        guard !panel.panel.isVisible, hub.isOpen else { exit(3) }
        let original = root.appending(path: "sample.txt")
        do { try Data("sample".utf8).write(to: original) }
        catch { print(error); exit(4) }
        let drop = NSItemProvider(object: original as NSURL)
        guard hub.shelf.accept([drop]) else { exit(5) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        guard let item = hub.shelf.items.first, item.url == original else { print("Drop not delivered"); exit(6) }
        hub.shelf.selectOnly(item.id)
        hub.shelf.togglePin()
        hub.shelf.stop()
        hub.shelf.start()
        guard hub.shelf.items.first?.isPinned == true else { exit(7) }
        hub.shelf.remove([item.id])
        guard FileManager.default.fileExists(atPath: original.path) else { exit(8) }
        panel.close()
        hub.surface.receive(.init(symbol: "music.note", title: "Fixture", detail: "", section: .now))
        guard case .card = hub.surface.mode, !panel.panel.isVisible else { exit(9) }
        hub.surface.advance()
        guard hub.surface.mode == .idle else { exit(10) }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let baseline = clock.now
        let cpu = systemClock()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let usage = 100.0 * (systemClock() - cpu) / 5
        let after = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("Offscreen idle sample:", baseline.duration(to: clock.now), "CPU %", usage)
        print("Shelf original intact, pin restored, panel hidden, foreground unchanged:", before == after)
        panel.stop()
        hub.stop()
    }

    private func systemClock() -> Double { Double(Darwin.clock()) / Double(CLOCKS_PER_SEC) }
}
