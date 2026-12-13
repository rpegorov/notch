import SwiftUI

/// A separate grip lets a multi-selection leave as one native dragging session.
struct SelectionDrag: NSViewRepresentable {
    let items: [ShelfItem]
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) { view.items = items }

    final class Grip: NSView, NSDraggingSource {
        var items: [ShelfItem] = []
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let drag = items.filter(\.existsOnDisk).enumerated().map { index, item in
                let entry = NSDraggingItem(pasteboardWriter: item.url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: item.url.path)
                entry.setDraggingFrame(NSRect(x: point.x, y: point.y + CGFloat(min(index, 5) * 4),
                                                width: 36, height: 36), contents: icon)
                return entry
            }
            if !drag.isEmpty { beginDraggingSession(with: drag, event: event, source: self) }
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}
