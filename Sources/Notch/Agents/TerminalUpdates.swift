import Foundation
import Darwin

/// Optional local plugin only wakes the CLI reader. A file event can never authorize an action.
@MainActor final class TerminalUpdates {
    private var monitor: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?

    func start(root: URL = URL.applicationSupportDirectory.appending(path: "Notch/Orca"),
               onChange: @escaping @MainActor @Sendable () async -> Void) throws {
        stop()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = open(root.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete], queue: .main)
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pending == nil else { return }
                self.pending = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, let self else { return }
                    self.pending = nil
                    await onChange()
                }
            }
        }
        monitor = source
        source.resume()
    }

    func stop() {
        pending?.cancel()
        pending = nil
        monitor?.cancel()
        monitor = nil
    }

    isolated deinit { stop() }
}
