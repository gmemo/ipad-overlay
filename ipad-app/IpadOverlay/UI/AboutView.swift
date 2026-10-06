import SwiftUI

// About & help: app/author info, how-it-works recap, pairing management.
// Author/link placeholders are meant to be filled in by Memo.
struct AboutView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        IconBadge(size: 64, symbol: "pencil.and.outline")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Overlay")
                                .font(.title3.bold())
                            Text("Draw on your Mac's screen with your Apple Pencil")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("Version \(version)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("Author") {
                    Label("Guillermo “Memo” Serrano", systemImage: "person.circle")
                    // TODO(memo): real links — website, GitHub, X, contact email.
                    Label("Website — coming soon", systemImage: "globe")
                        .foregroundStyle(.secondary)
                }

                Section("How it works") {
                    row("desktopcomputer",
                        "The Mac app shows a transparent overlay rectangle — anything you draw here appears inside it, on top of any app.")
                    row("dot.radiowaves.left.and.right",
                        "Connection is direct: same WiFi, or peer-to-peer (AWDL) when there's no shared network. Nothing leaves your devices.")
                    row("rectangle.on.rectangle",
                        "Because the overlay is real screen pixels, screen shares, recordings and projectors capture your strokes too.")
                    Button {
                        dismiss()
                        model.welcomeRequested = true
                    } label: {
                        Label("Show welcome screen", systemImage: "sparkles")
                    }
                }

                Section("Pairing") {
                    if let name = model.lastServiceName {
                        Label(name, systemImage: "laptopcomputer")
                    } else if let url = model.savedURLString {
                        Label(url, systemImage: "link")
                    } else {
                        Text("Not paired")
                            .foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) {
                        model.forgetPairing()
                        dismiss()
                    } label: {
                        Label("Forget this Mac", systemImage: "trash")
                    }
                }

                Section {
                    LabeledContent("License", value: "MIT")
                    LabeledContent("Built with", value: "PencilKit · Network.framework")
                }
                .font(.subheadline)
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text(text)
                .font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}
