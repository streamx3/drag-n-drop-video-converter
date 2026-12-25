import AppKit
import SwiftUI

/// The drag-out view. AppKit, because it drags several real files at once, copy-only, never back into this app.
/// Use it as an `.overlay` on the result tile. Nothing under it receives mouse events.
struct FileDragSource: NSViewRepresentable {
    var files: [URL]
    var onClick: () -> Void
    var onDragging: (Bool) -> Void

    func makeNSView(context: Context) -> FileDragNSView { FileDragNSView(frame: .zero) }

    func updateNSView(_ view: FileDragNSView, context: Context) {
        view.files = files
        view.onClick = onClick
        view.onDragging = onDragging
        view.toolTip = files.map(\.lastPathComponent).joined(separator: "\n")
    }
}

final class FileDragNSView: NSView, NSDraggingSource {
    var files: [URL] = []
    var onClick: (() -> Void)?
    var onDragging: ((Bool) -> Void)?
    private var mouseDownEvent: NSEvent?

    override var mouseDownCanMoveWindow: Bool { false }                             // drag the file, not the window
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }           // drag out of an inactive window
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }    // ...without raising it
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }         // no super: we own the gesture

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, !files.isEmpty else { return }
        let a = down.locationInWindow, b = event.locationInWindow
        guard hypot(b.x - a.x, b.y - a.y) >= 3 else { return }                      // below 3 pt it is still a click
        mouseDownEvent = nil
        let origin = convert(down.locationInWindow, from: nil)
        let items = files.map { url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)               // a plain file URL, no promise
            item.setDraggingFrame(NSRect(x: origin.x - 32, y: origin.y - 32, width: 64, height: 64),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        NSApp.preventWindowOrdering()
        onDragging?(true)
        let session = beginDraggingSession(with: items, event: down, source: self)
        session.draggingFormation = items.count > 1 ? .pile : .none
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownEvent != nil { onClick?() }
        mouseDownEvent = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []                                 // never move, never drop on ourselves
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragging?(false)
    }
}
