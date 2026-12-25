import Foundation

nonisolated struct Tools: Sendable {
    var ffmpeg: URL
    var ffprobe: URL

    /// App Resources (a bundled copy, not shipped in the MVP), Homebrew on Apple silicon, Homebrew on Intel, PATH.
    /// `DRAGCONVERT_NO_FFMPEG=1` in the environment makes the app behave as if ffmpeg were absent.
    static var searchDirectories: [String] {
        let environment = ProcessInfo.processInfo.environment
        if environment["DRAGCONVERT_NO_FFMPEG"] != nil { return [] }
        var dirs = [Bundle.main.resourceURL?.path].compactMap { $0 }
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs
    }

    static func locate(in directories: [String] = searchDirectories) -> Tools? {
        func find(_ name: String) -> URL? {
            directories.lazy.map { "\($0)/\(name)" }
                .first { FileManager.default.isExecutableFile(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
        }
        guard let ffmpeg = find("ffmpeg"), let ffprobe = find("ffprobe") else { return nil }
        return Tools(ffmpeg: ffmpeg, ffprobe: ffprobe)
    }
}

nonisolated struct MediaInfo: Decodable, Sendable {
    struct Stream: Decodable, Sendable {
        struct Disposition: Decodable, Sendable { var attached_pic: Int? }
        var codec_type: String?
        var color_transfer: String?
        var nb_frames: String?
        var duration: String?
        var disposition: Disposition?
    }
    struct Format: Decodable, Sendable {
        var format_name: String?
        var duration: String?
    }
    var streams: [Stream]?
    var format: Format?

    static let probeArguments = [
        "-v", "error", "-protocol_whitelist", "file,crypto,data", "-print_format", "json", "-show_entries",
        "format=format_name,duration:stream=codec_type,color_transfer,nb_frames,duration:stream_disposition=attached_pic",
    ]

    private var video: Stream? { streams?.first { $0.codec_type == "video" && $0.disposition?.attached_pic != 1 } }
    var hasVideo: Bool { video != nil }
    var hasAudio: Bool { streams?.contains { $0.codec_type == "audio" } ?? false }
    var duration: Double? { Self.seconds(format?.duration) }
    /// The length of what a conversion to `format` writes. The container's duration is that of its longest
    /// stream, which is wrong for GIF (video only) and M4A (first audio stream only) when the streams differ.
    func duration(for format: OutputFormat) -> Double? {
        switch format {
        case .gif: Self.seconds(video?.duration) ?? duration
        case .m4a: Self.seconds(streams?.first { $0.codec_type == "audio" }?.duration) ?? duration
        case .h264, .hevc, .webm: duration
        }
    }
    private static func seconds(_ text: String?) -> Double? {
        text.flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
    }
    var isHDR: Bool { ["smpte2084", "arib-std-b67"].contains(video?.color_transfer ?? "") }
    var isStillImage: Bool {
        guard let video, !hasAudio else { return false }
        let name = format?.format_name ?? ""
        return name == "image2" || name.hasSuffix("_pipe") || video.nb_frames == "1"
    }
}

nonisolated enum ConversionError: Error, Equatable {
    case unreadable, stillImage, noVideo, noAudio, diskFull, permission, missingEncoder
    case failed(String)

    var message: String {
        switch self {
        case .unreadable: "Can’t read this file."
        case .stillImage: "That’s a picture, not a video."
        case .noVideo: "This file has no video."
        case .noAudio: "This file has no audio."
        case .diskFull: "There isn’t enough disk space."
        case .permission: "No permission to read this file."
        case .missingEncoder: "Your ffmpeg can’t write this format."
        case .failed: "ffmpeg stopped with an error."
        }
    }

    init(stderr: String) {
        func has(_ s: String) -> Bool { stderr.contains(s) }
        if has("No space left on device") { self = .diskFull }
        else if has("Permission denied") || has("Operation not permitted") { self = .permission }
        else if has("Unknown encoder") || has("Encoder not found") { self = .missingEncoder }
        else if has("moov atom not found") || has("Invalid data found") || has("No such file or directory")
                    || has("EBML header parsing failed") || has("Is a directory") { self = .unreadable }
        else { self = .failed(String(stderr.split(separator: "\n").first ?? "")) }
    }

    static func check(_ info: MediaInfo, for format: OutputFormat) throws(ConversionError) {
        if info.isStillImage { throw .stillImage }
        if !info.hasVideo && !info.hasAudio { throw .unreadable }
        if format == .m4a { if !info.hasAudio { throw .noAudio } }
        else if !info.hasVideo { throw .noVideo }
    }
}

nonisolated enum FFmpegArguments {
    /// One argv per ffmpeg run. Every format is one pass except GIF (palette, then encode).
    /// `palette` is a scratch PNG used only by GIF.
    static func passes(settings: OutputSettings, isHDR: Bool, input: URL, output: URL, palette: URL) -> [[String]] {
        let options = ["-hide_banner", "-nostdin", "-y", "-v", "error", "-nostats", "-progress", "pipe:1",
                       "-protocol_whitelist", "file,crypto,data"]
        let source = ["-i", "file:" + input.path]
        let head = options + source
        // No source metadata in the result: phone clips carry the GPS position, and results are made to be shared.
        let tail = ["-map_metadata", "-1", "-map_chapters", "-1", "file:" + output.path]
        // Interlaced frames (DV, DVD, TV recordings) are deinterlaced; progressive frames pass through untouched.
        let deinterlace = "bwdif=mode=send_frame:deint=interlaced,"
        let tier = settings.quality
        // Apple's players find no audio in AAC with other layouts (2.1, 4.1, 10 channels and more), so remix those.
        let aacLayouts = ["-af", "aformat=channel_layouts=7.1|5.1|stereo|mono|ambisonic 1"]

        func pick<T>(_ high: T, _ balanced: T, _ small: T) -> T {
            switch tier { case .high: high; case .balanced: balanced; case .small: small }
        }

        switch settings.format {
        case .m4a:
            return [head + ["-map", "0:a:0", "-c:a", "aac", "-b:a", pick("256k", "192k", "128k"),
                            "-movflags", "+faststart"] + aacLayouts + tail]
        case .gif:
            // A source that changes resolution part-way (a recorded call) breaks this two-input graph when ffmpeg
            // rebuilds it. So: -reinit_filter 0, and a leading scale=iw:ih that brings later frames to the first
            // frame's size (bwdif refuses a size change). For every other source that scale passes frames through.
            let gifHead = options + ["-reinit_filter", "0"] + source
            let pre = "scale=iw:ih," + deinterlace + "fps=\(pick(20, 15, 10)),"
                + scale(cap: settings.sizeCap, option: "flags=lanczos", isHDR: isHDR) + ",format=rgb24"
            let analyze = gifHead + ["-map", "0:V:0", "-vf",
                "\(pre),palettegen=max_colors=\(pick(256, 256, 128)):stats_mode=diff",
                "-frames:v", "1", "-update", "1", "file:" + palette.path]
            let dither = pick("sierra2_4a", "bayer:bayer_scale=4", "bayer:bayer_scale=5")
            let encode = gifHead + ["-i", "file:" + palette.path, "-lavfi",
                "[0:V:0]\(pre)[x];[x][1:v]paletteuse=dither=\(dither):diff_mode=rectangle",
                "-loop", "0", "file:" + output.path]
            return [analyze, encode]
        case .h264, .hevc, .webm:
            var args = head + ["-map", "0:V:0", "-map", "0:a:0?",
                               "-vf", deinterlace + scale(cap: settings.sizeCap, option: "out_range=tv", isHDR: isHDR)]
            let aac = ["-c:a", "aac", "-b:a", pick("192k", "160k", "128k")] + aacLayouts
            switch settings.format {
            case .h264:
                args += ["-c:v", "libx264", "-preset", "medium", "-crf", pick("18", "23", "28"),
                         "-pix_fmt", "yuv420p", "-movflags", "+faststart"] + aac
            case .hevc:
                args += ["-c:v", "libx265", "-preset", "medium", "-crf", pick("21", "25", "30"),
                         "-x265-params", "log-level=error", "-pix_fmt", "yuv420p", "-tag:v", "hvc1",
                         "-movflags", "+faststart"] + aac
            default:
                args += ["-c:v", "libvpx-vp9", "-crf", pick("26", "32", "40"), "-b:v", "0", "-row-mt", "1",
                         "-deadline", "good", "-cpu-used", "4", "-pix_fmt", "yuv420p",
                         "-af", "aformat=channel_layouts=7.1|5.1|stereo|mono",
                         "-c:a", "libopus", "-b:a", pick("160k", "128k", "96k")]
            }
            return [args + tail]
        }
    }

    /// Square pixels, even dimensions, never upscales. `cap` limits the SHORT side.
    static func scale(cap: Int?, option: String, isHDR: Bool) -> String {
        let sar = "if(gt(sar,0),sar,1)"
        let factor = cap.map { "*min(1,\($0)/min(iw*\(sar),ih))" } ?? ""
        let hdr = isHDR
            ? ":out_color_matrix=bt709:out_primaries=bt709:out_transfer=bt709:intent=perceptual" : ""
        return "scale=w='trunc(iw*\(sar)\(factor)/2+0.001)*2':h='trunc(ih\(factor)/2+0.001)*2':"
            + option + hdr + ",setsar=1"
    }
}

/// Reads `-progress pipe:1` lines. Only `out_time_us` matters (`out_time_ms` is also microseconds).
nonisolated struct ProgressParser: Sendable {
    let duration: Double?
    private(set) var seconds = 0.0

    init(duration: Double?) { self.duration = duration }

    /// Returns a new fraction in 0...0.99, or nil if this line says nothing new.
    mutating func feed(_ line: String) -> Double? {
        guard line.hasPrefix("out_time_us="), let us = Int64(line.dropFirst("out_time_us=".count)) else { return nil }
        seconds = max(seconds, Double(us) / 1_000_000)
        return duration.map { min(seconds / $0, 0.99) }
    }
}
