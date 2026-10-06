import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        state.start()
    }
}

@main
struct OverlayMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            let state = delegate.state
            Button(state.editMode ? "🔒 Lock (Draw Mode)" : "✏️ Unlock (Edit Mode)") {
                state.toggleMode()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])

            Divider()

            Picker("Board", selection: Binding(
                get: { state.boardMode },
                set: { state.setBoard($0) })) {
                ForEach(BoardMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Divider()

            Button("Clear All") { state.clear() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Undo Last Stroke") { state.undo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])

            Divider()

            Button("Pairing & Help…") { state.showWelcome() }
            Button("Copy Connection URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(state.serverURL, forType: .string)
            }
            Text(state.clientCount == 1 ? "1 iPad connected"
                 : "\(state.clientCount) iPads connected")

            Divider()

            Button("Quit iPad Overlay") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: delegate.state.editMode ? "pencil.tip.crop.circle" : "lock.fill")
        }
    }
}
