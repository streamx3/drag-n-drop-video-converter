import AppKit
import SwiftUI

/// The whole-window drop target. AppKit, because SwiftUI's `dropDestination` ignores file promises, and that
/// is all Photos, Mail and some browsers offer. Use it as the `.background` of the root view.
struct FileDropTarget: NSViewRepresentable {
    var isEnabled: Bool                    // false while our own result tile is being dragged
    var promiseRoot: URL                   // promised files are written to a new folder in here
    var cancelCount: Int                   // promised files of a drop made before a Cancel or Clear are ignored
    var onTargeted: (Bool) -> Void
    var onFiles: ([URL]) -> Void

    func makeNSView(context: Context) -> FileDropNSView { FileDropNSView(frame: .zero) }

    func updateNSView(_ view: FileDropNSView, context: Context) {
        view.isEnabled = isEnabled
        view.promiseRoot = promiseRoot
        view.cancelCount = cancelCount
        view.onTargeted = onTargeted
        view.onFiles = onFiles
    }
}

final class FileDropNSView: NSView {
    var isEnabled = true
    var promiseRoot = URL.temporaryDirectory
    var cancelCount = 0
    var onTargeted: ((Bool) -> Void)?
    var onFiles: (([URL]) -> Void)?
    private let fileURLs: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }      // drags only; clicks go to the views above

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pasteboard = sender.draggingPasteboard
        guard isEnabled, pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLs)
                || pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) else { return [] }
        onTargeted?(true)
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onTargeted?(false) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { onTargeted?(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onTargeted?(false)
        guard isEnabled else { return false }
        let pasteboard = sender.draggingPasteboard
        // Real files first. A promise is the fallback, because receiving one makes a copy.
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLs) as? [URL], !urls.isEmpty {
            onFiles?(urls)
            return true
        }
        guard let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
              !promises.isEmpty else { return false }
        let folder = promiseRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return false }
        let cancelCount = cancelCount
        for promise in promises {
            // The source app writes each file, then this runs on the main queue. A failed promise is skipped,
            // and so is a file that arrives after the user pressed Cancel or cleared the window.
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                MainActor.assumeIsolated {
                    if error == nil, self.cancelCount == cancelCount { self.onFiles?([url]) }
                }
            }
        }
        return true
    }
}
