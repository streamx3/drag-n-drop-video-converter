import Foundation

nonisolated enum ChildProcess {
    /// Runs one of the linked FFmpeg tools to completion. stderr goes to a file, so only one pipe needs draining.
    /// Cancelling the task SIGKILLs the child and throws CancellationError.
    static func run(_ tool: Tool, _ arguments: [String], errorLog: URL,
                    onLine: (String) async -> Void) async throws -> Int32 {
        FileManager.default.createFile(atPath: errorLog.path, contents: nil)
        let log = try FileHandle(forWritingTo: errorLog)
        defer { try? log.close() }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [tool.rawValue] + arguments
        // Nothing is inherited: Xcode's test runner injects a library into this app through the environment.
        process.environment = ["SVT_LOG": "1"]                    // SVT-AV1 logs its settings unless told: errors only
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = log
        // Do not use Process.waitUntilExit() in async code: it hung here. Use terminationHandler.
        let (exited, continuation) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in continuation.finish() }
        try Task.checkCancellation()
        try process.run()
        let pid = process.processIdentifier
        // Unstructured, so that cancelling us does not end the wait early.
        let exit = Task { for await _ in exited {} }
        try await withTaskCancellationHandler {
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines { await onLine(line) }
            } catch {
                kill(pid, SIGKILL)
                await exit.value
                throw error
            }
            await exit.value
        } onCancel: {
            kill(pid, SIGKILL)
        }
        try Task.checkCancellation()
        return process.terminationStatus
    }
}

nonisolated struct Converted: Sendable {
    var output: URL
    var warning: String?
}

nonisolated enum Converter {
    /// `clip.mov` -> `clip.mp4`; `clip.mp4` -> `clip-converted.mp4`; then `clip 2.mp4`, `clip 3.mp4`.
    static func outputURL(for input: URL, fileExtension ext: String, in folder: URL,
                          exists: (URL) -> Bool) -> URL {
        var stem = input.deletingPathExtension().lastPathComponent
        while stem.hasPrefix(".") { stem.removeFirst() }           // never a hidden result
        while stem.utf8.count > 200 { stem.removeLast() }          // a file name is limited to 255 bytes
        if stem.isEmpty { stem = "video" }
        if input.pathExtension.lowercased() == ext { stem += "-converted" }
        var url = folder.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while exists(url) {
            url = folder.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        return url
    }

    private static func probe(_ file: URL, errorLog: URL) async throws -> MediaInfo {
        var json = ""
        let status = try await ChildProcess.run(.ffprobe, MediaInfo.probeArguments + ["file:" + file.path],
                                                errorLog: errorLog) { json += $0 }
        guard status == 0 else {
            throw ConversionError(stderr: (try? String(contentsOf: errorLog, encoding: .utf8)) ?? "")
        }
        return try JSONDecoder().decode(MediaInfo.self, from: Data(json.utf8))
    }

    /// Makes a copy of a result that Apple's player can open. The caller owns the folder it goes to.
    @concurrent
    static func previewCopy(of file: URL, to copy: URL,
                            onProgress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        let errorLog = copy.appendingPathExtension("log")
        let info = try await probe(file, errorLog: errorLog)
        var parser = ProgressParser(duration: info.duration)
        let arguments = FFmpegArguments.previewCopy(of: file, codec: info.videoCodec, to: copy)
        let status = try await ChildProcess.run(.ffmpeg, arguments, errorLog: errorLog) { line in
            if let fraction = parser.feed(line) { await onProgress(fraction) }
        }
        guard status == 0 else { throw ConversionError.unreadable }
    }

    @concurrent
    static func convert(_ job: Job, into folder: URL,
                        onProgress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> Converted {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let errorLog = folder.appendingPathComponent(".stderr.log")
        defer { try? files.removeItem(at: errorLog) }
        func errorText() -> String { (try? String(contentsOf: errorLog, encoding: .utf8)) ?? "" }

        let info = try await probe(job.input, errorLog: errorLog)
        try ConversionError.check(info, for: job.settings.format)

        // ffmpeg writes to a hidden scratch name. The result gets its real name only when it is complete,
        // so the folder never shows a broken file, and the user's file name never reaches ffmpeg's output argument.
        let partial = folder.appendingPathComponent(".partial." + job.settings.format.fileExtension)
        let palette = folder.appendingPathComponent(".palette.png")
        defer {                                                   // failure and cancel; nothing left after success
            try? files.removeItem(at: palette)
            try? files.removeItem(at: partial)
        }
        let passes = FFmpegArguments.passes(settings: job.settings, isHDR: info.isHDR,
                                            input: job.input, output: partial, palette: palette)

        // The length of what this format writes: a GIF ends with the video stream, whatever the audio does.
        let duration = info.duration(for: job.settings.format)
        var parser = ProgressParser(duration: duration)
        for (index, arguments) in passes.enumerated() {
            // GIF's analysis pass reports no usable progress; only the last pass drives the bar.
            let isLast = index == passes.count - 1
            let status = try await ChildProcess.run(.ffmpeg, arguments, errorLog: errorLog) { line in
                if isLast, let fraction = parser.feed(line) { await onProgress(fraction) }
            }
            // 228 is ffmpeg's exit status for "no space left". Its message is often missing, because the
            // log sits on the same full disk.
            guard status == 0 else {
                throw status == 228 ? ConversionError.diskFull : ConversionError(stderr: errorText())
            }
        }
        // ffmpeg can exit 0 after writing only a header (a file cut right after its index, to M4A).
        // Every real conversion reports a position above zero, even for a single frame.
        let size = (try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, parser.seconds > 0 else { throw ConversionError.unreadable }

        // A damaged input can exit 0 with a short output.
        var warning: String?
        if !errorText().isEmpty, let duration, parser.seconds < duration * 0.95 {
            warning = "The result may be incomplete."
        }
        let output = outputURL(for: job.input, fileExtension: job.settings.format.fileExtension, in: folder) {
            files.fileExists(atPath: $0.path)
        }
        try files.moveItem(at: partial, to: output)
        return Converted(output: output, warning: warning)
    }
}
