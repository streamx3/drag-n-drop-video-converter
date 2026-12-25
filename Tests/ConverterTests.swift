import AppKit
import AVFoundation
import Foundation
import os
import Testing
@testable import DragConvert

private let input = URL(fileURLWithPath: "/in/my clip.mov")
private let out = URL(fileURLWithPath: "/out/my clip.mp4")
private let palette = URL(fileURLWithPath: "/out/.palette.png")
private let plainScale = "scale=w='trunc(iw*if(gt(sar,0),sar,1)/2+0.001)*2':h='trunc(ih/2+0.001)*2':out_range=tv,setsar=1"

private let deinterlace = "bwdif=mode=send_frame:deint=interlaced,"

private func arguments(_ format: OutputFormat, _ codec: VideoCodec = .h264, _ quality: Quality = .balanced,
                       _ maxSize: MaxSize = .original, isHDR: Bool = false) -> [[String]] {
    FFmpegArguments.passes(settings: .init(format: format, codec: codec, quality: quality, maxSize: maxSize),
                           isHDR: isHDR, input: input, output: out, palette: palette)
}

@Suite struct ArgumentTests {
    @Test func defaultIsExact() {
        #expect(OutputSettings() == OutputSettings(format: .mp4, codec: .h264, quality: .balanced, maxSize: .original))
        #expect(arguments(.mp4) == [[
            "-hide_banner", "-nostdin", "-y", "-v", "error", "-nostats", "-progress", "pipe:1",
            "-protocol_whitelist", "file,crypto,data", "-i", "file:/in/my clip.mov",
            "-map", "0:V:0", "-map", "0:a:0?", "-vf", deinterlace + plainScale,
            "-c:v", "libx264", "-preset", "medium", "-crf", "23", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
            "-c:a", "aac", "-b:a", "160k", "-af", "aformat=channel_layouts=7.1|5.1|stereo|mono|ambisonic 1",
            "-map_metadata", "-1", "-map_chapters", "-1", "file:/out/my clip.mp4",
        ]])
    }

    @Test func qualityTiers() {
        func has(_ format: OutputFormat, _ codec: VideoCodec, _ quality: Quality, _ part: [String]) -> Bool {
            arguments(format, codec, quality)[0].joined(separator: " ").contains(part.joined(separator: " "))
        }
        #expect(has(.mp4, .h264, .high, ["libx264", "-preset", "medium", "-crf", "18"]) && has(.mp4, .h264, .small, ["-crf", "28"]))
        #expect(has(.mp4, .hevc, .high, ["libx265", "-preset", "medium", "-crf", "21"]) && has(.mp4, .hevc, .balanced, ["-crf", "25"])
                && has(.mp4, .hevc, .small, ["-crf", "30"]))
        #expect(has(.mp4, .av1, .high, ["libsvtav1", "-preset", "8", "-crf", "24"]) && has(.mp4, .av1, .small, ["-crf", "42"]))
        #expect(has(.webm, .vp9, .high, ["libvpx-vp9", "-crf", "26", "-b:v", "0"]) && has(.webm, .vp9, .small, ["-crf", "40", "-b:v", "0"]))
        #expect(has(.webm, .vp9, .balanced, ["-c:a", "libopus", "-b:a", "128k", "-af", "aformat=channel_layouts=7.1|5.1|stereo|mono"]))
        #expect(has(.m4a, .h264, .high, ["-map", "0:a:0", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart"]))
        #expect(!has(.m4a, .h264, .balanced, ["-vf"]))
    }

    @Test func containerDetails() {
        for format in [OutputFormat.mp4, .mov, .mkv] {
            let isApple = format != .mkv
            #expect(arguments(format, .hevc)[0].contains("hvc1") == isApple)
            #expect(arguments(format, .h264)[0].contains("+faststart") == isApple)
            #expect(arguments(format, .h264)[0].contains("aac"))
        }
        #expect(!arguments(.webm, .av1)[0].contains("+faststart") && arguments(.webm, .av1)[0].contains("libopus"))
    }

    /// The codec the user picked last stays picked, but a format that cannot hold it uses its own first one.
    @Test func codecFollowsTheFormat() {
        func used(_ format: OutputFormat, _ codec: VideoCodec) -> VideoCodec? { OutputSettings(format: format, codec: codec).videoCodec }
        #expect(used(.mp4, .av1) == .av1 && used(.mov, .av1) == .h264 && used(.mp4, .vp9) == .h264 && used(.mkv, .vp9) == .vp9)
        #expect(used(.webm, .h264) == .vp9 && used(.webm, .av1) == .av1 && used(.gif, .hevc) == nil && used(.m4a, .hevc) == nil)
        for codec in VideoCodec.allCases { #expect(OutputFormat.allCases.contains { $0.codecs.contains(codec) }) }
    }

    @Test func loadsSettings() throws {
        let name = "dragconvert-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(OutputSettings.load(from: defaults) == OutputSettings())
        for (key, value) in [("format", "mkv"), ("codec", "av1"), ("quality", "small")] { defaults.set(value, forKey: key) }
        defaults.set(720, forKey: "maxSize")
        #expect(OutputSettings.load(from: defaults) == OutputSettings(format: .mkv, codec: .av1, quality: .small, maxSize: .p720))
        defaults.set("webm9", forKey: "format")                        // unknown: the default
        #expect(OutputSettings.load(from: defaults).format == .mp4)
    }

    @Test func gifIsTwoPassesAndCapped() {
        let passes = arguments(.gif, .h264, .balanced, .p1080)
        #expect(passes.count == 2)
        #expect(passes[0].last == "file:/out/.palette.png" && passes[0].contains("-update"))
        #expect(passes[1].contains("file:/out/.palette.png") && passes[1].last == "file:/out/my clip.mp4")
        let filter = passes[1][passes[1].firstIndex(of: "-lavfi")! + 1]
        #expect(filter.hasPrefix("[0:V:0]scale=iw:ih," + deinterlace + "fps=15,scale=") && filter.contains("min(1,480/min("))
        for pass in passes {                                            // an input option: it must come before the first -i
            #expect(pass[(pass.firstIndex(of: "-i")! - 2)...].prefix(2) == ["-reinit_filter", "0"])
        }
        #expect(!arguments(.mp4)[0].contains("-reinit_filter"))
        #expect(filter.hasSuffix("paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle"))
        #expect(arguments(.gif, .h264, .high, .p480)[1].joined().contains("min(1,480/min("))
        #expect(arguments(.gif, .h264, .high)[1].joined().contains("min(1,720/min("))
    }

    @Test func scaleFilter() {
        #expect(FFmpegArguments.scale(cap: nil, option: "out_range=tv", isHDR: false) == plainScale)
        #expect(FFmpegArguments.scale(cap: 720, option: "out_range=tv", isHDR: true) ==
            "scale=w='trunc(iw*if(gt(sar,0),sar,1)*min(1,720/min(iw*if(gt(sar,0),sar,1),ih))/2+0.001)*2'"
            + ":h='trunc(ih*min(1,720/min(iw*if(gt(sar,0),sar,1),ih))/2+0.001)*2':out_range=tv"
            + ":out_color_matrix=bt709:out_primaries=bt709:out_transfer=bt709:intent=perceptual,setsar=1")
    }

    @Test func summaryText() {
        #expect(OutputSettings().summary == "MP4 · H.264")
        #expect(OutputSettings(format: .webm, quality: .small, maxSize: .p720).summary == "WebM · VP9 · Small · 720p")
        #expect(OutputSettings(format: .mov, codec: .hevc).summary == "MOV · HEVC")
        #expect(OutputSettings(format: .mkv, codec: .av1).summary == "MKV · AV1")
        #expect(OutputSettings(format: .m4a, quality: .high, maxSize: .p720).summary == "M4A audio · High")
        #expect(OutputSettings(format: .gif).summary == "GIF · 480p")
        #expect(OutputSettings(format: .gif, quality: .small, maxSize: .p1080).summary == "GIF · Small · 320p")
        #expect(OutputSettings(format: .gif, quality: .high, maxSize: .p480).sizeCap == 480)
        #expect(OutputSettings(format: .mkv).sizeCap == nil && OutputSettings(format: .m4a, maxSize: .p480).sizeCap == nil)
    }
}

@Suite struct ParserAndProbeTests {
    @Test func progressIsMonotonicAndCapped() {
        var p = ProgressParser(duration: 10)
        #expect(p.feed("frame=3") == nil)
        #expect(p.feed("out_time_us=5000000") == 0.5)
        #expect(p.feed("out_time_us=N/A") == nil)
        #expect(p.feed("out_time_ms=9000000") == nil)
        #expect(p.feed("out_time_us=4000000") == 0.5)
        #expect(p.feed("out_time_us=20000000") == 0.99)
        var unknown = ProgressParser(duration: nil)
        #expect(unknown.feed("out_time_us=5000000") == nil)
        #expect(unknown.seconds == 5)
    }

    func decode(_ json: String) throws -> MediaInfo { try JSONDecoder().decode(MediaInfo.self, from: Data(json.utf8)) }

    @Test func decodesProbeAndRejects() throws {
        let coverArt = try decode("""
        {"streams":[{"codec_type":"video","nb_frames":"1","disposition":{"attached_pic":1}},
                    {"codec_type":"audio"}],"format":{"format_name":"mp3","duration":"3.0"}}
        """)
        #expect(!coverArt.hasVideo && coverArt.hasAudio && coverArt.duration == 3 && !coverArt.isStillImage)
        #expect(throws: ConversionError.noVideo) { try ConversionError.check(coverArt, for: .mp4) }
        #expect(throws: Never.self) { try ConversionError.check(coverArt, for: .m4a) }

        let picture = try decode(#"{"streams":[{"codec_type":"video"}],"format":{"format_name":"png_pipe"}}"#)
        #expect(picture.isStillImage && picture.duration == nil)
        #expect(throws: ConversionError.stillImage) { try ConversionError.check(picture, for: .gif) }

        let hdr = try decode("""
        {"streams":[{"codec_type":"video","color_transfer":"smpte2084","nb_frames":"180","disposition":{"attached_pic":0}}],
         "format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","duration":"6.000000"}}
        """)
        #expect(hdr.isHDR && hdr.hasVideo && !hdr.hasAudio && hdr.duration == 6)
        #expect(throws: ConversionError.noAudio) { try ConversionError.check(hdr, for: .m4a) }
        #expect(throws: ConversionError.unreadable) { try ConversionError.check(try decode("{}"), for: .mp4) }

        // Progress is measured against the stream that is written, not against the longest one.
        let uneven = try decode("""
        {"streams":[{"codec_type":"video","duration":"2.000000"},{"codec_type":"audio","duration":"20.000000"},
                    {"codec_type":"audio","duration":"5.000000"}],"format":{"duration":"20.000000"}}
        """)
        #expect(uneven.duration(for: .gif) == 2 && uneven.duration(for: .m4a) == 20 && uneven.duration(for: .mkv) == 20)
        let matroska = try decode(#"{"streams":[{"codec_type":"video"}],"format":{"duration":"7.5"}}"#)
        #expect(matroska.duration(for: .gif) == 7.5 && matroska.duration(for: .m4a) == 7.5)
    }

    @Test func mapsStderr() {
        #expect(ConversionError(stderr: "[mov @ 0x1] moov atom not found\nx: Invalid data found") == .unreadable)
        #expect(ConversionError(stderr: "x: No space left on device\nInvalid data found") == .diskFull)
        #expect(ConversionError(stderr: "file:/a/b.mov: Permission denied") == .permission)
        #expect(ConversionError(stderr: "something odd\nmore") == .failed("something odd"))
    }
}

@Suite struct NamingAndBatchTests {
    let folder = URL(fileURLWithPath: "/o", isDirectory: true)

    @Test func naming() {
        func name(_ path: String, taken: Set<String> = []) -> String {
            Converter.outputURL(for: URL(fileURLWithPath: path), fileExtension: "mp4", in: folder) {
                taken.contains($0.lastPathComponent)
            }.lastPathComponent
        }
        #expect(name("/a/clip.mov") == "clip.mp4")
        #expect(name("/a/clip.MP4") == "clip-converted.mp4")
        #expect(name("/a/clip.mov", taken: ["clip.mp4", "clip 2.mp4"]) == "clip 3.mp4")
        #expect(name("/a/.hidden.mov") == "hidden.mp4")
        #expect(name("/a/.mov") == "mov.mp4")
        let long = name("/a/" + String(repeating: "é", count: 120) + ".mp4", taken: [])
        #expect(long.utf8.count > 150 && long.utf8.count <= 214 && long.hasSuffix("-converted.mp4"))
    }

    @Test func transitions() {
        var b = Batch()
        #expect(b.phase == .idle)
        b.add([input, input], settings: .init())
        #expect(b.phase == .working && b.total == 2)
        #expect(b.startNext() != nil && b.startNext() == nil)          // one at a time
        b.fraction = 0.5
        b.succeed(output: out, warning: "w")
        #expect(b.fraction == nil && b.completed == 1 && b.problems.count == 1)
        b.add([input], settings: .init(format: .gif))                   // appended while working
        #expect(b.total == 3 && b.outputs == [out])
        _ = b.startNext()
        b.fail("x", detail: "ffmpeg said so")
        #expect(b.problems.last == Problem(name: "my clip.mov", message: "x", detail: "ffmpeg said so"))
        #expect(b.startNext()?.settings.format == .gif)
        b.cancel()                                                      // keeps finished results
        #expect(b.phase == .finished && b.outputs == [out] && b.problems.count == 2 && b.total == 2)
        b.succeed(output: out, warning: nil)                            // a late callback changes nothing
        #expect(b.outputs == [out])
        let old = b.id
        b.add([input], settings: .init())                               // a drop after the end starts a new batch
        #expect(b.id != old && b.outputs.isEmpty && b.total == 1)
        b.cancel()
        #expect(b.phase == .idle)
    }
}

@Suite struct ModelTests {
    @Test @MainActor func settingsStayClosedWhileConverting() {
        let model = ConverterModel()
        model.toggleSettings()
        #expect(model.showSettings)
        model.add([input])                                              // the worker has not run yet: this is synchronous
        #expect(model.batch.phase == .working && !model.showSettings)
        model.toggleSettings()
        #expect(!model.showSettings)
        model.cancelOrClear()
        #expect(model.batch.phase == .idle)
    }
}

/// The real window and menu bar of the app that hosts these tests.
@Suite struct MenuTests {
    @Test @MainActor func floatOnTop() async throws {
        let key = "floatOnTop", old = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(old, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let menus = try #require(NSApp.mainMenu).items.compactMap(\.submenu)
        let menu = try #require(menus.first { $0.items.contains { $0.title == "Float on Top" } })
        #expect(menu.title == "Window" && NSApp.helpMenu != nil)                  // the Help menu has the search field
        let window = try #require(NSApp.windows.first { $0.title == "Drag'n'Drop Video Converter" })
        for floats in [true, false] {
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Float on Top"))
            for _ in 0..<100 where (window.level > .normal) != floats { try await Task.sleep(for: .milliseconds(20)) }
            #expect((window.level > .normal) == floats)
            menu.delegate?.menuNeedsUpdate?(menu)                                 // what opening the menu does
            #expect(menu.item(withTitle: "Float on Top")?.state == (floats ? .on : .off))
        }
    }

    @Test @MainActor func spacePlaysTheResultAndNothingElse() throws {
        let items = try #require(NSApp.mainMenu).items.compactMap(\.submenu).flatMap(\.items)
        let item = try #require(items.first { $0.title == "Play Preview" })
        #expect(item.keyEquivalent == " " && item.keyEquivalentModifierMask.isEmpty && !item.isEnabled)
        let model = ConverterModel()
        model.togglePreview()
        #expect(!model.canPreview && model.preview == nil)
    }

    @Test @MainActor func previewSize() {
        let room = CGSize(width: 1500, height: 1000)
        #expect(PreviewPanel.fit(CGSize(width: 640, height: 360), in: room) == CGSize(width: 640, height: 360))
        #expect(PreviewPanel.fit(CGSize(width: 3840, height: 2160), in: room) == CGSize(width: 1050, height: 591))
        #expect(PreviewPanel.fit(CGSize(width: 1080, height: 1920), in: room) == CGSize(width: 394, height: 700))
        #expect(PreviewPanel.fit(CGSize(width: 64, height: 64), in: room) == CGSize(width: 320, height: 320))
    }
}

/// Runs the FFmpeg that is linked into the app on generated clips.
/// Every test that starts a process lives here, so that they run one at a time.
@Suite(.serialized)
struct IntegrationTests {
    let folder = URL.temporaryDirectory.appending(path: "dragconvert-tests-\(UUID().uuidString)",
                                                  directoryHint: .isDirectory)

    func makeClip(_ name: String, seconds: Int, extra: [String] = [], size: String = "640x360",
                  audioSeconds: Int? = nil) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let status = try await ChildProcess.run(.ffmpeg, [
            "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=\(size):rate=30:duration=\(seconds)",
            "-f", "lavfi", "-i", "sine=duration=\(audioSeconds ?? seconds)"] + extra + ["file:" + url.path],
            errorLog: folder.appending(path: "gen.log")) { _ in }
        try #require(status == 0)
        return url
    }

    func convert(_ input: URL, _ settings: OutputSettings = .init()) async throws -> Converted {
        try await Converter.convert(.init(input: input, settings: settings), into: folder) { _ in }
    }

    func probe(_ url: URL) async throws -> MediaInfo {
        var json = ""
        _ = try await ChildProcess.run(.ffprobe, MediaInfo.probeArguments + ["file:" + url.path],
                                       errorLog: folder.appending(path: "probe.log")) { json += $0 }
        return try JSONDecoder().decode(MediaInfo.self, from: Data(json.utf8))
    }

    @Test func ffmpegIsLinkedIntoTheApp() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let version = try await run(.ffmpeg, ["-version"])
        #expect(version.hasPrefix("ffmpeg version 9.1 ") && version.contains("--enable-gpl"))
        #expect(!version.contains("--enable-nonfree") && !version.contains("--enable-shared"))
        #expect(try await run(.ffprobe, ["-version"]).hasPrefix("ffprobe version 9.1 "))
        let encoders = try await run(.ffmpeg, ["-hide_banner", "-encoders"])
        for name in ["libx264", "libx265", "libsvtav1", "libvpx-vp9", "libopus", "aac"] {
            #expect(encoders.contains(" \(name) "), "\(name)")
        }
    }

    nonisolated static let everyOutput = OutputFormat.allCases.flatMap { format in
        format.codecs.isEmpty ? [OutputSettings(format: format)] : format.codecs.map { OutputSettings(format: format, codec: $0) }
    }

    @Test(arguments: everyOutput, Quality.allCases)
    func converts(_ output: OutputSettings, _ quality: Quality) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = output.format
        let clip = try await makeClip("it's 100%d a:b — clip.mpg", seconds: 1)
        let result = try await convert(clip, .init(format: format, codec: output.codec, quality: quality, maxSize: .p480))
        #expect(result.output.lastPathComponent == "it's 100%d a:b — clip." + format.fileExtension)
        #expect(result.warning == nil)
        let info = try await probe(result.output)
        #expect(format == .m4a ? (info.hasAudio && !info.hasVideo) : info.hasVideo)
        #expect(info.hasAudio == (format != .gif))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == [clip.lastPathComponent, "gen.log", result.output.lastPathComponent, "probe.log"].sorted())
        // ffprobe's names for the codecs are the ones `VideoCodec` uses.
        let codecs = try await run(.ffprobe, ["-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0",
                                              "file:" + result.output.path])
        let sound = format == .gif ? [] : [format == .webm ? "opus" : "aac"]
        let picture = format == .m4a ? [] : [output.videoCodec?.rawValue ?? "gif"]
        #expect(codecs.split(separator: "\n").map(String.init) == picture + sound)
    }

    /// The Mac's own frameworks, and so QuickTime, Finder previews and iMovie, must accept what is made for them.
    @Test(arguments: [OutputFormat.mp4, .mov], [VideoCodec.h264, .hevc])
    func applePlayersCanReadIt(_ format: OutputFormat, _ codec: VideoCodec) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try await convert(try await makeClip("in.mkv", seconds: 1), .init(format: format, codec: codec))
        let asset = AVURLAsset(url: result.output)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
    }

    /// Every kind of result plays, also those that Apple's player cannot open, silent unless it is only sound.
    @Test(arguments: everyOutput)
    @MainActor func previews(_ output: OutputSettings) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try await convert(try await makeClip("in.mpg", seconds: 1), output).output
        let copies = folder.appending(path: "previews")
        let panel = PreviewPanel(files: [result, result], folder: copies)
        await panel.loading?.value
        #expect(panel.title == "in.\(output.format.fileExtension) (1 of 2)")
        if output.format == .gif {
            let view = try #require(panel.contentView?.subviews.first as? NSImageView)
            #expect(view.animates && panel.player == nil)
        } else {
            let player = try #require(panel.player), item = try #require(player.currentItem)
            for _ in 0..<200 where item.status == .unknown { try await Task.sleep(for: .milliseconds(20)) }
            #expect(item.status == .readyToPlay)
            #expect(player.isMuted == (output.format != .m4a))
            #expect(try await item.asset.loadTracks(withMediaType: .audio).count == 1)
        }
        func press(_ key: UInt16) throws {
            panel.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: key)))
        }
        try press(124)                                                      // right arrow: the second file
        await panel.loading?.value
        #expect(panel.title.hasSuffix("(2 of 2)"))
        try press(49)                                                       // Space closes, and nothing is left behind
        #expect(panel.player == nil)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? []).isEmpty)
    }

    @Test(arguments: everyOutput.filter { $0.format == .mkv || $0.format == .gif })
    func convertsHDRToSDR(_ output: OutputSettings) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("hdr.mp4", seconds: 1, extra: [
            "-vf", "format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc",
            "-c:v", "libx264", "-pix_fmt", "yuv420p10le", "-c:a", "aac"])
        #expect(try await probe(clip).isHDR)
        let result = try await convert(clip, output)
        #expect(try await !probe(result.output).isHDR)
    }

    /// What phones, cameras and downloads bring in: each of these is decoded by the linked FFmpeg.
    @Test(arguments: [("a.mov", "libx265", "aac"), ("b.mkv", "libsvtav1", "libopus"), ("c.webm", "libvpx-vp9", "libopus"),
                      ("d.avi", "mpeg4", "ac3"), ("e.mov", "prores_ks", "pcm_s16le"), ("f.wmv", "wmv2", "wmav2")])
    func readsOtherFormats(_ name: String, _ video: String, _ audio: String) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip(name, seconds: 1, extra: ["-c:v", video, "-c:a", audio, "-ar", "48000"])
        let info = try await probe(try await convert(clip).output)
        #expect(info.hasVideo && info.hasAudio)
    }

    @Test func reportsProgress() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("progress.mkv", seconds: 3)
        let seen = OSAllocatedUnfairLock(initialState: [Double]())
        _ = try await Converter.convert(.init(input: clip, settings: .init()), into: folder) { fraction in seen.withLock { $0.append(fraction) } }
        let fractions = seen.withLock { $0 }
        #expect(!fractions.isEmpty && fractions == fractions.sorted() && fractions.allSatisfy { $0 > 0 && $0 <= 0.99 })
    }

    @Test func damagedInputs() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("whole.mp4", seconds: 6, extra: ["-movflags", "+faststart"])
        let data = try Data(contentsOf: clip)
        // Cut in the middle of the media: ffmpeg exits 0 with a short result.
        let cut = folder.appending(path: "cut.mp4")
        try data.prefix(data.count / 5).write(to: cut)
        #expect(try await convert(cut).warning == "The result may be incomplete.")
        // Cut right after the index: no media at all. ffmpeg still exits 0 for M4A with a header-only file.
        let headerOnly = folder.appending(path: "header only.mp4")
        try data.prefix(try #require(data.range(of: Data("mdat".utf8))).upperBound).write(to: headerOnly)
        for format in [OutputFormat.m4a, .mp4] {
            await #expect(throws: ConversionError.unreadable) { try await convert(headerOnly, .init(format: format)) }
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "header only.m4a").path))
    }

    /// stdout and stderr of one more tool run, for the checks that `MediaInfo` does not cover.
    func run(_ tool: Tool, _ arguments: [String]) async throws -> String {
        let log = folder.appending(path: "run.log")
        var text = ""
        _ = try await ChildProcess.run(tool, arguments, errorLog: log) { text += $0 + "\n" }
        return text + ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }

    /// AAC keeps odd layouts such as 2.1, and Apple's players then find no audio at all in the result.
    @Test(arguments: [OutputFormat.mp4, .mov, .m4a])
    func remixesAudioLayoutsThatApplePlayersCannotRead(_ format: OutputFormat) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let layout = ["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=channel_layout", "-of", "csv=p=0"]
        let clip = try await makeClip("lfe.mkv", seconds: 1, extra: [
            "-af", "aformat=channel_layouts=2.1", "-c:a", "ac3"])
        #expect(try await run(.ffprobe, layout + ["file:" + clip.path]).contains("2.1"))
        let result = try await convert(clip, .init(format: format))
        #expect(try await run(.ffprobe, layout + ["file:" + result.output.path]).contains("stereo"))
    }

    @Test func stripsSourceMetadata() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = try await makeClip("phone.mov", seconds: 1, extra: [
            "-movflags", "use_metadata_tags", "-metadata", "com.apple.quicktime.location.ISO6709=+37.3349-122.0090/",
            "-metadata", "location=+37.3349-122.0090/", "-metadata", "title=Secret"])
        let tags = ["-v", "error", "-show_entries", "format_tags:stream_tags", "-of", "json"]
        #expect(try await run(.ffprobe, tags + ["file:" + phone.path]).contains("37.3349"))
        for format in OutputFormat.allCases {
            let result = try await convert(phone, .init(format: format))
            let text = try await run(.ffprobe, tags + ["file:" + result.output.path])
            #expect(!text.contains("37.3349") && !text.contains("Secret"), "\(format)")
        }
    }

    @Test func deinterlaces() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("tape.mpg", seconds: 2, extra: [
            "-vf", "interlace", "-c:v", "mpeg2video", "-flags", "+ildct+ilme", "-q:v", "3"], size: "720x576")
        func fields(_ url: URL) async throws -> String {
            let text = try await run(.ffmpeg, ["-hide_banner", "-nostdin", "-i", "file:" + url.path, "-vf", "idet",
                                                "-an", "-f", "null", "-"])
            let line = try #require(text.split(separator: "\n").last { $0.contains("Multi frame detection") })
            return line.split(separator: " ").joined(separator: " ")
        }
        #expect(try await !fields(clip).contains("TFF: 0 BFF: 0"))
        for format in [OutputFormat.mp4, .gif] {
            let result = try await convert(clip, .init(format: format))
            #expect(try await fields(result.output).contains("TFF: 0 BFF: 0 Progressive:"), "\(format)")
        }
    }

    @Test func survivesAResolutionChange() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let wide = try await makeClip("wide.ts", seconds: 1), tall = try await makeClip("tall.ts", seconds: 1, size: "360x640")
        let joined = folder.appending(path: "call.ts")
        try (Data(contentsOf: wide) + Data(contentsOf: tall)).write(to: joined)
        for format in [OutputFormat.gif, .mp4] {
            let result = try await convert(joined, .init(format: format))
            let frames = try await run(.ffprobe, ["-v", "error", "-count_frames", "-select_streams", "v:0",
                "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", "file:" + result.output.path])
            #expect(try #require(Int(frames.trimmingCharacters(in: .whitespacesAndNewlines))) >= (format == .gif ? 28 : 56),
                    "\(format)")
        }
    }

    @Test func gifProgressFollowsTheVideoStream() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("long sound.mp4", seconds: 2, audioSeconds: 20)
        #expect(try await probe(clip).duration == 20)
        let last = OSAllocatedUnfairLock(initialState: 0.0)
        _ = try await Converter.convert(.init(input: clip, settings: .init(format: .gif)), into: folder) { fraction in
            last.withLock { $0 = fraction }
        }
        #expect(last.withLock { $0 } > 0.9)
    }

    @Test func rejectsGarbagePictureFolderAndMissingStreams() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let junk = folder.appending(path: "junk.mp4")
        try Data("not a video".utf8).write(to: junk)
        await #expect(throws: ConversionError.unreadable) { try await convert(junk) }
        await #expect(throws: ConversionError.unreadable) { try await convert(folder) }
        await #expect(throws: ConversionError.unreadable) { try await convert(folder.appending(path: "missing.mov")) }
        let png = folder.appending(path: "p.png")
        _ = try await ChildProcess.run(.ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "color=size=64x64",
            "-frames:v", "1", "-update", "1", png.path], errorLog: folder.appending(path: "gen.log")) { _ in }
        await #expect(throws: ConversionError.stillImage) { try await convert(png) }
        let silent = try await makeClip("silent.mp4", seconds: 1, extra: ["-an"])
        await #expect(throws: ConversionError.noAudio) { try await convert(silent, .init(format: .m4a)) }
        let sound = try await makeClip("sound.m4a", seconds: 1, extra: ["-vn"])
        await #expect(throws: ConversionError.noVideo) { try await convert(sound) }
        #expect(try await convert(sound, .init(format: .m4a)).output.lastPathComponent == "sound-converted.m4a")
    }

    @Test func cancelKillsFFmpegAndRemovesPartialFile() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await makeClip("long.mp4", seconds: 20, size: "1920x1080")
        let (started, continuation) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            try await Converter.convert(.init(input: clip, settings: .init()), into: folder) { _ in
                continuation.yield()
            }
        }
        for await _ in started { break }
        let clock = ContinuousClock(), begin = clock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(clock.now - begin < .seconds(2))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == ["gen.log", "long.mp4"])
    }
}
