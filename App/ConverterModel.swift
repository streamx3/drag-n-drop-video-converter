import AppKit
import Observation

/// Owns the batch and the one worker task. Main actor (the project default), so every mutation is serialized.
@Observable
final class ConverterModel {
    private(set) var batch = Batch()
    private(set) var toolsMissing = false
    /// Counts Cancel and Clear. A promised file that arrives after one belongs to a drop the user gave up on.
    private(set) var cancelCount = 0
    var showSettings = false
    @ObservationIgnored private var worker: Task<Void, Never>?

    private static let cacheRoot = URL.cachesDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "DragConvert", directoryHint: .isDirectory)
    /// One folder per batch of results.
    let outputRoot = cacheRoot.appending(path: "Outputs", directoryHint: .isDirectory)
    /// One folder per drop of promised files (Photos, Mail, a browser): the source app writes the files here.
    let promiseRoot = cacheRoot.appending(path: "Dropped", directoryHint: .isDirectory)

    init() {
        checkTools()
        removeOldOutputs()
    }

    func checkTools() { toolsMissing = Tools.locate() == nil }

    /// Every way in (drop, File > Open…) lands here. Settings are read now and travel with each job.
    func add(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)      // a drop can also carry web URLs
            // A Finder alias is a small bookmark file: convert what it points to. Never mounts a volume for it.
            .map { (try? URL(resolvingAliasFileAt: $0, options: [.withoutUI, .withoutMounting])) ?? $0 }
        checkTools()
        guard !files.isEmpty, !toolsMissing else { return }
        batch.add(files, settings: .load())
        if worker == nil { worker = Task { await drain() } }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Cancels if working, otherwise clears the results from the window (files stay on disk).
    func cancelOrClear() {
        cancelCount += 1
        if batch.phase == .working {
            worker?.cancel()      // runs the SIGKILL handler synchronously
            worker = nil
            batch.cancel()
        } else {
            batch = Batch()
        }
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
            guard let tools = Tools.locate() else {
                batch.fail("ffmpeg not found.")
                continue
            }
            let folder = outputRoot.appending(path: batch.id.uuidString, directoryHint: .isDirectory)
            do {
                let result = try await Converter.convert(job, tools: tools, into: folder) { [weak self] fraction in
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
        let folders = [outputRoot, promiseRoot].flatMap {
            (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        }
        for folder in folders {
            let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date < limit { try? files.removeItem(at: folder) }
        }
    }
}
