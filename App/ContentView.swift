import SwiftUI

struct ContentView: View {
    @Bindable var model: ConverterModel
    @State private var isTargeted = false
    @State private var isDraggingOut = false
    @AppStorage(OutputSettings.formatKey) private var format = OutputFormat.h264
    @AppStorage(OutputSettings.qualityKey) private var quality = Quality.balanced
    @AppStorage(OutputSettings.maxSizeKey) private var maxSize = MaxSize.original

    private var batch: Batch { model.batch }
    /// A drag of our own result tile must not look like an incoming drop.
    private var isHovering: Bool { isTargeted && !isDraggingOut }

    var body: some View {
        VStack(spacing: 8) {
            stateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            formatBar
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
        if model.toolsMissing {
            missingView
        } else if isHovering {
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
        message("arrow.down.doc", "Drop a video")
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Choose Files") { model.chooseFiles() }
    }

    private var workingView: some View {
        VStack(spacing: 10) {
            Text(batch.current?.input.lastPathComponent ?? "")
                .font(.headline).lineLimit(1).truncationMode(.middle)
            ProgressView(value: batch.fraction)
                .accessibilityLabel("Converting")
            Text(progressText).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Button("Cancel") { model.cancelOrClear() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private var progressText: String {
        var text = "Converting…"
        if let fraction = batch.fraction { text = fraction >= 0.99 ? "Finishing…" : "\(Int(fraction * 100))%" }
        if batch.total > 1 { text += " · \(batch.completed + 1) of \(batch.total)" }
        return text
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
            if !batch.problems.isEmpty {
                Label(problemLine, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
                    .help(problemDetails)
            }
        }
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

    private var missingView: some View {
        VStack(spacing: 8) {
            Image(systemName: "shippingbox").font(.system(size: 32, weight: .light))
            Text("ffmpeg not found").font(.headline)
            Text("Install it in Terminal:").font(.callout)
            Text("brew install ffmpeg").font(.body.monospaced()).textSelection(.enabled)
            Button("Check Again") { model.checkTools() }
        }
    }

    /// Shows what a drop will produce, and is the settings button: the whole capsule is clickable.
    private var formatBar: some View {
        let summary = OutputSettings(format: format, quality: quality, maxSize: maxSize).summary
        return Button { model.showSettings.toggle() } label: {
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
    @AppStorage(OutputSettings.formatKey) private var format = OutputFormat.h264
    @AppStorage(OutputSettings.qualityKey) private var quality = Quality.balanced
    @AppStorage(OutputSettings.maxSizeKey) private var maxSize = MaxSize.original

    var body: some View {
        Form {
            Picker("Format", selection: $format) {
                ForEach(OutputFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Quality", selection: $quality) {
                ForEach(Quality.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Max size", selection: $maxSize) {
                ForEach(MaxSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(format == .m4a)
            Text(format == .gif ? "GIFs have no sound and get large." : "Used for the next files you drop.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 300)
    }
}
