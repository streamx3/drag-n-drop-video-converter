import Foundation

nonisolated enum OutputFormat: String, CaseIterable, Sendable {
    case h264, hevc, webm, gif, m4a

    var fileExtension: String {
        switch self {
        case .h264, .hevc: "mp4"
        case .webm: "webm"
        case .gif: "gif"
        case .m4a: "m4a"
        }
    }
    var title: String {
        switch self {
        case .h264: "MP4 (H.264)"
        case .hevc: "MP4 (HEVC)"
        case .webm: "WebM (VP9)"
        case .gif: "GIF"
        case .m4a: "Audio only (M4A)"
        }
    }
    var shortTitle: String {
        switch self {
        case .h264: "MP4 · H.264"
        case .hevc: "MP4 · HEVC"
        case .webm: "WebM · VP9"
        case .gif: "GIF"
        case .m4a: "M4A audio"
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
    var format = OutputFormat.h264
    var quality = Quality.balanced
    var maxSize = MaxSize.original

    static let formatKey = "format", qualityKey = "quality", maxSizeKey = "maxSize"

    static func load(from defaults: UserDefaults = .standard) -> OutputSettings {
        var s = OutputSettings()
        if let v = defaults.string(forKey: formatKey).flatMap(OutputFormat.init) { s.format = v }
        if let v = defaults.string(forKey: qualityKey).flatMap(Quality.init) { s.quality = v }
        if let v = MaxSize(rawValue: defaults.integer(forKey: maxSizeKey)) { s.maxSize = v }
        return s
    }

    /// The limit on the short side, in pixels, that a conversion applies. GIF always has one.
    var sizeCap: Int? {
        let chosen = maxSize == .original ? nil : maxSize.rawValue
        switch format {
        case .m4a: return nil
        case .gif:
            let tier = switch quality { case .high: 720; case .balanced: 480; case .small: 320 }
            return min(tier, chosen ?? tier)
        case .h264, .hevc, .webm: return chosen
        }
    }

    /// What the format bar shows: "MP4 · H.264", "WebM · VP9 · Small · 720p", "GIF · 480p".
    var summary: String {
        var parts = [format.shortTitle]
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
