import SwiftUI

/// FFmpeg is linked into this program. The app starts a second copy of itself to run it: see `Tool`.
@main
enum Main {
    static func main() {
        if CommandLine.arguments.count > 1, let tool = Tool(rawValue: CommandLine.arguments[1]) { exit(tool.main()) }
        DragConvertApp.main()
    }
}

struct DragConvertApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Drag'n'Drop Video Converter", id: "main") {
            ContentView(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.model.showSettings.toggle() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("Open…") { delegate.model.chooseFiles() }
                    .keyboardShortcut("o")
                // Static titles, always enabled: both actions do nothing when there is nothing to do.
                Button("Reveal Results in Finder") { delegate.model.revealOutputs() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Cancel or Clear") { delegate.model.cancelOrClear() }
                    .keyboardShortcut(".")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ConverterModel()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A conversion outlives a dead parent, so kill it on the way out.
    func applicationWillTerminate(_ notification: Notification) {
        if model.batch.phase == .working { model.cancelOrClear() }
    }
}
