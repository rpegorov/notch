import AppKit
import QuickLookUI

/// Native Quick Look panel for the selected shelf items.
///
/// `QLPreviewPanel` keeps its data source unowned, so this controller holds the
/// source strongly for as long as the panel is on screen.
@MainActor
final class ShelfQuickLook {
    private var source: ShelfPreviewSource?

    func present(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        let source = ShelfPreviewSource(urls: existing)
        self.source = source
        panel.dataSource = source
        panel.delegate = source
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        defer { source = nil }
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}

private final class ShelfPreviewSource: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let items: [ShelfPreviewItem]

    init(urls: [URL]) {
        items = urls.map { ShelfPreviewItem(url: $0) }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        items.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard items.indices.contains(index) else { return nil }
        return items[index]
    }
}

private final class ShelfPreviewItem: NSObject, QLPreviewItem {
    let url: URL

    init(url: URL) {
        self.url = url
    }

    var previewItemURL: URL? { url }
    var previewItemTitle: String? { url.lastPathComponent }
}
