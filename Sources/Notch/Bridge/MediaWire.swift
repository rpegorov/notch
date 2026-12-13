import Foundation

struct MediaWire: Codable {
    let id: String
    let source, title, artist: String
    let isPlaying: Bool
    let position, duration: Double

    var valid: Bool {
        UUID(uuidString: id) != nil && title.count <= 1024 && artist.count <= 1024 &&
        source.count <= 100 && position.isFinite && duration.isFinite && duration >= 0
    }

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Notch/Media")
    }

    static var safariFolder: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "NotchMediaGroup") as? String,
              !group.isEmpty, !group.hasPrefix("."), !group.contains("$(") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "Media")
    }

    static func exchange(_ data: Data, folder: URL) throws -> Data {
        let state = try JSONDecoder().decode(Self.self, from: data)
        guard state.valid else { throw CocoaError(.fileReadCorruptFile) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: folder.appending(path: state.id + ".json"), options: .atomic)
        let file = folder.appending(path: state.id + ".action")
        guard let result = try? Data(contentsOf: file) else { return Data("{}".utf8) }
        try fm.removeItem(at: file)
        return result
    }
}
