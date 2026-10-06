import SwiftUI

struct PairSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var showScanner = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                IconBadge(size: 58, symbol: "qrcode.viewfinder")
                    .padding(.top, 10)

                VStack(spacing: 4) {
                    Text("Pair with your Mac")
                        .font(.title3.bold())
                    Text("iPad Overlay on the Mac shows a QR code\nin its pairing window (menu bar → Pairing & Help).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if model.discovered.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for Macs nearby…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(model.discovered) { mac in
                            Button {
                                model.connect(to: mac)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "laptopcomputer")
                                        .foregroundStyle(Color.accentColor)
                                    Text(mac.name)
                                        .font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(.white.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button {
                    showScanner = true
                } label: {
                    Label("Scan QR Code", systemImage: "camera.viewfinder")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                HStack {
                    Rectangle().fill(.quaternary).frame(height: 1)
                    Text("or enter the address")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Rectangle().fill(.quaternary).frame(height: 1)
                }

                HStack(spacing: 10) {
                    TextField("ws://192.168.1.20:8787", text: $urlText)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { attempt() }
                    Button("Connect") { attempt() }
                        .buttonStyle(.bordered)
                        .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Spacer()

                HStack(spacing: 8) {
                    Circle()
                        .fill(model.status == .connected ? Color.green :
                              model.status == .connecting ? Color.yellow : Color.gray)
                        .frame(width: 9, height: 9)
                    Text(model.status.rawValue)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.status != .disconnected {
                        Button("Disconnect", role: .destructive) {
                            model.disconnect()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { urlText = model.savedURLString ?? "" }
        .fullScreenCover(isPresented: $showScanner) {
            ScannerSheet { code in
                showScanner = false
                urlText = code
                attempt()
            }
        }
    }

    private func attempt() {
        if model.connect(to: urlText.isEmpty ? (model.savedURLString ?? "") : urlText) {
            errorText = nil
            dismiss()
        } else {
            errorText = "Invalid address. Use ws://<mac-ip>:8787 or scan the QR."
        }
    }
}
