import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Shelf page: drop zone, compact item list, multi-selection and native actions.
struct ShelfView: View {
    @Environment(Hub.self) private var hub
    @State private var targeted = false
    @State private var shareAnchor = ShelfAnchorStore()

    static let dropTypes: [UTType] = [.fileURL, .image, .url, .plainText]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if hub.shelf.items.isEmpty {
                emptyState
            } else {
                itemList
                actionBar
            }
        }
        .frame(width: 456, alignment: .leading)
        .frame(maxHeight: 390, alignment: .top)
        .onDrop(of: Self.dropTypes, isTargeted: $targeted) { providers in
            hub.shelf.accept(providers)
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "tray.full.fill")
                .foregroundStyle(Color.accentColor)
            Text("Полка").font(.headline)
            if !hub.shelf.items.isEmpty {
                Text("\(hub.shelf.items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if hub.shelf.selectedIDs.count > 1 {
                Label("Перетащить (\(hub.shelf.selectedIDs.count))", systemImage: "hand.draw")
                    .font(.caption).foregroundStyle(Color.accentColor).padding(5)
                    .overlay { SelectionDrag(items: hub.shelf.items.filter { hub.shelf.isSelected($0.id) }) }
            }
            if !hub.shelf.items.isEmpty {
                Button(allSelected ? "Снять выделение" : "Выбрать все") {
                    if allSelected { hub.shelf.clearSelection() } else { hub.shelf.selectAll() }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var allSelected: Bool {
        !hub.shelf.items.isEmpty && hub.shelf.selectedIDs.count == hub.shelf.items.count
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
            Text("Перетащите файлы на полку")
                .font(.callout)
                .fontWeight(.medium)
            Text("Файлы, папки, изображения, ссылки и текст")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .background(
            targeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Полка. Перетащите файлы, папки, изображения, ссылки или текст")
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(hub.shelf.items) { item in
                    row(item)
                }
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.never)
        .frame(maxHeight: 268)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func row(_ item: ShelfItem) -> some View {
        ShelfRowView(item: item, selected: hub.shelf.isSelected(item.id))
            .gesture(
                ExclusiveGesture(TapGesture(count: 2), TapGesture())
                    .onEnded { value in
                        if case .first = value {
                            hub.shelf.open(item.id)
                        } else {
                            select(item)
                        }
                    }
            )
            .onDrag { hub.shelf.dragProvider(for: item.id) ?? NSItemProvider() }
            .contextMenu { menu(item) }
    }

    private func select(_ item: ShelfItem) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) {
            hub.shelf.extendSelection(to: item.id)
        } else if flags.contains(.command) {
            hub.shelf.toggleSelection(item.id)
        } else {
            hub.shelf.selectOnly(item.id)
        }
    }

    @ViewBuilder
    private func menu(_ item: ShelfItem) -> some View {
        Button("Открыть") { hub.shelf.open(item.id) }
        Button("Быстрый просмотр") {
            hub.shelf.selectOnly(item.id)
            hub.shelf.quickLook()
        }
        Button(item.isPinned ? "Открепить" : "Закрепить") { hub.shelf.togglePin([item.id]) }
        Button("Копировать путь") {
            hub.shelf.selectOnly(item.id)
            hub.shelf.copyPaths()
        }
        Divider()
        Button("Удалить с полки") { hub.shelf.remove([item.id]) }
        Divider()
        Button("Выбрать все") { hub.shelf.selectAll() }
        Button("Снять выделение") { hub.shelf.clearSelection() }
    }

    private var actionBar: some View {
        let shelf = hub.shelf
        let hasSelection = !shelf.selectedIDs.isEmpty
        return HStack(spacing: 2) {
            barButton("Просмотр", symbol: "eye", title: "Быстрый просмотр", enabled: hasSelection) {
                shelf.quickLook()
            }
            barButton("Поделиться", symbol: "square.and.arrow.up", enabled: hasSelection) {
                shelf.share(from: shareAnchor.view)
            }
            .background {
                ShelfShareAnchor { view in
                    shareAnchor.view = view
                }
            }
            barButton("AirDrop", symbol: "antenna.radiowaves.left.and.right", enabled: hasSelection) {
                shelf.airDrop()
            }
            barButton("Путь", symbol: "doc.on.doc", title: "Копировать путь", enabled: hasSelection) {
                shelf.copyPaths()
            }
            barButton(
                shelf.hasPinnedSelection ? "Открепить" : "Закрепить",
                symbol: "pin",
                enabled: hasSelection
            ) {
                shelf.togglePin()
            }
            Spacer(minLength: 0)
            barButton("Удалить", symbol: "trash", enabled: hasSelection) {
                shelf.removeSelection()
            }
            barButton("Очистить", symbol: "trash.slash", enabled: !shelf.items.isEmpty) {
                shelf.clear()
            }
        }
        .font(.caption)
        .buttonStyle(.plain)
    }

    private func barButton(
        _ label: String,
        symbol: String,
        title: String? = nil,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                if label == "AirDrop" { Text(label).lineLimit(1) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .foregroundStyle(enabled ? Color.primary.opacity(0.85) : Color.primary.opacity(0.3))
            .background(enabled ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .help(title ?? label)
        .accessibilityLabel(title ?? label)
    }
}

/// One row on the shelf: thumbnail, title, kind, pin and missing-file indicator.
struct ShelfRowView: View {
    let item: ShelfItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            ShelfThumbnailView(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary)
                HStack(spacing: 5) {
                    Text(item.kind.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if item.isManagedCache {
                        Text("копия")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor.opacity(0.7))
                    }
                    if !item.existsOnDisk {
                        Label("нет файла", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 0)
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Закреплено")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 9)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(selected ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Real Finder icon for files and folders, image preview for pictures.
struct ShelfThumbnailView: View {
    let item: ShelfItem

    var body: some View {
        Group {
            if item.kind == .image, let image = NSImage(contentsOf: item.url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}

/// Mutable holder for the share anchor; a plain reference so resolving it never loops the view update.
final class ShelfAnchorStore: @unchecked Sendable {
    var view: NSView?
}

/// Captures the hosting AppKit view so the share menu can be anchored to the action bar.
struct ShelfShareAnchor: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        Task { @MainActor in onResolve(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in onResolve(nsView) }
    }
}
