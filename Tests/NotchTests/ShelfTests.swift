import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Notch

// MARK: - Fixtures

@MainActor
private func shelfRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "ShelfTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@discardableResult
private func createFile(in root: URL, name: String, contents: String = "shelf fixture") -> URL {
    let url = root.appending(path: name)
    try? Data(contents.utf8).write(to: url)
    return url
}

@discardableResult
private func createFolder(in root: URL, name: String) -> URL {
    let url = root.appending(path: name, directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func cacheDirectory(of root: URL) -> URL {
    root.appending(path: "Cache", directoryHint: .isDirectory)
}

private func fileProvider(_ url: URL) -> NSItemProvider {
    NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
}

@MainActor
private func pngData() -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 2,
        pixelsHigh: 2,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    return rep?.representation(using: .png, properties: [:]) ?? Data([0x89, 0x50, 0x4E, 0x47])
}

@MainActor
private func imageProvider() -> NSItemProvider {
    let data = pngData()
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
        completion(data, nil)
        return nil
    }
    return provider
}

@MainActor
private func waitForLoads(_ shelf: ShelfModel, timeout: TimeInterval = 5) async {
    let deadline = Date().addingTimeInterval(timeout)
    while shelf.isIngesting && Date() < deadline {
        try? await Task.sleep(for: .milliseconds(20))
    }
}

// MARK: - Drag in

@Test @MainActor func shelfAcceptsFilesFoldersImagesLinksAndText() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let originalFile = createFile(in: root, name: "note.txt", contents: "привет с полки")
    let originalFolder = createFolder(in: root, name: "Проект")
    let originalInside = createFile(in: originalFolder, name: "inside.txt")
    let link = URL(string: "https://example.com/path?q=1")!
    let text = "Текст для полки"

    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([
        fileProvider(originalFile),
        fileProvider(originalFolder),
        imageProvider(),
        NSItemProvider(object: link as NSURL),
        NSItemProvider(object: text as NSString)
    ]))
    await waitForLoads(shelf)

    #expect(!shelf.isIngesting)
    #expect(shelf.items.map(\.kind) == [.file, .folder, .image, .link, .text])
    #expect(shelf.items.count == 5)

    let fileItem = shelf.items[0]
    #expect(fileItem.url == originalFile.standardizedFileURL)
    #expect(!fileItem.isManagedCache)

    let folderItem = shelf.items[1]
    #expect(folderItem.kind == .folder)
    #expect(folderItem.url == originalFolder.standardizedFileURL)
    #expect(!folderItem.isManagedCache)

    // Materialized payloads live in the managed cache only.
    let cache = cacheDirectory(of: root).standardizedFileURL
    for index in [2, 3, 4] {
        let item = shelf.items[index]
        #expect(item.isManagedCache)
        #expect(item.url.standardizedFileURL.path.hasPrefix(cache.path + "/"))
        #expect(FileManager.default.fileExists(atPath: item.url.path))
        #expect(shelf.ownsOnDisk(item))
    }
    #expect(shelf.items[2].url.pathExtension == "png")
    #expect(shelf.items[3].url.pathExtension == "webloc")
    #expect(shelf.items[3].reference == link.absoluteString)
    #expect(shelf.items[4].url.pathExtension == "txt")
    #expect(shelf.items[4].reference == text)
    #expect((try? String(contentsOf: shelf.items[4].url, encoding: .utf8)) == text)

    // User originals are untouched.
    #expect(FileManager.default.fileExists(atPath: originalFile.path))
    #expect(FileManager.default.fileExists(atPath: originalInside.path))

    // Unsupported and empty drops are rejected synchronously.
    #expect(!shelf.accept([]))
    let unsupported = NSItemProvider()
    unsupported.registerDataRepresentation(
        forTypeIdentifier: "com.example.notch.unsupported",
        visibility: .all
    ) { completion in
        completion(Data([0x00]), nil)
        return nil
    }
    #expect(!shelf.accept([unsupported]))
}

@Test @MainActor func shelfReportsAcceptedDropThroughFeedback() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    var titles: [String] = []
    let shelf = ShelfModel(storageDirectory: root)
    shelf.feedback = { _, title, _ in titles.append(title) }
    shelf.start()

    let file = createFile(in: root, name: "report.txt")
    #expect(shelf.accept([fileProvider(file)]))
    await waitForLoads(shelf)

    #expect(titles.contains("Добавлено на полку"))
    #expect(shelf.items.count == 1)
}

// MARK: - Managed cache safety

@Test @MainActor func shelfRemovalOnlyDeletesManagedCacheArtifacts() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let originalFile = createFile(in: root, name: "original.txt", contents: "не трогать")
    let originalFolder = createFolder(in: root, name: "Папка")
    let insideFolder = createFile(in: originalFolder, name: "child.txt", contents: "внутри папки")

    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([
        fileProvider(originalFile),
        fileProvider(originalFolder),
        imageProvider(),
        NSItemProvider(object: "text" as NSString)
    ]))
    await waitForLoads(shelf)
    #expect(shelf.items.count == 4)

    let managed = shelf.items.filter(\.isManagedCache).map(\.url)
    #expect(managed.count == 2)

    // A forged "managed" item pointing at a user original must never be owned.
    let forged = ShelfItem(
        title: "forged",
        url: originalFile,
        kind: .file,
        isManagedCache: true
    )
    #expect(!shelf.ownsOnDisk(forged))

    shelf.selectAll()
    shelf.removeSelection()

    #expect(shelf.items.isEmpty)
    #expect(shelf.selectedIDs.isEmpty)
    for url in managed {
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
    #expect(FileManager.default.fileExists(atPath: originalFile.path))
    #expect(FileManager.default.fileExists(atPath: insideFolder.path))
    #expect((try? String(contentsOf: originalFile, encoding: .utf8)) == "не трогать")
}

@Test @MainActor func shelfClearKeepsPinnedItemsAndOriginals() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let pinnedFile = createFile(in: root, name: "pinned.txt")
    let pinnedFolder = createFolder(in: root, name: "PinnedFolder")
    let pinnedInside = createFile(in: pinnedFolder, name: "keep.txt")

    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([
        fileProvider(pinnedFile),
        fileProvider(pinnedFolder),
        imageProvider(),
        NSItemProvider(object: "временный текст" as NSString)
    ]))
    await waitForLoads(shelf)
    #expect(shelf.items.count == 4)

    shelf.togglePin(Set(shelf.items.filter { !$0.isManagedCache }.map(\.id)))
    let managed = shelf.items.filter(\.isManagedCache).map(\.url)
    #expect(managed.count == 2)

    shelf.clear()

    #expect(shelf.items.count == 2)
    #expect(shelf.items.allSatisfy { $0.isPinned })
    #expect(FileManager.default.fileExists(atPath: pinnedFile.path))
    #expect(FileManager.default.fileExists(atPath: pinnedInside.path))
    for url in managed {
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    // Clearing again changes nothing.
    shelf.clear()
    #expect(shelf.items.count == 2)
    #expect(shelf.items.allSatisfy { $0.isPinned })
}

// MARK: - Pin persistence

@Test @MainActor func shelfPinnedItemsSurviveRestart() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let pinned = createFile(in: root, name: "pinned.txt", contents: "хранить")
    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([
        fileProvider(pinned),
        imageProvider(),
        NSItemProvider(object: "временный" as NSString)
    ]))
    await waitForLoads(shelf)
    #expect(shelf.items.count == 3)

    let pinnedID = shelf.items[0].id
    shelf.togglePin([pinnedID])
    #expect(shelf.items[0].isPinned)
    let managed = shelf.items.filter(\.isManagedCache).map(\.url)
    #expect(managed.count == 2)
    #expect(FileManager.default.fileExists(atPath: root.appending(path: "pinned.json").path))

    shelf.stop()
    #expect(shelf.items.count == 1)
    #expect(shelf.items[0].isPinned)
    for url in managed {
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    let restored = ShelfModel(storageDirectory: root)
    restored.start()
    #expect(restored.items.count == 1)
    #expect(restored.items[0].isPinned)
    #expect(restored.items[0].url == pinned.standardizedFileURL)
    #expect(restored.items[0].existsOnDisk)
    #expect(FileManager.default.fileExists(atPath: pinned.path))
}

@Test @MainActor func shelfKeepsPinnedItemWhoseOriginalDisappeared() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let original = createFile(in: root, name: "fragile.txt")
    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([fileProvider(original)]))
    await waitForLoads(shelf)
    shelf.togglePin([shelf.items[0].id])

    shelf.stop()
    try? FileManager.default.removeItem(at: original)

    let restored = ShelfModel(storageDirectory: root)
    restored.start()
    #expect(restored.items.count == 1)
    #expect(restored.items[0].isPinned)
    #expect(!restored.items[0].existsOnDisk)

    restored.clear()
    #expect(restored.items.count == 1)
}

// MARK: - Selection

@Test @MainActor func shelfSelectionSupportsSingleToggleRangeAll() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    let files = ["a.txt", "b.txt", "c.txt"].map { createFile(in: root, name: $0) }
    #expect(shelf.accept(files.map(fileProvider)))
    await waitForLoads(shelf)
    #expect(shelf.items.count == 3)
    let ids = shelf.items.map(\.id)

    shelf.selectOnly(ids[0])
    #expect(shelf.selectedIDs == [ids[0]])

    shelf.toggleSelection(ids[1])
    #expect(shelf.selectedIDs == Set([ids[0], ids[1]]))

    shelf.toggleSelection(ids[0])
    #expect(shelf.selectedIDs == [ids[1]])

    shelf.selectOnly(ids[0])
    shelf.extendSelection(to: ids[2])
    #expect(shelf.selectedIDs == Set(ids))

    shelf.clearSelection()
    #expect(shelf.selectedIDs.isEmpty)

    shelf.selectAll()
    #expect(shelf.selectedIDs == Set(ids))
    #expect(shelf.selectedItems.count == 3)
}

// MARK: - Copy and drag out

@Test @MainActor func shelfCopiesPathsAndBuildsDragProviders() async {
    let root = shelfRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let original = createFile(in: root, name: "drag.txt")
    let link = URL(string: "https://example.com/drag")!
    let text = "перетаскивание"

    let shelf = ShelfModel(storageDirectory: root)
    shelf.start()
    #expect(shelf.accept([
        fileProvider(original),
        NSItemProvider(object: link as NSURL),
        NSItemProvider(object: text as NSString)
    ]))
    await waitForLoads(shelf)
    #expect(shelf.items.count == 3)

    let fileItem = shelf.items[0]
    let linkItem = shelf.items[1]
    let textItem = shelf.items[2]

    #expect(shelf.copyText(for: fileItem) == original.path)
    #expect(shelf.copyText(for: linkItem) == link.absoluteString)
    #expect(shelf.copyText(for: textItem) == text)

    let single = shelf.dragProviders(for: [fileItem.id])
    #expect(single.count == 1)
    #expect(single[0].hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))

    let multi = shelf.dragProviders(for: shelf.items.map(\.id))
    #expect(multi.count == 3)
    #expect(multi[1].hasItemConformingToTypeIdentifier(UTType.url.identifier))
    #expect(multi[2].hasItemConformingToTypeIdentifier(UTType.plainText.identifier))

    shelf.remove([fileItem.id])
    #expect(shelf.dragProvider(for: fileItem.id) == nil)
    #expect(FileManager.default.fileExists(atPath: original.path))
}
