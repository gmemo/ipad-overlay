import AppKit

// The transparent overlay rectangle. Borderless windows refuse key status by
// default; edit mode needs it for drag/resize, hence the override.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init() {
        let screen = NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(1280, screen.width * 0.6)
        let h = w * 9 / 16
        let rect = NSRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)

        super.init(contentRect: rect,
                   styleMask: [.borderless, .resizable],
                   backing: .buffered,
                   defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        contentMinSize = NSSize(width: 240, height: 160)
        // Default sharingType (.readOnly) keeps the overlay visible to screen
        // capture — required so Zoom/Meet/OBS pick up the strokes.
    }

    func apply(editMode: Bool) {
        ignoresMouseEvents = !editMode
        isMovableByWindowBackground = editMode
        if editMode {
            styleMask.insert(.resizable)
            makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            styleMask.remove(.resizable)
        }
    }
}
