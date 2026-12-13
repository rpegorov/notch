import AppKit
import ApplicationServices

/// Observe only the visible banner windows of Notification Center. Never read its database.
@MainActor final class BannerMirror {
    var notify: Feedback = { _,_,_ in }
    private var observer: AXObserver?
    private var activation: NSObjectProtocol?
    private var pid: pid_t?
    private var seen: Set<String> = []
    private let bundle = "com.apple.notificationcenterui"

    func restart() {
        stop()
        guard UserDefaults.standard.bool(forKey: "mirror") else { return }
        guard AXIsProcessTrusted() else {
            notify("lock", "Нет доступа к баннерам", "Разрешите универсальный доступ в настройках macOS")
            return
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.attach() } }
        attach()
    }

    private func attach() {
        guard let id = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == bundle
        })?.processIdentifier, pid != id else { return }
        detach()
        var result: AXObserver?
        let outcome = AXObserverCreate(id, { _, element, _, ptr in
            guard let ptr else { return }
            MainActor.assumeIsolated {
                Unmanaged<BannerMirror>.fromOpaque(ptr).takeUnretainedValue().inspect(element)
            }
        }, &result)
        guard outcome == .success, let result,
              AXObserverAddNotification(result, AXUIElementCreateApplication(id),
                kAXWindowCreatedNotification as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success else {
            notify("bell.slash", "Баннеры недоступны", "Проверьте разрешения macOS")
            return
        }
        observer = result
        pid = id
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
    }

    private func inspect(_ element: AXUIElement) {
        guard AXIsProcessTrusted() else { stop(); return }
        func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, name as CFString, &result) == .success else { return nil }
            return result
        }
        guard let value = attribute(element, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width > 100, size.width < 650,
              size.height > 35, size.height < 320 else { return }
        var lines: [String] = []
        var count = 0
        func visit(_ view: AXUIElement, _ depth: Int) {
            guard depth < 9, count < 48, lines.count < 5 else { return }
            count += 1
            if attribute(view, kAXRoleAttribute) as? String == kAXStaticTextRole,
               let text = attribute(view, kAXValueAttribute) as? String, !text.isEmpty {
                lines.append(String(text.prefix(240)))
            }
            for child in attribute(view, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth + 1) }
        }
        visit(element, 0)
        let key = lines.joined(separator: " ")
        guard let title = lines.first, seen.insert(key).inserted else { return }
        notify("bell", title, lines.dropFirst().joined(separator: " · "))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.seen.remove(key)
        }
    }
    private func detach() {
        if let observer {
            if let pid { AXObserverRemoveNotification(observer, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString) }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = nil
    }
    isolated deinit { stop() }
    func stop() {
        detach()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        seen.removeAll()
    }
}
