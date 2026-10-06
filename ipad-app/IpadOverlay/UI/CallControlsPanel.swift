import SwiftUI

// Floating call-controls palette (Stream Deck-style), toggled from the control
// bar. App-aware actions (mic/cam/raise hand) act on whichever call app the
// Mac detects; the mic falls back to the system-level CoreAudio mute when no
// call app is running. Volume and mutes reflect the Mac's real state, pushed
// via media_state.
struct CallControlsPanel: View {
    var model: AppModel

    private var hasCallApp: Bool { model.callApp != nil }

    // In a call the tile mirrors the app's own mute state (nil = unknown →
    // neutral); outside a call it mirrors the system mic mute.
    private var micTileMuted: Bool? {
        hasCallApp ? model.appMicMuted : model.micMuted
    }

    var body: some View {
        VStack(spacing: 16) {
            header

            HStack(spacing: 10) {
                tile("Mic",
                     symbol: micTileMuted == true ? "mic.slash.fill" : "mic.fill",
                     engaged: micTileMuted == true) {
                    model.sendMediaAction("mic")
                }
                tile("Camera",
                     symbol: model.camOn == false ? "video.slash.fill" : "video.fill",
                     engaged: model.camOn == false,
                     disabled: !hasCallApp) {
                    model.sendMediaAction("cam")
                }
                tile("Hand", symbol: "hand.raised.fill", disabled: !hasCallApp) {
                    model.sendMediaAction("hand")
                }
            }

            // Redundant while no call app is running — the Mic tile is the
            // system switch then.
            if hasCallApp {
                killSwitch
            }

            volumeRow

            if !model.macAXTrusted {
                axHint
            }
        }
        .padding(18)
        .frame(width: 296)
        .glassPanel()
        .animation(.snappy, value: model.micMuted)
        .animation(.snappy, value: model.appMicMuted)
        .animation(.snappy, value: model.callApp)
        .animation(.snappy, value: model.camOn)
        .animation(.snappy, value: model.macAXTrusted)
    }

    private var header: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(hasCallApp ? Color.green : Color.white.opacity(0.3))
                .frame(width: 7, height: 7)
            Text(model.callApp.map { "In a \($0) call" } ?? "No active call — system controls")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func tile(_ title: String, symbol: String, engaged: Bool = false,
                      disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 54, height: 54)
                    .foregroundStyle(engaged ? Color.white : Color.white.opacity(disabled ? 0.28 : 0.92))
                    .background(engaged ? AnyShapeStyle(Color.red)
                                        : AnyShapeStyle(Color.white.opacity(0.09)),
                                in: Circle())
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(disabled ? Color.white.opacity(0.28) : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var killSwitch: some View {
        Button {
            model.sendMediaAction("mic_system")
        } label: {
            HStack(spacing: 9) {
                Image(systemName: model.micMuted ? "mic.slash.fill" : "mic.slash")
                    .font(.system(size: 14, weight: .medium))
                Text(model.micMuted ? "Mic killed system-wide" : "Kill mic system-wide")
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 0)
                if model.micMuted {
                    Text("ON")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.25), in: Capsule())
                }
            }
            .foregroundStyle(model.micMuted ? Color.white : Color.white.opacity(0.85))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(model.micMuted ? AnyShapeStyle(Color.red)
                                       : AnyShapeStyle(Color.white.opacity(0.09)),
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // Volume steps in system ticks (like the Touch Bar / keyboard keys) — the
    // only mechanism Bluetooth absolute-volume outputs honor. The bar mirrors
    // the Mac's reported level.
    private var volumeRow: some View {
        HStack(spacing: 10) {
            roundButton(model.mediaOutMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        engaged: model.mediaOutMuted) {
                model.sendMediaAction("out_mute")
            }
            roundButton("minus") {
                model.sendMediaAction("vol_down")
            }
            volumeBar
            roundButton("plus") {
                model.sendMediaAction("vol_up")
            }
        }
    }

    // Tap or drag anywhere on the bar to set an absolute level; the value is
    // sent on release (Bluetooth outputs are walked there tick by tick, so
    // streaming intermediate targets would fight itself). −/+ still step.
    private var volumeBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(Color.white.opacity(model.mediaOutMuted ? 0.35 : 0.85))
                    .frame(width: max(6, geo.size.width * model.mediaVolume))
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        model.volumeDragging = true
                        model.mediaVolume = Self.level(at: value.location.x, width: geo.size.width)
                    }
                    .onEnded { value in
                        model.volumeDragging = false
                        model.setMacVolume(Self.level(at: value.location.x, width: geo.size.width))
                    }
            )
        }
        .frame(height: 34)
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: model.mediaVolume)
        .animation(.snappy, value: model.mediaOutMuted)
    }

    private static func level(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1))
    }

    private func roundButton(_ symbol: String, engaged: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(engaged ? Color.black : Color.white.opacity(0.9))
                .background(engaged ? AnyShapeStyle(Color.white.opacity(0.9))
                                    : AnyShapeStyle(Color.white.opacity(0.09)),
                            in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var axHint: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.yellow)
            Text("To control calls and Bluetooth volume, allow Accessibility for iPad Overlay on your Mac (System Settings → Privacy & Security).")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Liquid Glass on iPadOS 26+, material card before that.
extension View {
    @ViewBuilder
    func glassPanel() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        } else {
            self.background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }
}
