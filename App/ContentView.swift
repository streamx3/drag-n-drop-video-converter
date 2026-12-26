import SwiftUI

struct ContentView: View {
    @Bindable var model: ConverterModel
    @State private var isTargeted = false
    @State private var isDraggingOut = false
    @AppStorage(OutputSettings.formatKey) private var format = OutputFormat.mp4
    @AppStorage(OutputSettings.codecKey) private var codec = VideoCodec.h264
    @AppStorage(OutputSettings.qualityKey) private var quality = Quality.balanced
    @AppStorage(OutputSettings.maxSizeKey) private var maxSize = MaxSize.original
    @AppStorage("floatOnTop") private var floatsOnTop = false

    private var batch: Batch { model.batch }
    /// A drag of our own result tile must not look like an incoming drop.
    private var isHovering: Bool { isTargeted && !isDraggingOut }

    var body: some View {
        VStack(spacing: 8) {
            stateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) { if batch.phase != .working { pinButton } }
            if batch.phase != .working { formatBar }
        }
        .padding(12)
        .background(Color.accentColor.opacity(isHovering ? 0.18 : 0))
        .background {
            // Refuses every drag while our own tile is being dragged.
            FileDropTarget(isEnabled: !isDraggingOut, promiseRoot: model.promiseRoot, cancelCount: model.cancelCount,
                           onTargeted: { isTargeted = $0 }, onFiles: { model.add($0) })
        }
        .ignoresSafeArea()                      // draw under the hidden title bar (32 pt)
        .frame(width: 260, height: 228)         // 228 + 32 = a 260 x 260 window
    }

    @ViewBuilder private var stateView: some View {
        if isHovering {
            message("arrow.down.doc.fill", batch.phase == .working ? "Release to add" : "Release to convert")
        } else {
            switch batch.phase {
            case .idle: idleView
            case .working: workingView
            case .finished: if batch.outputs.isEmpty { failedView } else { resultView }
            }
        }
    }

    private func message(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40, weight: .light))
            Text(title).font(.headline)
        }
    }

    private var idleView: some View {
        message("arrow.down.doc", "Drag and drop a video")
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Choose Files") { model.chooseFiles() }
    }

    /// Nothing but the ring, over the whole window. The percentage sits exactly in its center.
    private var workingView: some View {
        ZStack {
            ProgressRing(fraction: batch.fraction)
            Group {
                if let fraction = batch.fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .contentTransition(.numericText(value: fraction))
                        .animation(.smooth, value: fraction)
                } else {
                    Text("Starting…").font(.title3)
                }
            }
            .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit()
            .accessibilityLabel("Converting " + (batch.current?.input.lastPathComponent ?? ""))
            .accessibilityValue(batch.fraction.map { "\(Int($0 * 100)) percent" } ?? "Starting")
            Text(workingCaption).font(.callout.weight(.medium)).foregroundStyle(.secondary).offset(y: -44)
            Button("Cancel") { model.cancelOrClear() }
                .keyboardShortcut(.cancelAction).controlSize(.small).offset(y: 50)
        }
        .padding(8)
        .help(batch.current?.input.lastPathComponent ?? "")
    }

    /// A big file can stay at 99% for a while, when ffmpeg moves its index to the front.
    private var workingCaption: String {
        if let fraction = batch.fraction, fraction >= 0.99 { return "Finishing…" }
        return batch.total > 1 ? "\(batch.completed + 1) of \(batch.total)" : ""
    }

    private var resultView: some View {
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: batch.outputs[0].path))
                    .resizable().frame(width: 72, height: 72)
                Text(batch.outputs.count == 1 ? batch.outputs[0].lastPathComponent
                                              : "\(batch.outputs.count) files")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Text(batch.outputs.count == 1 ? "Drag it out" : "Drag them out")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .overlay {
                FileDragSource(files: batch.outputs, onClick: { model.revealOutputs() },
                               onDragging: { isDraggingOut = $0 })
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Converted: " + batch.outputs.map(\.lastPathComponent).joined(separator: ", "))
            .accessibilityAction(named: "Reveal in Finder") { model.revealOutputs() }
            .accessibilityAction(named: "Play Preview") { model.togglePreview() }
            if !batch.problems.isEmpty {
                Label(problemLine, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
                    .help(problemDetails)
            }
        }
    }

    /// Level with the window's own buttons, across from them. The same switch as Window > Float on Top.
    private var pinButton: some View {
        Button { floatsOnTop.toggle() } label: {
            Image(systemName: floatsOnTop ? "pin.fill" : "pin").font(.system(size: 15))
                .foregroundStyle(floatsOnTop ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: 7, y: -8.5)
        .help("Float on Top")
        .accessibilityLabel("Float on Top")
        .accessibilityValue(floatsOnTop ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private var failedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 32)).foregroundStyle(.orange)
            Text(batch.problems.count == 1 ? batch.problems[0].name : "\(batch.problems.count) files failed")
                .font(.headline).lineLimit(1).truncationMode(.middle)
            Text(batch.problems.first?.message ?? "")
                .font(.callout).multilineTextAlignment(.center).lineLimit(3)
        }
        .help(problemDetails)
        .accessibilityElement(children: .combine)
    }

    private var problemLine: String {
        batch.problems.count == 1 ? "\(batch.problems[0].name): \(batch.problems[0].message)"
                                  : "\(batch.problems.count) files had problems"
    }
    private var problemDetails: String {
        batch.problems.map { "\($0.name): \($0.message)" + ($0.detail.isEmpty ? "" : "\n\($0.detail)") }
            .joined(separator: "\n")
    }

    /// Shows what a drop will produce, and is the settings button: the whole capsule is clickable.
    private var formatBar: some View {
        let summary = OutputSettings(format: format, codec: codec, quality: quality, maxSize: maxSize).summary
        return Button { model.toggleSettings() } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.right")
                Text(summary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "gearshape")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Settings")
        .accessibilityLabel("Settings")
        .accessibilityValue("Converts to " + summary)
        .popover(isPresented: $model.showSettings, arrowEdge: .bottom) { SettingsView() }
    }
}

struct SettingsView: View {
    @AppStorage(OutputSettings.formatKey) private var format = OutputFormat.mp4
    @AppStorage(OutputSettings.codecKey) private var codec = VideoCodec.h264
    @AppStorage(OutputSettings.qualityKey) private var quality = Quality.balanced
    @AppStorage(OutputSettings.maxSizeKey) private var maxSize = MaxSize.original

    private var note: String {
        if format == .gif { return "GIFs have no sound and get large." }
        if format == .mkv { return "QuickTime can’t open MKV files. VLC and most other players can." }
        if format == .webm { return "Made for web pages. QuickTime can’t open WebM files." }
        if OutputSettings(format: format, codec: codec).videoCodec == .av1 {
            return "QuickTime plays AV1 only on Macs with an M3 chip or later."
        }
        return "Used for the next files you drop."
    }

    var body: some View {
        Form {
            Picker("Format", selection: $format) {
                ForEach(OutputFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if let used = OutputSettings(format: format, codec: codec).videoCodec {
                Picker("Codec", selection: Binding { used } set: { codec = $0 }) {
                    ForEach(format.codecs, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Picker("Quality", selection: $quality) {
                ForEach(Quality.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Max size", selection: $maxSize) {
                ForEach(MaxSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(format == .m4a)
            Text(note)
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 300)
    }
}
