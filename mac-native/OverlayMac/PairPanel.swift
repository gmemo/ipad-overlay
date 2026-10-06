import AppKit
import CoreImage
import SwiftUI

// Welcome / pairing window: branding, live QR, step-by-step instructions,
// connection status and shortcut reference. Observes AppState directly, so
// the status row updates live when an iPad connects.
struct WelcomeView: View {
    let state: AppState

    var body: some View {
        VStack(spacing: 18) {
            IconBadge(size: 64, symbol: "pencil.and.outline")
                .padding(.top, 4)

            VStack(spacing: 4) {
                Text("iPad Overlay")
                    .font(.title2.bold())
                Text("Draw on this screen from your iPad")
                    .foregroundStyle(.secondary)
            }

            if let error = state.serverError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 20)
            } else {
                qrSection
                steps
            }

            Divider()

            statusRow

            HStack(spacing: 14) {
                shortcut("⌘⇧E", "Edit / Draw")
                shortcut("⌘⇧K", "Clear")
                shortcut("⌘⇧Z", "Undo")
            }
            .padding(.bottom, 4)
        }
        .padding(24)
        .frame(width: 360)
    }

    private var qrSection: some View {
        VStack(spacing: 10) {
            if let qr = Self.qrImage(for: state.serverURL) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 190, height: 190)
                    .padding(10)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 8) {
                Text(state.serverURL)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.serverURL, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy address")
            }
            Text("QR is the fallback — nearby discovery needs no scan")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "iphone.gen3", "Open **Overlay** on your iPad")
            step(2, "dot.radiowaves.left.and.right",
                 "Tap **\(state.serviceName)** under Nearby — no shared WiFi needed")
            step(3, "pencil.tip", "Draw — it appears inside the overlay rectangle")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private func step(_ n: Int, _ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(n)")
                .font(.footnote.bold())
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            Text(.init(text))
                .font(.callout)
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.clientCount > 0 ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(state.clientCount > 0
                 ? (state.clientCount == 1 ? "iPad connected" : "\(state.clientCount) iPads connected")
                 : "Waiting for your iPad…")
                .font(.callout)
            if state.clientCount == 0 {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 2)
            }
        }
    }

    private func shortcut(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func qrImage(for string: String) -> NSImage? {
        guard !string.isEmpty,
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// Shared branding badge (gradient + glyph), same look as the app icon.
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
            .shadow(color: .black.opacity(0.25), radius: size * 0.08, y: size * 0.04)
    }
}
