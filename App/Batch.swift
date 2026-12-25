import Foundation

nonisolated enum OutputFormat: String, CaseIterable, Sendable {
    case mp4, mov, mkv, webm, gif, m4a

    var fileExtension: String { rawValue }
    var title: String {
        switch self {
        case .mp4: "MP4"
        case .mov: "MOV"
        case .mkv: "MKV"
        case .webm: "WebM"
        case .gif: "GIF"
        case .m4a: "Audio only (M4A)"
        }
    }
    var shortTitle: String { self == .m4a ? "M4A audio" : title }
    /// What this kind of file can hold, best first. MOV has no AV1 or VP9, and WebM has nothing else.
    var codecs: [VideoCodec] {
        switch self {
        case .mp4: [.h264, .hevc, .av1]
        case .mov: [.h264, .hevc]
        case .mkv: [.h264, .hevc, .av1, .vp9]
        case .webm: [.vp9, .av1]
        case .gif, .m4a: []
        }
    }
}

nonisolated enum VideoCodec: String, CaseIterable, Sendable {
    case h264, hevc, av1, vp9
    var title: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .av1: "AV1"
        case .vp9: "VP9"
        }
    }
}

nonisolated enum Quality: String, CaseIterable, Sendable {
    case high, balanced, small
    var title: String { rawValue.capitalized }
}

nonisolated enum MaxSize: Int, CaseIterable, Sendable {
    case original = 0, p1080 = 1080, p720 = 720, p480 = 480
    var title: String { self == .original ? "Original" : "\(rawValue)p" }
}

nonisolated struct OutputSettings: Equatable, Sendable {
    var format = OutputFormat.mp4
    /// The codec the user picked last. `videoCodec` is the one that is used.
    var codec = VideoCodec.h264
    var quality = Quality.balanced
    var maxSize = MaxSize.original

    static let formatKey = "format", codecKey = "codec", qualityKey = "quality", maxSizeKey = "maxSize"

    static func load(from defaults: UserDefaults = .standard) -> OutputSettings {
        var s = OutputSettings()
        if let v = defaults.string(forKey: formatKey).flatMap(OutputFormat.init) { s.format = v }
        if let v = defaults.string(forKey: codecKey).flatMap(VideoCodec.init) { s.codec = v }
        if let v = defaults.string(forKey: qualityKey).flatMap(Quality.init) { s.quality = v }
        if let v = MaxSize(rawValue: defaults.integer(forKey: maxSizeKey)) { s.maxSize = v }
        return s
    }

    /// The picked codec if the format can hold it, otherwise the format's first. Nil for GIF and M4A.
    var videoCodec: VideoCodec? { format.codecs.contains(codec) ? codec : format.codecs.first }

    /// The limit on the short side, in pixels, that a conversion applies. GIF always has one.
    var sizeCap: Int? {
        let chosen = maxSize == .original ? nil : maxSize.rawValue
        switch format {
        case .m4a: return nil
        case .gif:
            let tier = switch quality { case .high: 720; case .balanced: 480; case .small: 320 }
            return min(tier, chosen ?? tier)
        case .mp4, .mov, .mkv, .webm: return chosen
        }
    }

    /// What the format bar shows: "MP4 · H.264", "WebM · VP9 · Small · 720p", "GIF · 480p".
    var summary: String {
        var parts = [format.shortTitle]
        if let videoCodec { parts.append(videoCodec.title) }
        if quality != .balanced { parts.append(quality.title) }
        if let sizeCap { parts.append("\(sizeCap)p") }
        return parts.joined(separator: " · ")
    }
}

nonisolated struct Job: Equatable, Sendable {
    var input: URL
    var settings: OutputSettings
}

nonisolated struct Problem: Equatable, Sendable {
    var name: String
    var message: String
    var detail = ""        // ffmpeg's own words for a failure the app has no message for; shown in the tooltip
}

/// The whole UI state: one batch of dropped files. A value type so it is testable without a process.
nonisolated struct Batch: Equatable, Sendable {
    let id = UUID()
    private(set) var pending: [Job] = []
    private(set) var current: Job?
    private(set) var outputs: [URL] = []
    private(set) var problems: [Problem] = []
    private(set) var completed = 0
    var fraction: Double?

    enum Phase: Equatable { case idle, working, finished }

    var phase: Phase {
        if current != nil || !pending.isEmpty { return .working }
        return completed == 0 ? .idle : .finished
    }
    var total: Int { completed + pending.count + (current == nil ? 0 : 1) }

    /// While working, files are appended. Otherwise they replace the previous batch.
    mutating func add(_ inputs: [URL], settings: OutputSettings) {
        if phase != .working { self = Batch() }
        pending += inputs.map { Job(input: $0, settings: settings) }
    }

    mutating func startNext() -> Job? {
        guard current == nil, !pending.isEmpty else { return nil }
        current = pending.removeFirst()
        fraction = nil
        return current
    }

    mutating func succeed(output: URL, warning: String?) {
        guard let job = current else { return }
        outputs.append(output)
        if let warning { problems.append(Problem(name: job.input.lastPathComponent, message: warning)) }
        finishCurrent()
    }

    mutating func fail(_ message: String, detail: String = "") {
        guard let job = current else { return }
        problems.append(Problem(name: job.input.lastPathComponent, message: message, detail: detail))
        finishCurrent()
    }

    /// Drops the running and waiting files. Finished results stay.
    mutating func cancel() {
        pending = []
        current = nil
        fraction = nil
    }

    private mutating func finishCurrent() {
        current = nil
        fraction = nil
        completed += 1
    }
}
