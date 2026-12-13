import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Payload extracted from an `NSItemProvider` before hopping back to the main actor.
private enum ShelfPayload: Sendable {
    case file(URL)
    case image(Data, ext: String)
    case link(URL)
    case text(String)
    case unsupported
}

private struct ShelfPlan {
    let provider: NSItemProvider
    let kind: ShelfKind
}

private struct ShelfBatch {
    let total: Int
    var received: Int
    var results: [Int: ShelfPayload]
}

/// Shelf state: drag in, pinning, selection and native macOS actions.
///
/// Owned by `Hub`. All filesystem changes are restricted to the managed cache directory;
/// user originals are only read.
@MainActor @Observable final class ShelfModel {
    enum SelectionMode: Sendable {
        case replace
        case toggle
        case extend
    }

    var feedback: Feedback = { _, _, _ in }

    private(set) var items: [ShelfItem] = []
    private(set) var selectedIDs: Set<UUID> = []
    private(set) var anchorID: UUID?

    @ObservationIgnored private let rootURL: URL
    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let pinFileURL: URL
    @ObservationIgnored private let previewer = ShelfQuickLook()
    @ObservationIgnored private var sharingPicker: NSSharingServicePicker?
    @ObservationIgnored private var batches: [UUID: ShelfBatch] = [:]
    @ObservationIgnored private var isStarted = false

    /// True while dropped payloads are still being read from their providers.
    var isIngesting: Bool { !batches.isEmpty }

    var selectedItems: [ShelfItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var hasPinnedSelection: Bool {
        selectedItems.contains { $0.isPinned }
    }

    /// `nil` keeps the real Application Support location; tests inject a disposable directory.
    init(storageDirectory: URL? = nil) {
        let base = storageDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appending(path: "Notch/Shelf", directoryHint: .isDirectory)
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appending(path: "Library/Application Support/Notch/Shelf", directoryHint: .isDirectory)
        rootURL = base.standardizedFileURL
        cacheURL = rootURL.appending(path: "Cache", directoryHint: .isDirectory)
        pinFileURL = rootURL.appending(path: "pinned.json")
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        ensureDirectories()
        restorePinned()
    }

    func stop() {
        previewer.dismiss()
        sharingPicker = nil
        guard isStarted else { return }
        isStarted = false
        persistPinned()
        pruneUnpinned()
    }

    // MARK: - Drag in

    /// Reads `NSItemProvider`s dropped on the window or on the shelf view.
    /// Returns `true` synchronously when at least one provider is supported.
    @discardableResult
    func accept(_ providers: [NSItemProvider]) -> Bool {
        let plans = providers.compactMap(plan(for:))
        guard !plans.isEmpty else {
            if !providers.isEmpty {
                feedback("exclamationmark.triangle", "Формат не поддерживается", "Файлы, папки, изображения, ссылки или текст")
            }
            return false
        }
        ensureDirectories()
        let token = UUID()
        batches[token] = ShelfBatch(total: plans.count, received: 0, results: [:])
        for (index, plan) in plans.enumerated() {
            load(plan, token: token, index: index)
        }
        return true
    }

    private func plan(for provider: NSItemProvider) -> ShelfPlan? {
        let identifiers = provider.registeredTypeIdentifiers
        if identifiers.contains(where: { UTType($0)?.conforms(to: .fileURL) == true }) {
            return ShelfPlan(provider: provider, kind: .file)
        }
        if identifiers.contains(where: { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .image) && !type.conforms(to: .fileURL)
        }) {
            return ShelfPlan(provider: provider, kind: .image)
        }
        if identifiers.contains(where: { UTType($0)?.conforms(to: .url) == true }) {
            return ShelfPlan(provider: provider, kind: .link)
        }
        if identifiers.contains(where: { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .plainText) || type.conforms(to: .utf8PlainText)
        }) {
            return ShelfPlan(provider: provider, kind: .text)
        }
        return nil
    }

    /// Uses only non-deprecated `NSItemProvider` APIs: macOS 27 deprecates
    /// `loadItem(forTypeIdentifier:options:completionHandler:)` in favour of
    /// `loadObject(ofClass:completionHandler:)`.
    private func load(_ plan: ShelfPlan, token: UUID, index: Int) {
        switch plan.kind {
        case .file:
            plan.provider.loadObject(ofClass: NSURL.self) { [weak self] object, _ in
                let payload = ShelfPayloadReader.file(object)
                Task { @MainActor in
                    self?.deliver(payload, token: token, index: index)
                }
            }
        case .image:
            plan.provider.loadObject(ofClass: NSImage.self) { [weak self] object, _ in
                let payload = ShelfPayloadReader.image(object)
                Task { @MainActor in
                    self?.deliver(payload, token: token, index: index)
                }
            }
        case .link:
            plan.provider.loadObject(ofClass: NSURL.self) { [weak self] object, _ in
                let payload = ShelfPayloadReader.link(object)
                Task { @MainActor in
                    self?.deliver(payload, token: token, index: index)
                }
            }
        case .text:
            plan.provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                let payload = ShelfPayloadReader.text(object)
                Task { @MainActor in
                    self?.deliver(payload, token: token, index: index)
                }
            }
        case .folder:
            deliver(.unsupported, token: token, index: index)
        }
    }

    private func deliver(_ payload: ShelfPayload, token: UUID, index: Int) {
        guard var batch = batches[token] else { return }
        batch.received += 1
        batch.results[index] = payload
        batches[token] = batch
        guard batch.received >= batch.total else { return }
        batches.removeValue(forKey: token)
        finish(batch)
    }

    private func finish(_ batch: ShelfBatch) {
        let payloads = batch.results.sorted { $0.key < $1.key }.map(\.value)
        var added: [ShelfItem] = []
        for payload in payloads {
            guard let item = makeItem(from: payload) else { continue }
            items.append(item)
            added.append(item)
        }
        guard !added.isEmpty else {
            feedback("exclamationmark.triangle", "Не удалось добавить", "Перетаскиваемые данные не прочитаны")
            return
        }
        if added.count == 1 {
            feedback("tray.and.arrow.down.fill", "Добавлено на полку", added[0].title)
        } else {
            feedback("tray.and.arrow.down.fill", "Добавлено на полку", "Объектов: \(added.count)")
        }
    }

    private func makeItem(from payload: ShelfPayload) -> ShelfItem? {
        switch payload {
        case .file(let source):
            let url = source.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
            let kind: ShelfKind
            if isDirectory.boolValue {
                kind = .folder
            } else if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                kind = .image
            } else {
                kind = .file
            }
            let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            return ShelfItem(
                title: url.lastPathComponent,
                url: url,
                kind: kind,
                isManagedCache: false,
                bookmark: bookmark
            )

        case .image(let data, let ext):
            guard !data.isEmpty, let url = writeCacheFile(data: data, extension: ext, prefix: "Image") else { return nil }
            return ShelfItem(
                title: "Изображение",
                url: url,
                kind: .image,
                isManagedCache: true
            )

        case .link(let link):
            let text = link.absoluteString
            guard let plist = try? PropertyListSerialization.data(
                fromPropertyList: ["URL": text],
                format: .xml,
                options: 0
            ), let url = writeCacheFile(data: plist, extension: "webloc", prefix: "Link") else { return nil }
            return ShelfItem(
                title: link.host ?? text,
                url: url,
                kind: .link,
                isManagedCache: true,
                reference: text
            )

        case .text(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let data = text.data(using: .utf8),
                  let url = writeCacheFile(data: data, extension: "txt", prefix: "Text") else { return nil }
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            return ShelfItem(
                title: String(firstLine.prefix(60)),
                url: url,
                kind: .text,
                isManagedCache: true,
                reference: text
            )

        case .unsupported:
            return nil
        }
    }

    // MARK: - Selection

    func select(_ id: UUID, mode: SelectionMode) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch mode {
        case .replace:
            selectedIDs = [id]
            anchorID = id
        case .toggle:
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
                if anchorID == id { anchorID = items.first(where: { selectedIDs.contains($0.id) })?.id }
            } else {
                selectedIDs.insert(id)
                anchorID = id
            }
        case .extend:
            guard let anchor = anchorID ?? items.first?.id,
                  let from = items.firstIndex(where: { $0.id == anchor }) else {
                selectedIDs = [id]
                anchorID = id
                return
            }
            let bounds = from <= index ? from...index : index...from
            selectedIDs = Set(items[bounds].map(\.id))
        }
    }

    func selectOnly(_ id: UUID) { select(id, mode: .replace) }
    func toggleSelection(_ id: UUID) { select(id, mode: .toggle) }
    func extendSelection(to id: UUID) { select(id, mode: .extend) }

    func selectAll() {
        selectedIDs = Set(items.map(\.id))
        anchorID = items.last?.id
    }

    func clearSelection() {
        selectedIDs.removeAll()
        anchorID = nil
    }

    func isSelected(_ id: UUID) -> Bool {
        selectedIDs.contains(id)
    }

    // MARK: - Pinning

    /// Pins all targets when at least one is unpinned, otherwise unpins them.
    func togglePin(_ ids: Set<UUID>? = nil) {
        let targets = ids ?? selectedIDs
        guard !targets.isEmpty else {
            feedback("pin", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        let affected = items.filter { targets.contains($0.id) }
        guard !affected.isEmpty else { return }
        let shouldPin = affected.contains { !$0.isPinned }
        for index in items.indices where targets.contains(items[index].id) {
            items[index].isPinned = shouldPin
        }
        persistPinned()
        if affected.count == 1 {
            feedback("pin.fill", shouldPin ? "Закреплено" : "Откреплено", affected[0].title)
        } else {
            feedback("pin.fill", shouldPin ? "Закреплено" : "Откреплено", "Объектов: \(affected.count)")
        }
    }

    // MARK: - Removal

    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let removed = items.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        for item in removed {
            discardManagedFile(for: item)
        }
        selectedIDs.subtract(ids)
        if let anchor = anchorID, ids.contains(anchor) {
            anchorID = items.first(where: { selectedIDs.contains($0.id) })?.id
        }
        persistPinned()
        if removed.count == 1 {
            feedback("trash", "Удалено с полки", removed[0].title)
        } else {
            feedback("trash", "Удалено с полки", "Объектов: \(removed.count)")
        }
    }

    func removeSelection() {
        guard !selectedIDs.isEmpty else {
            feedback("trash", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        remove(selectedIDs)
    }

    /// Removes every unpinned item; pinned items always stay.
    func clear() {
        let unpinned = items.filter { !$0.isPinned }
        guard !unpinned.isEmpty else {
            feedback(
                "checkmark.circle",
                "Нечего очищать",
                items.isEmpty ? "На полке нет объектов" : "На полке только закреплённые объекты"
            )
            return
        }
        items.removeAll { !$0.isPinned }
        for item in unpinned {
            discardManagedFile(for: item)
        }
        selectedIDs.formIntersection(Set(items.map(\.id)))
        feedback(
            "trash.slash",
            "Полка очищена",
            items.isEmpty ? "Все объекты удалены" : "Закреплённые объекты сохранены"
        )
    }

    // MARK: - Native actions

    func open(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard item.existsOnDisk else {
            feedback("exclamationmark.triangle", "Объект недоступен", item.title)
            return
        }
        NSWorkspace.shared.open(item.url)
    }

    func quickLook() {
        let targets = selectedItems
        guard !targets.isEmpty else {
            feedback("eye", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        let urls = targets.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else {
            feedback("exclamationmark.triangle", "Объекты недоступны", "Файлы не найдены на диске")
            return
        }
        previewer.present(urls)
    }

    func share(from view: NSView?) {
        let targets = selectedItems
        guard !targets.isEmpty else {
            feedback("square.and.arrow.up", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        let available = targets.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !available.isEmpty else {
            feedback("square.and.arrow.up", "Поделиться недоступно", "Файлы не найдены на диске")
            return
        }
        let objects = available.map { $0 as NSURL }
        guard let anchor = view ?? NSApp.keyWindow?.contentView else {
            feedback("square.and.arrow.up", "Поделиться недоступно", "Нет окна для показа меню")
            return
        }
        let picker = NSSharingServicePicker(items: objects)
        sharingPicker = picker
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        feedback(
            "square.and.arrow.up",
            "Поделиться",
            available.count == 1 ? available[0].lastPathComponent : "Объектов: \(available.count)"
        )
    }

    func airDrop() {
        let targets = selectedItems
        guard !targets.isEmpty else {
            feedback("antenna.radiowaves.left.and.right", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        guard targets.allSatisfy(\.existsOnDisk) else {
            feedback("exclamationmark.triangle", "Файл не найден", "Проверьте выбранные объекты")
            return
        }
        let objects = targets.map { $0.url as NSURL }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: objects) else {
            feedback("antenna.radiowaves.left.and.right", "AirDrop недоступен", "Не удалось отправить выбранные объекты")
            return
        }
        service.perform(withItems: objects)
        feedback(
            "antenna.radiowaves.left.and.right",
            "AirDrop",
            targets.count == 1 ? targets[0].title : "Объектов: \(targets.count)"
        )
    }

    /// POSIX path for files and folders, original URL for links, text for text items.
    func copyText(for item: ShelfItem) -> String {
        switch item.kind {
        case .link:
            return item.reference ?? item.url.absoluteString
        case .text:
            return item.reference ?? (try? String(contentsOf: item.url, encoding: .utf8)) ?? item.url.path
        case .file, .folder, .image:
            return item.url.path
        }
    }

    func copyPaths() {
        let targets = selectedItems
        guard !targets.isEmpty else {
            feedback("doc.on.doc", "Ничего не выбрано", "Выберите объекты на полке")
            return
        }
        let text = targets.map(copyText(for:)).joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if targets.count == 1 {
            feedback("doc.on.doc", "Путь скопирован", targets[0].title)
        } else {
            feedback("doc.on.doc", "Пути скопированы", "Объектов: \(targets.count)")
        }
    }

    // MARK: - Drag out

    func dragProvider(for id: UUID) -> NSItemProvider? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        return dragProvider(for: item)
    }

    func dragProvider(for item: ShelfItem) -> NSItemProvider? {
        guard item.existsOnDisk else { return nil }
        let provider: NSItemProvider
        if let created = NSItemProvider(contentsOf: item.url) {
            provider = created
        } else {
            provider = NSItemProvider()
            provider.registerObject(item.url as NSURL, visibility: .all)
        }
        switch item.kind {
        case .link:
            if let reference = item.reference, let url = URL(string: reference) {
                provider.registerObject(url as NSURL, visibility: .all)
            }
        case .text:
            if let text = item.reference {
                provider.registerObject(text as NSString, visibility: .all)
            }
        case .file, .folder, .image:
            break
        }
        return provider
    }

    /// Providers for a whole selection; SwiftUI `.onDrag` uses one at a time,
    /// this is the multi-item surface for a native dragging session.
    func dragProviders(for ids: [UUID]) -> [NSItemProvider] {
        ids.compactMap { dragProvider(for: $0) }
    }

    // MARK: - Storage

    private func ensureDirectories() {
        let manager = FileManager.default
        try? manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? manager.createDirectory(at: cacheURL, withIntermediateDirectories: true)
    }

    private func writeCacheFile(data: Data, extension ext: String, prefix: String) -> URL? {
        ensureDirectories()
        let name = "\(prefix)-\(UUID().uuidString).\(ext.isEmpty ? "dat" : ext)"
        let url = cacheURL.appending(path: name)
        do {
            try data.write(to: url, options: .atomic)
            return url.standardizedFileURL
        } catch {
            return nil
        }
    }

    /// True only for materialized artifacts that resolve inside the managed cache directory.
    func ownsOnDisk(_ item: ShelfItem) -> Bool {
        guard item.isManagedCache else { return false }
        let root = cacheURL.resolvingSymlinksInPath().standardizedFileURL.path
        let path = item.url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path != root else { return false }
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// Deletes a managed cache artifact; never touches a user original.
    private func discardManagedFile(for item: ShelfItem) {
        guard ownsOnDisk(item) else { return }
        try? FileManager.default.removeItem(at: item.url)
    }

    private func persistPinned() {
        ensureDirectories()
        let pinned = items.filter(\.isPinned)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(pinned) else { return }
        try? data.write(to: pinFileURL, options: .atomic)
    }

    private func restorePinned() {
        guard let data = try? Data(contentsOf: pinFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let stored = try? decoder.decode([ShelfItem].self, from: data) else { return }
        let known = Set(items.map(\.id))
        let restored = stored
            .filter { !known.contains($0.id) }
            .map { storedItem in
                var item = storedItem
                item.isPinned = true
                return item
            }
        items.append(contentsOf: restored)
        selectedIDs.formIntersection(Set(items.map(\.id)))
    }

    /// Drop unpinned memory state and its owned cache artifacts on stop.
    private func pruneUnpinned() {
        let unpinned = items.filter { !$0.isPinned }
        guard !unpinned.isEmpty else { return }
        items.removeAll { !$0.isPinned }
        for item in unpinned {
            discardManagedFile(for: item)
        }
        selectedIDs.formIntersection(Set(items.map(\.id)))
        anchorID = items.first.map(\.id)
    }
}

// MARK: - Provider payload extraction

/// Converts a loaded `NSItemProvider` object into a `Sendable` payload inside the
/// provider's completion handler, so no AppKit/Foundation object crosses a task boundary.
private enum ShelfPayloadReader {
    /// File and folder drops keep the original URL reference; nothing is copied.
    static func file(_ object: (any NSItemProviderReading)?) -> ShelfPayload {
        guard let url = object as? NSURL, url.isFileURL else { return .unsupported }
        return .file(url as URL)
    }

    static func link(_ object: (any NSItemProviderReading)?) -> ShelfPayload {
        guard let object = object as? NSURL else { return .unsupported }
        let url = object as URL
        return url.isFileURL ? .file(url) : .link(url)
    }

    static func text(_ object: (any NSItemProviderReading)?) -> ShelfPayload {
        guard let string = object as? NSString else { return .unsupported }
        return .text(string as String)
    }

    /// Images are re-encoded as PNG so the cache extension always matches the bytes:
    /// `loadDataRepresentation` may return TIFF even for a JPEG type identifier.
    static func image(_ object: (any NSItemProviderReading)?) -> ShelfPayload {
        guard let image = object as? NSImage, let data = png(from: image) else { return .unsupported }
        return .image(data, ext: "png")
    }

    private static func png(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              !png.isEmpty else { return nil }
        return png
    }
}
