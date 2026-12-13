import Foundation
import AppKit

enum NativeMedia {
    static func read(_ count: Int) -> Data? {
        var bytes = Data()
        while bytes.count < count {
            guard let chunk = try? FileHandle.standardInput.read(upToCount: count - bytes.count), !chunk.isEmpty else { return nil }
            bytes.append(chunk)
        }
        return bytes
    }

    static func serve() {
        while let header = read(4) {
            let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard length > 0, length <= 65536, let bytes = read(length) else { return }
            let reply = (try? MediaWire.exchange(bytes, folder: MediaWire.folder)) ?? Data("{}".utf8)
            var size = UInt32(reply.count)
            FileHandle.standardOutput.write(Data(bytes: &size, count: 4) + reply)
        }
    }
}

@MainActor final class MediaBridge {
    let store: ExternalPlayerStore
    private var task: Task<Void, Never>?
    private var routes: [String: URL] = [:]
    var feedback: Feedback = { _,_,_ in }
    init(store: ExternalPlayerStore) { self.store = store }

    func restart() {
        stop()
        guard UserDefaults.standard.bool(forKey: "externalMedia") else { return }
        do {
            try FileManager.default.createDirectory(at: MediaWire.folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            feedback("exclamationmark.triangle", "Медиаплееры недоступны", error.localizedDescription)
            return
        }
        connect(folders: [MediaWire.folder, MediaWire.safariFolder].compactMap { $0 })
    }

    func connect(folders: [URL]) {
        task?.cancel()
        store.send = { [weak self] id, command in self?.send(id, command) }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let records = await Task.detached(priority: .utility) { Self.scan(folders) }.value
                guard !Task.isCancelled else { return }
                self?.update(records)
                try? await Task.sleep(for: .seconds(records.isEmpty ? 2 : 0.8))
            }
        }
    }

    func stop() {
        task?.cancel()
        routes = [:]
        store.players = []
    }

    private nonisolated static func scan(_ folders: [URL]) -> [(MediaWire, URL, Date)] {
        var records: [(MediaWire, URL, Date)] = []
        for folder in folders {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])) ?? []
            for file in files.prefix(256) {
                guard let uuid = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      ["action", "json"].contains(file.pathExtension),
                      let attrs = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                      attrs.isRegularFile == true, let changed = attrs.contentModificationDate else { continue }
                if Date().timeIntervalSince(changed) > 8 { try? FileManager.default.removeItem(at: file); continue }
                guard file.pathExtension == "json", (attrs.fileSize ?? Int.max) < 65536,
                      let bytes = try? Data(contentsOf: file),
                      let state = try? JSONDecoder().decode(MediaWire.self, from: bytes),
                      state.valid, UUID(uuidString: state.id) == uuid else { continue }
                records.append((state, folder, changed))
            }
        }
        return records
    }

    private func update(_ records: [(MediaWire, URL, Date)]) {
        let old = store.players
        routes = [:]
        var players: [ExternalPlayer] = []
        for (info, folder, date) in records where routes[info.id] == nil {
            routes[info.id] = folder
            let previous = old.first { $0.id == info.id }
            let changed = previous?.title != info.title || previous?.isPlaying != info.isPlaying
            if info.isPlaying && changed { feedback("play.rectangle", info.title, info.source) }
            players.append(ExternalPlayer(id: info.id, source: info.source, title: info.title, artist: info.artist,
                isPlaying: info.isPlaying, position: info.position, duration: info.duration,
                updated: changed ? date : previous?.updated ?? date))
        }
        let sorted = players.sorted { $0.updated > $1.updated }
        if sorted != old { store.players = sorted }
    }

    private func send(_ id: String, _ command: PlaybackCommand) {
        guard let folder = routes[id] else { return }
        var message: [String: Any] = ["expires": Date().timeIntervalSince1970 + 4]
        switch command {
        case .play: message["type"] = "play"
        case .pause: message["type"] = "pause"
        case .previous: message["type"] = "previous"
        case .next: message["type"] = "next"
        case .seek(let seconds): message["type"] = "seek"; message["seconds"] = seconds
        case .open:
            if store.players.first(where: { $0.id == id })?.source == "IINA" {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/IINA.app"))
                return
            }
            message["type"] = "open"
        }
        do {
            let raw = try JSONSerialization.data(withJSONObject: message)
            try raw.write(to: folder.appending(path: id + ".action"), options: .atomic)
        } catch { feedback("exclamationmark.triangle", "Команда не отправлена", error.localizedDescription) }
    }
}
