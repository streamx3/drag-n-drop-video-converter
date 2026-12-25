import AppKit
import Observation

/// Owns the batch and the one worker task. Main actor (the project default), so every mutation is serialized.
@Observable
final class ConverterModel {
    private(set) var batch = Batch()
    /// Counts Cancel and Clear. A promised file that arrives after one belongs to a drop the user gave up on.
    private(set) var cancelCount = 0
    var showSettings = false
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private(set) var preview: PreviewPanel?

    private static let cacheRoot = URL.cachesDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "DragConvert", directoryHint: .isDirectory)
    /// One folder per batch of results.
    let outputRoot = cacheRoot.appending(path: "Outputs", directoryHint: .isDirectory)
    /// One folder per drop of promised files (Photos, Mail, a browser): the source app writes the files here.
    let promiseRoot = cacheRoot.appending(path: "Dropped", directoryHint: .isDirectory)

    /// One folder per open preview, for copies that Apple's player can open.
    private let previewRoot = cacheRoot.appending(path: "Previews", directoryHint: .isDirectory)

    init() { removeOldOutputs() }

    /// Every way in (drop, File > Open…) lands here. Settings are read now and travel with each job.
    func add(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)      // a drop can also carry web URLs
            // A Finder alias is a small bookmark file: convert what it points to. Never mounts a volume for it.
            .map { (try? URL(resolvingAliasFileAt: $0, options: [.withoutUI, .withoutMounting])) ?? $0 }
        guard !files.isEmpty else { return }
        closePreview()            // it plays results that now leave the window
        batch.add(files, settings: .load())
        showSettings = false      // its button is hidden while converting
        if worker == nil { worker = Task { await drain() } }
    }

    /// Does nothing while converting: the window then shows only the progress.
    func toggleSettings() {
        if batch.phase != .working { showSettings.toggle() }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Cancels if working, otherwise clears the results from the window (files stay on disk).
    func cancelOrClear() {
        cancelCount += 1
        closePreview()
        if batch.phase == .working {
            worker?.cancel()      // runs the SIGKILL handler synchronously
            worker = nil
            batch.cancel()
        } else {
            batch = Batch()
        }
    }

    var canPreview: Bool { batch.phase == .finished && !batch.outputs.isEmpty && !showSettings }

    /// Space: plays the results in a panel of their own, or closes it.
    func togglePreview() {
        if let preview, preview.isVisible { return closePreview() }
        guard canPreview else { return }
        let panel = PreviewPanel(files: batch.outputs, folder: previewRoot)
        // Not under a window that floats on top.
        panel.level = NSApp.windows.first { $0.isVisible && !($0 is NSPanel) }?.level ?? .normal
        panel.makeKeyAndOrderFront(nil)
        preview = panel
    }

    func closePreview() {
        preview?.close()
        preview = nil
    }

    /// Selects the results of this batch in Finder. With none and nothing running, opens the folder that
    /// holds the results of the last 24 hours, so a result replaced by a newer drop can still be found.
    func revealOutputs() {
        if !batch.outputs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(batch.outputs)
        } else if batch.phase != .working {
            try? FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
            NSWorkspace.shared.open(outputRoot)
        }
    }

    /// One file at a time, in drop order. After every await, a cancelled worker must not touch `batch`.
    private func drain() async {
        // "Drop a long file and walk away" must not end in idle sleep. The display may still sleep.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Converting video")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        while let job = batch.startNext() {
            let folder = outputRoot.appending(path: batch.id.uuidString, directoryHint: .isDirectory)
            do {
                let result = try await Converter.convert(job, into: folder) { [weak self] fraction in
                    if !Task.isCancelled { self?.batch.fraction = fraction }
                }
                if Task.isCancelled { return }
                batch.succeed(output: result.output, warning: result.warning)
            } catch let error as ConversionError {
                if Task.isCancelled { return }
                if case .failed(let line) = error {
                    batch.fail(error.message, detail: String(line.prefix(300)))    // ffmpeg's first stderr line
                } else {
                    batch.fail(error.message)
                }
            } catch {
                if Task.isCancelled { return }
                batch.fail(error.localizedDescription)
            }
        }
        worker = nil
        // The user dropped a file and went elsewhere: bounce the Dock icon once.
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    /// Outputs are kept for a day: a chat app or upload page may read a dragged file late.
    private func removeOldOutputs() {
        let files = FileManager.default
        let limit = Date(timeIntervalSinceNow: -24 * 60 * 60)
        let folders = [outputRoot, promiseRoot, previewRoot].flatMap {
            (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        }
        for folder in folders {
            let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date < limit { try? files.removeItem(at: folder) }
        }
    }
}
