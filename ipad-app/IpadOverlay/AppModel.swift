import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    var pencilOnly: Bool
    var laserActive = false
    var status: Connection.Status = .disconnected
    var transport: String? // "P2P" / "Wi-Fi" while connected
    var overlayAspect: CGSize?
    var showPairSheet = false
    var showAbout = false
    // Welcome shows on every launch; dismissing it (or pairing) clears this.
    var welcomeRequested = true
    var discovered: [DiscoveredMac] = []

    // Mirrored Mac overlay state (from `state` messages; nil until first push).
    var macEditMode: Bool?
    var macBoard = "transparent"

    // Mirrored Mac media/call state (from `media_state` messages).
    var showCallControls = false
    var hasMediaState = false
    var mediaVolume = 0.5
    var mediaOutMuted = false
    var micMuted = false
    var callApp: String?         // "Zoom" | "Teams" | "Meet" | nil
    var camOn: Bool?             // camera capturing (nil while no call app)
    var appMicMuted: Bool?       // call app's own mic state (nil = unknown)
    var macAXTrusted = true      // optimistic until the first push
    var volumeDragging = false   // suppress the volume echo mid-drag

    @ObservationIgnored private let connection = Connection()
    @ObservationIgnored private let discovery = Discovery()
    private static let urlKey = "overlay.wsURL"
    private static let serviceKey = "overlay.lastService"

    var savedURLString: String? {
        UserDefaults.standard.string(forKey: Self.urlKey)
    }

    var lastServiceName: String? {
        UserDefaults.standard.string(forKey: Self.serviceKey)
    }

    // Paired before, by either mechanism — drives the welcome screen.
    var hasPairing: Bool {
        savedURLString != nil || lastServiceName != nil
    }

    init() {
        #if targetEnvironment(simulator)
        pencilOnly = false
        #else
        pencilOnly = true
        #endif

        connection.onStatus = { [weak self] s, transport in
            Task { @MainActor in
                self?.status = s
                self?.transport = s == .connected ? transport : nil
            }
        }
        connection.onMessage = { [weak self] msg in
            Task { @MainActor in self?.handle(msg) }
        }
        discovery.onUpdate = { [weak self] macs in
            Task { @MainActor in
                self?.discovered = macs
                self?.autoConnectIfNeeded()
            }
        }
        discovery.start()

        // Startup preference: a remembered Mac (Bonjour) wins; the saved
        // ws:// URL is the immediate path otherwise, and the fallback if the
        // remembered Mac doesn't show up quickly.
        if lastServiceName == nil, let s = savedURLString, let url = URL(string: s) {
            connection.connect(to: url)
        } else if lastServiceName != nil, savedURLString != nil {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, self.status == .disconnected,
                      let s = self.savedURLString, let url = URL(string: s) else { return }
                self.connection.connect(to: url)
            }
        }
    }

    // MARK: - Connecting

    // Manual ws:// or QR pairing. A manual choice replaces the remembered Mac.
    @discardableResult
    func connect(to raw: String) -> Bool {
        guard let url = Self.normalizeWSURL(raw) else { return false }
        UserDefaults.standard.set(url.absoluteString, forKey: Self.urlKey)
        UserDefaults.standard.removeObject(forKey: Self.serviceKey)
        connection.connect(to: url)
        return true
    }

    // Discovered-Mac pairing (peer-to-peer capable).
    func connect(to mac: DiscoveredMac) {
        UserDefaults.standard.set(mac.name, forKey: Self.serviceKey)
        connection.connect(toService: mac.name, endpoint: mac.endpoint)
    }

    private func autoConnectIfNeeded() {
        guard status == .disconnected,
              let wanted = lastServiceName,
              let match = discovered.first(where: { $0.name == wanted }) else { return }
        connection.connect(toService: match.name, endpoint: match.endpoint)
    }

    func disconnect() {
        connection.disconnect()
    }

    func send(_ msg: WireMessage) {
        connection.send(msg)
    }

    private func handle(_ msg: WireMessage) {
        switch msg {
        case .overlayRect(let w, let h):
            overlayAspect = CGSize(width: w, height: h)
        case .state(let edit, let board):
            macEditMode = edit
            macBoard = board
        case .mediaState(let volume, let outMuted, let micMuted, let app, let ax, let cam,
                         let appMic):
            hasMediaState = true
            if !volumeDragging { mediaVolume = volume }
            mediaOutMuted = outMuted
            self.micMuted = micMuted
            callApp = app
            macAXTrusted = ax
            camOn = cam
            appMicMuted = appMic
        default:
            break
        }
    }

    // MARK: - Mac remote control

    func toggleMacLock() {
        // "Locked" = draw mode (edit off). Optimistic; the Mac echoes state back.
        let targetEdit = !(macEditMode ?? true)
        macEditMode = targetEdit
        send(.setEdit(edit: targetEdit))
    }

    func setMacBoard(_ mode: String) {
        macBoard = mode
        send(.board(mode: mode))
    }

    // MARK: - Call / media controls

    // "mic" | "cam" | "hand" | "mic_system" | "out_mute" | "vol_up" | "vol_down".
    // The Mac resolves app-aware actions against whichever call app it detects
    // and echoes the resulting media_state back; volume is stepped (not set)
    // because Bluetooth absolute-volume devices ignore absolute writes.
    func sendMediaAction(_ action: String) {
        send(.mediaAction(action: action))
    }

    // Absolute target, sent once on drag release. The Mac reaches it via
    // CoreAudio or by walking media-key ticks (Bluetooth absolute volume),
    // echoing progress back through media_state.
    func setMacVolume(_ volume: Double) {
        mediaVolume = volume
        send(.setVolume(volume: volume))
    }

    // MARK: - Pairing reset

    func forgetPairing() {
        UserDefaults.standard.removeObject(forKey: Self.urlKey)
        UserDefaults.standard.removeObject(forKey: Self.serviceKey)
        disconnect()
    }

    // Accepts ws://host:port, http://host:port (QR contents), or bare host[:port].
    static func normalizeWSURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        if !s.contains("://") { s = "ws://" + s }
        guard var comps = URLComponents(string: s), comps.host != nil else { return nil }
        if comps.port == nil { comps.port = 8787 }
        if comps.path == "/" { comps.path = "" }
        return comps.url
    }
}
