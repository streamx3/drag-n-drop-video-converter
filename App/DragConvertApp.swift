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
    @AppStorage("floatOnTop") private var floatsOnTop = false

    var body: some Scene {
        Window("Drag'n'Drop Video Converter", id: "main") {
            ContentView(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowLevel(floatsOnTop ? .floating : .normal)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.model.toggleSettings() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("Open…") { delegate.model.chooseFiles() }
                    .keyboardShortcut("o")
                // Static titles, always enabled: both actions do nothing when there is nothing to do.
                Button("Reveal Results in Finder") { delegate.model.revealOutputs() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                PlayPreviewCommand(model: delegate.model)
                Button("Cancel or Clear") { delegate.model.cancelOrClear() }
                    .keyboardShortcut(".")
            }
            // Named as in VLC and Stickies, so that it is found by typing the name into the menu search (⌘⇧/).
            CommandGroup(before: .windowArrangement) {
                Toggle("Float on Top", isOn: $floatsOnTop)
            }
        }
    }
}

/// A view of its own, so that it follows the model. Its Space is only there to be read: see `AppDelegate`.
private struct PlayPreviewCommand: View {
    var model: ConverterModel

    var body: some View {
        Button("Play Preview") { model.togglePreview() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!model.canPreview)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ConverterModel()

    /// Space plays the results. The menu cannot be trusted with it: SwiftUI updates menu items late, and one that is
    /// still off swallows the key. So it is caught here, and goes to the window first when there is nothing to play:
    /// a button with the keyboard focus or the search field of the Open dialog may want it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            guard event.charactersIgnoringModifiers == " ", let window = event.window,
                  event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) else { return event }
            if window is NSPanel || !model.canPreview {
                window.sendEvent(event)
            } else if !event.isARepeat {
                model.togglePreview()
            }
            return nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A conversion outlives a dead parent, so kill it on the way out.
    func applicationWillTerminate(_ notification: Notification) {
        if model.batch.phase == .working { model.cancelOrClear() }
        model.closePreview()
    }
}
