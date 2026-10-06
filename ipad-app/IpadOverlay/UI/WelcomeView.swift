import SwiftUI

// First-run onboarding: what the app does and how to pair, with the QR
// scanner one tap away. Shown until the first successful pairing.
struct WelcomeView: View {
    @Bindable var model: AppModel
    @State private var showScanner = false
    @State private var scanError: String?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            welcomeContent
            // There's a canvas worth returning to → allow closing.
            if model.hasPairing || model.status == .connected {
                Button {
                    model.welcomeRequested = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.1), in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(20)
            }
        }
    }

    private var welcomeContent: some View {
        VStack(spacing: 0) {
            Spacer()

            IconBadge(size: 96, symbol: "pencil.and.outline")
                .padding(.bottom, 24)

            Text("Overlay")
                .font(.largeTitle.bold())
            Text("Draw on your Mac's screen with your Apple Pencil —\nover any app, screen share, or recording.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 18) {
                step(1, "desktopcomputer",
                     "Open **iPad Overlay** on your Mac", "It sits in the menu bar")
                step(2, "dot.radiowaves.left.and.right",
                     "Tap your Mac below", "Found automatically nearby — no shared WiFi needed")
                step(3, "pencil.tip",
                     "Draw", "Strokes appear live inside the Mac's overlay rectangle")
            }
            .padding(.vertical, 32)

            if model.status == .connected {
                HStack(spacing: 10) {
                    Circle().fill(.green).frame(width: 9, height: 9)
                    Text("Connected to \(model.lastServiceName ?? "your Mac")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 16)

                Button {
                    model.welcomeRequested = false
                } label: {
                    Label("Start drawing", systemImage: "pencil.tip")
                        .font(.headline)
                        .frame(maxWidth: 320)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else if model.discovered.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for Macs nearby…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 20)
            } else {
                VStack(spacing: 10) {
                    ForEach(model.discovered) { mac in
                        Button {
                            model.welcomeRequested = false
                            model.connect(to: mac)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "laptopcomputer")
                                    .font(.system(size: 20))
                                    .foregroundStyle(Color.accentColor)
                                Text(mac.name)
                                    .font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .frame(width: 380)
                            .background(.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)
            }

            if model.status != .connected {
                HStack(spacing: 14) {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan QR", systemImage: "camera.viewfinder")
                    }
                    .buttonStyle(.bordered)

                    Button("Enter address manually") {
                        model.showPairSheet = true
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            if let scanError {
                Text(scanError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.top, 10)
            }

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(isPresented: $showScanner) {
            ScannerSheet { code in
                showScanner = false
                if model.connect(to: code) {
                    model.welcomeRequested = false
                } else {
                    scanError = "That QR code doesn't look like a Mac address."
                }
            }
        }
    }

    private func step(_ n: Int, _ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(.init("\(n). \(title)"))
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 380, alignment: .leading)
    }
}

// Camera scanner with a cancel button and framing overlay.
struct ScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onCode: (String) -> Void

    var body: some View {
        ZStack {
            QRScannerView(onCode: onCode)
                .ignoresSafeArea()

            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(.white.opacity(0.9), lineWidth: 2.5)
                .frame(width: 260, height: 260)
                .allowsHitTesting(false)

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .background(.black.opacity(0.5), in: Circle())
                            .foregroundStyle(.white)
                    }
                    Spacer()
                }
                .padding(20)
                Spacer()
                Text("Point at the QR code on your Mac")
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(.bottom, 40)
            }
        }
    }
}

// Shared branding badge — same gradient + glyph as the app icon.
struct IconBadge: View {
    let size: CGFloat
    let symbol: String

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(red: 0.03, green: 0.50, blue: 1.00),
                         Color(red: 0.36, green: 0.17, blue: 0.93)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(.white)
            )
            .shadow(color: .black.opacity(0.35), radius: size * 0.1, y: size * 0.04)
    }
}
