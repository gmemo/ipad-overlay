import SwiftUI

struct ContentView: View {
    @State private var model = AppModel()
    @State private var controller = CanvasController()

    // Never paired and not connected → onboarding takes the whole screen.
    // Also revisitable from About.
    private var showWelcome: Bool {
        (!model.hasPairing && model.status != .connected) || model.welcomeRequested
    }

    var body: some View {
        ZStack {
            Color(white: 0.067).ignoresSafeArea()

            if showWelcome {
                WelcomeView(model: model)
            } else {
                canvasLayer

                VStack {
                    HStack {
                        StatusPill(status: model.status, transport: model.transport)
                        Spacer()
                        controlBar
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    if model.status != .connected {
                        reconnectBanner
                            .padding(.top, 18)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                }
                .animation(.snappy, value: model.status)

                // Call controls live in their own corner, clear of the tool
                // picker (bottom center) and the control bar (top right).
                if model.status == .connected {
                    VStack(alignment: .trailing, spacing: 14) {
                        if model.showCallControls {
                            CallControlsPanel(model: model)
                                .transition(.scale(scale: 0.9, anchor: .bottomTrailing)
                                    .combined(with: .opacity))
                        }
                        callControlsButton
                    }
                    // Corner metrics measured off the collapsed PencilKit
                    // palette (~80pt circle, ~20/22pt margins), so both corner
                    // buttons sit at the same level. The home-indicator safe
                    // area is ignored so the padding is the real edge gap.
                    .padding(.trailing, 20)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottomTrailing)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .animation(.snappy, value: model.showCallControls)
                }
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .bottom)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showPairSheet) {
            PairSheet(model: model)
        }
        .sheet(isPresented: $model.showAbout) {
            AboutView(model: model)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    private var canvasLayer: some View {
        GeometryReader { geo in
            let rect = Self.activeRect(in: geo.size, aspect: model.overlayAspect)

            PencilCanvas(model: model,
                         controller: controller,
                         pencilOnly: model.pencilOnly,
                         laserActive: model.laserActive)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)

            if model.overlayAspect != nil {
                Rectangle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                    .foregroundStyle(.white.opacity(0.22))
                    .frame(width: rect.width + 6, height: rect.height + 6)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }

    private var reconnectBanner: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
            VStack(alignment: .leading, spacing: 1) {
                Text("Reconnecting to your Mac…")
                    .font(.subheadline.weight(.medium))
                Text("Is iPad Overlay still running on the Mac?")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Pair") {
                model.showPairSheet = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassCapsule()
    }

    private var controlBar: some View {
        HStack(spacing: 4) {
            barButton("arrow.uturn.backward") { controller.undo() }
            barButton("arrow.uturn.forward") { controller.redo() }
            barButton("trash") { controller.clear() }

            Divider().frame(height: 20)

            laserButton

            Divider().frame(height: 20)

            // Remote control of the Mac overlay: lock/unlock + board mode.
            barButton(model.macEditMode == false ? "lock.fill" : "lock.open",
                      active: model.macEditMode == false) {
                model.toggleMacLock()
            }
            .disabled(model.status != .connected)

            boardMenu
                .disabled(model.status != .connected)

            Divider().frame(height: 20)

            barButton(model.pencilOnly ? "hand.raised.slash" : "hand.raised",
                      active: model.pencilOnly) {
                model.pencilOnly.toggle()
            }
            barButton("qrcode.viewfinder") { model.showPairSheet = true }
            barButton("info.circle") { model.showAbout = true }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassCapsule()
    }

    // Floating call-controls toggle. The green dot mirrors the detected call
    // app; the red badge warns that the mic is killed system-wide.
    private var callControlsButton: some View {
        Button {
            model.showCallControls.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                // A visible fill even when idle — pure glass disappears over
                // the black canvas and only the glyph reads, looking tiny.
                Image(systemName: "av.remote")
                    .font(.system(size: 40, weight: .semibold))
                    .frame(width: 82, height: 82)
                    .foregroundStyle(model.showCallControls ? Color.black : Color.white)
                    .background(model.showCallControls ? AnyShapeStyle(Color.white.opacity(0.92))
                                                       : AnyShapeStyle(Color.white.opacity(0.14)),
                                in: Circle())
                if model.micMuted || model.appMicMuted == true {
                    badge(.red, symbol: "mic.slash.fill")
                } else if model.callApp != nil {
                    badge(.green)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
    }

    private func badge(_ color: Color, symbol: String? = nil) -> some View {
        ZStack {
            Circle().fill(color).frame(width: symbol == nil ? 16 : 24,
                                       height: symbol == nil ? 16 : 24)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .offset(x: 2, y: -2)
    }

    private var boardMenu: some View {
        Menu {
            Picker("Board", selection: Binding(
                get: { model.macBoard },
                set: { model.setMacBoard($0) })) {
                Label("Transparent", systemImage: "square.dashed").tag("transparent")
                Label("Whiteboard", systemImage: "rectangle.fill").tag("white")
                Label("Blackboard", systemImage: "rectangle").tag("black")
            }
        } label: {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(model.macBoard == "transparent" ? Color.white : Color.black)
                .background(model.macBoard == "transparent" ? .clear : Color.white.opacity(0.9),
                            in: Circle())
                .contentShape(Circle())
        }
    }

    private var laserButton: some View {
        Button {
            model.laserActive.toggle()
        } label: {
            Image(systemName: "rays")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(model.laserActive ? Color.white : Color.white.opacity(0.9))
                .background(model.laserActive ? Color.red : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func barButton(_ symbol: String, active: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(active ? Color.black : Color.white)
                .background(active ? Color.white.opacity(0.9) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    // Largest rect matching the Mac overlay's aspect ratio; full area until
    // the first overlay_rect arrives.
    static func activeRect(in size: CGSize, aspect: CGSize?) -> CGRect {
        guard let aspect, aspect.width > 0, aspect.height > 0,
              size.width > 8, size.height > 8 else {
            return CGRect(origin: .zero, size: size)
        }
        let insetW = size.width * 0.96
        let insetH = size.height * 0.96
        let ratio = aspect.width / aspect.height
        var w = insetW
        var h = w / ratio
        if h > insetH {
            h = insetH
            w = h * ratio
        }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2,
                      width: w, height: h)
    }
}

struct StatusPill: View {
    let status: Connection.Status
    var transport: String? = nil

    private var color: Color {
        switch status {
        case .connected: .green
        case .connecting: .yellow
        case .disconnected: .secondary
        }
    }

    private var label: String {
        if status == .connected, let transport {
            return "connected · \(transport)"
        }
        return status.rawValue
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassCapsule()
    }
}

// Liquid Glass on iPadOS 26+, material capsule before that.
extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect()
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
    }

    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(in: Circle())
        } else {
            self.background(.ultraThinMaterial, in: Circle())
        }
    }
}
