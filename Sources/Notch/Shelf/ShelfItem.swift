import Foundation

/// The kind of object kept on the shelf.
enum ShelfKind: String, Codable, Sendable, CaseIterable {
    case file
    case folder
    case image
    case link
    case text

    var symbol: String {
        switch self {
        case .file: "doc"
        case .folder: "folder"
        case .image: "photo"
        case .link: "link"
        case .text: "text.alignleft"
        }
    }

    var title: String {
        switch self {
        case .file: "Файл"
        case .folder: "Папка"
        case .image: "Изображение"
        case .link: "Ссылка"
        case .text: "Текст"
        }
    }

    /// Materialized payloads live in the managed cache; the user original is never owned.
    var isMaterialized: Bool {
        switch self {
        case .image, .link, .text: true
        case .file, .folder: false
        }
    }
}

/// One object on the shelf.
///
/// For files and folders `url` points at the user original and `isManagedCache` is false.
/// For images, links and text `url` points at the materialized copy inside the managed
/// cache directory and `isManagedCache` is true.
struct ShelfItem: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var title: String
    var url: URL
    var kind: ShelfKind
    var isManagedCache: Bool
    var isPinned: Bool
    var added: Date
    /// Original URL string for links, trimmed text for plain text.
    var reference: String?
    var bookmark: Data?

    init(
        id: UUID = UUID(),
        title: String,
        url: URL,
        kind: ShelfKind,
        isManagedCache: Bool,
        isPinned: Bool = false,
        added: Date = Date(),
        reference: String? = nil,
        bookmark: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.kind = kind
        self.isManagedCache = isManagedCache
        self.isPinned = isPinned
        self.added = added
        self.reference = reference
        self.bookmark = bookmark
    }

    /// False when the backing file disappeared (a pinned original may be moved by the user).
    var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    var subtitle: String {
        kind.title
    }
}
