import AVKit
import SwiftUI

/// Plays the results, the way Quick Look does in Finder: Space opens and closes it, and with several results the arrow
/// keys go through them. Quick Look itself will not do: it cannot open MKV, WebM or, on most Macs, AV1, and it starts
/// with the sound on.
final class PreviewPanel: NSPanel {
    private let files: [URL]
    /// For copies of the files that Apple's player cannot open. Removed with the panel.
    private let folder: URL
    private var copies: [URL: URL] = [:]
    private var index = 0
    private let progress = Progress()
    private(set) var loading: Task<Void, Never>?
    private(set) var player: AVPlayer?

    @Observable final class Progress { var fraction: Double? }

    /// Starts loading the first file. `makeKeyAndOrderFront` shows the panel.
    init(files: [URL], folder: URL) {
        self.files = files
        self.folder = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        super.init(contentRect: CGRect(x: 0, y: 0, width: 480, height: 270),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        center()
        show(0)
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 49 where event.isARepeat: return                           // still held down from opening the panel
            case 49, 53: return close()                                     // Space, Esc
            case 123 where files.count > 1: return show(index - 1)          // left
            case 124 where files.count > 1: return show(index + 1)          // right
            default: break
            }
        }
        super.sendEvent(event)
    }

    override func close() {
        loading?.cancel()
        player?.pause()
        player = nil
        try? FileManager.default.removeItem(at: folder)
        super.close()
    }

    private func show(_ position: Int) {
        loading?.cancel()
        player?.pause()
        player = nil
        index = (position + files.count) % files.count
        let file = files[index]
        title = file.lastPathComponent + (files.count > 1 ? " (\(index + 1) of \(files.count))" : "")
        loading = Task { [weak self] in
            do { try await self?.load(file) } catch {
                if !Task.isCancelled { self?.place(NSHostingView(rootView: Text("Can’t play this file.").padding(40))) }
            }
        }
    }

    private func load(_ file: URL) async throws {
        if file.pathExtension.lowercased() == "gif" {
            guard let image = NSImage(contentsOf: file) else { throw ConversionError.unreadable }
            let view = NSImageView(image: image)
            view.animates = true
            view.imageScaling = .scaleProportionallyUpOrDown
            return place(view, size: image.size)
        }
        var asset = AVURLAsset(url: copies[file] ?? file)
        if try await !asset.load(.isPlayable) {
            progress.fraction = nil
            place(NSHostingView(rootView: PreviewProgress(progress: progress)))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appending(path: "\(index).mp4")
            try await Converter.previewCopy(of: file, to: copy) { [progress] in progress.fraction = $0 }
            copies[file] = copy
            asset = AVURLAsset(url: copy)
        }
        let video = try await asset.loadTracks(withMediaType: .video).first
        let size = try await video?.load(.naturalSize, .preferredTransform)
        try Task.checkCancellation()
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        // Silent until the user turns the sound on in the controls. A file that is only sound would be nothing then.
        player.isMuted = video != nil
        self.player = player
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = video == nil ? .inline : .floating
        view.showsFullScreenToggleButton = video != nil
        let shown = size.map { CGRect(origin: .zero, size: $0.0).applying($0.1).size }
        place(view, size: shown ?? CGSize(width: 420, height: 90))
        player.play()
    }

    /// Puts a view into the panel. With a size, the panel takes its shape and keeps its center.
    private func place(_ view: NSView, size: CGSize? = nil) {
        if let size, size.width > 0, size.height > 0 {
            let room = (screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
            let middle = CGPoint(x: frame.midX, y: frame.midY)
            var new = frameRect(forContentRect: CGRect(origin: .zero, size: Self.fit(size, in: room)))
            new.origin = CGPoint(x: middle.x - new.width / 2, y: middle.y - new.height / 2)
            contentAspectRatio = size
            setFrame(new, display: true)
        }
        view.frame = CGRect(origin: .zero, size: contentLayoutRect.size)
        view.autoresizingMask = [.width, .height]
        let container = NSView(frame: view.frame)                           // so that no view can dictate the size
        container.addSubview(view)
        contentView = container
    }

    /// The video's own size, but at most 70% of the screen and, if it is tiny, 320 points wide.
    static func fit(_ size: CGSize, in room: CGSize) -> CGSize {
        let most = min(room.width * 0.7 / size.width, room.height * 0.7 / size.height)
        let scale = min(max(1, 320 / size.width), most)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

/// While a copy is made for the player.
private struct PreviewProgress: View {
    var progress: PreviewPanel.Progress

    var body: some View {
        ZStack {
            ProgressRing(fraction: progress.fraction)
            Text(progress.fraction ?? 0, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
