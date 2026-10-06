import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

enum BoardMode: String, CaseIterable {
    case transparent, white, black

    var label: String {
        switch self {
        case .transparent: "Transparent"
        case .white: "Whiteboard"
        case .black: "Blackboard"
        }
    }
}

@MainActor
@Observable
final class AppState {
    var editMode = true
    var boardMode: BoardMode = .transparent
    var clientCount = 0
    var serverURL = ""
    var serverError: String?

    var serviceName: String { server.serviceName }

    @ObservationIgnored private var window: OverlayWindow?
    @ObservationIgnored private var canvas: OverlayCanvasView?
    @ObservationIgnored private let server = OverlayServer()
    @ObservationIgnored private let hotkeys = HotKeys()
    @ObservationIgnored private var welcomeWindow: NSWindow?
    @ObservationIgnored private let audio = SystemAudio()
    @ObservationIgnored private let callControl = CallControl()
    @ObservationIgnored private var detectedCall: CallControl.Detected?
    @ObservationIgnored private var mediaTimer: Timer?
    @ObservationIgnored private var lastMedia: Data?
    @ObservationIgnored private static let mediaEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    func start() {
        let window = OverlayWindow()
        let canvas = OverlayCanvasView(frame: window.contentLayoutRect)
        window.contentView = canvas
        self.window = window
        self.canvas = canvas

        server.onMessage = { [weak self] msg in
            Task { @MainActor in self?.route(msg) }
        }
        server.onClientCountChanged = { [weak self] n in
            Task { @MainActor in self?.clientCount = n }
        }
        server.onClientConnected = { [weak self] client in
            Task { @MainActor in
                guard let self, let w = self.window else { return }
                self.server.send(.overlayRect(width: w.frame.width,
                                              height: w.frame.height), to: client)
                self.server.send(.state(edit: self.editMode,
                                        board: self.boardMode.rawValue), to: client)
                self.detectedCall = self.callControl.detect(micActive: self.audio.inputRunning)
                self.server.send(self.mediaMessage, to: client)
            }
        }
        do {
            try server.start()
            serverURL = server.lanURL
        } catch {
            serverError = "Port 8787 busy — quit the Electron app and relaunch."
            print("[server] failed to start: \(error)")
        }

        // ⌘⇧E toggle, ⌘⇧K clear, ⌘⇧Z undo — same bindings as the Electron app.
        hotkeys.register(keyCode: kVK_ANSI_E, modifiers: cmdKey | shiftKey) { [weak self] in
            Task { @MainActor in self?.toggleMode() }
        }
        hotkeys.register(keyCode: kVK_ANSI_K, modifiers: cmdKey | shiftKey) { [weak self] in
            Task { @MainActor in self?.clear() }
        }
        hotkeys.register(keyCode: kVK_ANSI_Z, modifiers: cmdKey | shiftKey) { [weak self] in
            Task { @MainActor in self?.undo() }
        }

        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didMoveNotification, object: window,
                           queue: .main) { [weak self] _ in
            Task { @MainActor in self?.broadcastBounds() }
        }
        center.addObserver(forName: NSWindow.didResizeNotification, object: window,
                           queue: .main) { [weak self] _ in
            Task { @MainActor in self?.broadcastBounds() }
        }

        window.orderFrontRegardless()
        applyMode()

        // Media/call state: CoreAudio pushes changes; call-app detection polls
        // while iPads are connected (plus workspace launch/activate events).
        audio.onChange = { [weak self] in
            Task { @MainActor in self?.broadcastMediaIfChanged() }
        }
        mediaTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshMediaState() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshMediaState() }
            }
        }

        // Welcome shows on every launch (also reachable from the menu bar).
        showWelcome()
    }

    func toggleMode() {
        setEditMode(!editMode)
    }

    func setEditMode(_ edit: Bool) {
        editMode = edit
        applyMode()
        broadcastState()
    }

    func setBoard(_ mode: BoardMode) {
        boardMode = mode
        canvas?.boardMode = mode
        broadcastState()
    }

    func clear() {
        canvas?.handle(.clear)
    }

    func undo() {
        canvas?.handle(.undo)
    }

    // Messages from iPads: remote control is handled here, ink goes to the canvas.
    private func route(_ msg: WireMessage) {
        switch msg {
        case .setEdit(let edit):
            setEditMode(edit)
        case .board(let mode):
            if let board = BoardMode(rawValue: mode) {
                setBoard(board)
            }
        case .mediaAction(let action):
            handleMediaAction(action)
        case .setVolume(let volume):
            audio.setOutputVolume(Float(volume))
            broadcastMediaIfChanged()
        default:
            canvas?.handle(msg)
        }
    }

    // MARK: - Media / call controls

    private func handleMediaAction(_ action: String) {
        switch action {
        case "mic_system":
            audio.toggleMicMute()
        case "out_mute":
            audio.toggleOutputMute()
        case "vol_up", "vol_down":
            audio.stepVolume(up: action == "vol_up")
        case "mic", "cam", "hand":
            guard let callAction = CallAction(rawValue: action) else { return }
            detectedCall = callControl.detect(micActive: audio.inputRunning)
            if let detected = detectedCall {
                callControl.perform(callAction, on: detected)
            } else if !callControl.axTrusted {
                // Meet can't even be detected without Accessibility — treat the
                // tap as intent and raise the system prompt.
                callControl.requestAX()
            } else if callAction == .mic {
                audio.toggleMicMute()
            }
        default:
            break
        }
        broadcastMediaIfChanged()
        // Media-key fallbacks land async (Bluetooth roundtrip) — sweep again.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            self?.broadcastMediaIfChanged()
        }
    }

    private func refreshMediaState() {
        guard clientCount > 0 else { return }
        detectedCall = callControl.detect(micActive: audio.inputRunning)
        broadcastMediaIfChanged()
    }

    private var mediaMessage: WireMessage {
        .mediaState(volume: Double(audio.outputVolume),
                    outMuted: audio.outputMuted,
                    micMuted: audio.micMuted,
                    app: detectedCall?.app.label,
                    ax: callControl.axTrusted,
                    cam: detectedCall == nil ? nil : CallControl.cameraRunning(),
                    appMic: detectedCall.flatMap { callControl.appMicMuted(for: $0) })
    }

    private func broadcastMediaIfChanged() {
        let msg = mediaMessage
        // Encoding is the dedup snapshot (sorted keys → deterministic).
        guard let data = try? Self.mediaEncoder.encode(msg) else { return }
        if let last = lastMedia, last == data { return }
        lastMedia = data
        server.broadcast(msg)
    }

    private func broadcastState() {
        server.broadcast(.state(edit: editMode, board: boardMode.rawValue))
    }

    private func applyMode() {
        window?.apply(editMode: editMode)
        canvas?.editMode = editMode
    }

    private func broadcastBounds() {
        guard let window else { return }
        server.broadcast(.overlayRect(width: window.frame.width,
                                      height: window.frame.height))
    }

    // MARK: - Welcome / pairing window

    func showWelcome() {
        if welcomeWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 620),
                             styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "iPad Overlay"
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            // One level above the overlay window — otherwise the (click-eating,
            // transparent) overlay in edit mode sits on top of this window.
            w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            w.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: WelcomeView(state: self))
            w.contentView = hosting
            w.setContentSize(hosting.fittingSize)
            welcomeWindow = w
        }
        guard let w = welcomeWindow else { return }
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
