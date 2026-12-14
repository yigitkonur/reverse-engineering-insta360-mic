import SwiftUI
import UniformTypeIdentifiers

struct SwiftUIEInkStudioView: View {
    @Bindable var store: MicProStore
    @State private var isDropTargeted = false
    @State private var showUploadConfirm = false

    var body: some View {
        HStack(spacing: 0) {
            previewStage
                .frame(width: 308)
            Divider()
            inspectorColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("E-Ink Studio")
        .alert("Upload Wallpaper to Mic Pro?", isPresented: $showUploadConfirm) {
            Button("Backup First & Upload", role: .destructive) {
                store.uploadRenderedWallpaper()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app will first read and SHA-256 verify a full backup of your current E-Ink screen, then upload this 240×208 6-color panel over Port 10. Once BEGIN is sent, CANCEL is not a rollback—you can restore any backup anytime.")
        }
    }

    private var previewStage: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
                    MicHardwareSilhouetteView(
                        preview: store.renderedPreview ?? store.deviceVerifiedWallpaper,
                        connected: store.bluetoothConnected,
                        recording: store.internalRecording,
                        size: 196
                    )

                    Text(store.sourceImageName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(
                        store.renderedByteCount > 0
                            ? "Valid 240×208 6-Color E-Ink · \(MicStyle.bytes(store.renderedByteCount))"
                            : "Drag & drop any PNG or JPEG here"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(
                    isDropTargeted ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 16)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(
                            isDropTargeted ? Color.accentColor : Color.primary.opacity(0.08),
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: isDropTargeted ? [6] : [])
                        )
                )
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    store.loadSourceImage(url: url)
                    return true
                } isTargeted: { targeted in
                    isDropTargeted = targeted
                }

                // Primary studio action buttons
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            store.chooseImagePanel()
                        } label: {
                            Label("Open Image…", systemImage: "photo")
                                .frame(maxWidth: .infinity)
                        }

                        Button {
                            store.createBlankSourceCanvas()
                        } label: {
                            Label("Solid Canvas", systemImage: "textformat")
                                .frame(maxWidth: .infinity)
                        }
                    }

                    Button {
                        showUploadConfirm = true
                    } label: {
                        Label("Backup & Upload to Mic Pro", systemImage: "arrow.up.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy || !store.primaryControlAvailable || store.renderedPNGData == nil)

                    HStack(spacing: 8) {
                        Button {
                            store.backupCurrentWallpaper()
                        } label: {
                            Label("Backup Current", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(store.busy || !store.primaryControlAvailable)

                        Button {
                            store.exportRenderedPNG()
                        } label: {
                            Label("Export PNG…", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(store.renderedPNGData == nil)
                    }
                }

                if let err = store.einkRenderError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text(store.einkStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let deviceImg = store.deviceVerifiedWallpaper {
                    VStack(spacing: 6) {
                        Text("Last Verified On-Device Screen")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        MicHardwareSilhouetteView(
                            preview: deviceImg,
                            connected: store.bluetoothConnected,
                            recording: false,
                            size: 86
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(18)
        }
    }

    private var inspectorColumn: some View {
        Form {
            Section("Image & 6-Color E-Ink Palette") {
                Picker("Scale Fit", selection: $store.einkFit) {
                    Text("Contain").tag(WallpaperRenderOptions.Fit.contain)
                    Text("Cover").tag(WallpaperRenderOptions.Fit.cover)
                }
                .pickerStyle(.segmented)
                .onChange(of: store.einkFit) { _, _ in store.rerenderWallpaper() }

                LabeledContent("Background Pigment") {
                    paletteSwatchRow(selection: $store.einkBackgroundIndex)
                }

                Toggle("Floyd-Steinberg Photo Dithering", isOn: $store.einkDither)
                    .onChange(of: store.einkDither) { _, _ in store.rerenderWallpaper() }

                LabeledContent("Color Saturation") {
                    HStack {
                        Slider(value: $store.einkSaturation, in: 0.0...2.0, step: 0.05)
                            .onChange(of: store.einkSaturation) { _, _ in store.rerenderWallpaper() }
                        Text(String(format: "%.2fx", store.einkSaturation))
                            .font(.caption.monospacedDigit())
                            .frame(width: 42, alignment: .trailing)
                    }
                }

                if store.einkFit == .cover {
                    LabeledContent("Horizontal Pan") {
                        Slider(value: $store.einkOffsetX, in: -1.0...1.0)
                            .onChange(of: store.einkOffsetX) { _, _ in store.rerenderWallpaper() }
                    }
                    LabeledContent("Vertical Pan") {
                        Slider(value: $store.einkOffsetY, in: -1.0...1.0)
                            .onChange(of: store.einkOffsetY) { _, _ in store.rerenderWallpaper() }
                    }
                }
            }

            Section("Crisp Text Banner (Zero-Speckle Overlay)") {
                TextField("Banner Text", text: $store.einkBannerText, prompt: Text("e.g. ON AIR"))
                    .onChange(of: store.einkBannerText) { _, _ in store.rerenderWallpaper() }

                Picker("Banner Position", selection: $store.einkBannerPosition) {
                    Text("Bottom").tag(WallpaperRenderOptions.LabelPosition.bottom)
                    Text("Top").tag(WallpaperRenderOptions.LabelPosition.top)
                }
                .pickerStyle(.segmented)
                .onChange(of: store.einkBannerPosition) { _, _ in store.rerenderWallpaper() }

                LabeledContent("Text Pigment") {
                    paletteSwatchRow(selection: $store.einkBannerTextColorIndex)
                }

                LabeledContent("Banner Background") {
                    paletteSwatchRow(selection: $store.einkBannerBgColorIndex)
                }

                Text("Banner rows use exact hardware pigment colors with dithering disabled for razor-sharp lettering.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Verified E-Ink Backups (\(store.backups.count))") {
                if store.backups.isEmpty {
                    Text("No verified backups saved yet. Click 'Backup Current' to archive your transmitter's factory screen first.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.backups.prefix(8)) { entry in
                        HStack(spacing: 10) {
                            if let thumb = store.backupThumbnails[entry.id] {
                                Image(nsImage: thumb)
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(width: 34, height: 34)
                                    .clipShape(Circle())
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.createdAt)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                Text(entry.id.prefix(12))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") {
                                store.restoreBackup(entry)
                            }
                            .controlSize(.small)
                            .disabled(store.busy || !store.primaryControlAvailable || !entry.canRestore)
                            .help(entry.canRestore ? "Restore this verified backup to Mic Pro" : "Restorable once an upload has been prepared from this backup")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func paletteSwatchRow(selection: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(EInkPaletteColor.all) { swatch in
                Button {
                    selection.wrappedValue = swatch.id
                    if store.sourceImageName == "Solid Background" && selection.wrappedValue == store.einkBackgroundIndex {
                        store.createBlankSourceCanvas()
                    } else {
                        store.rerenderWallpaper()
                    }
                } label: {
                    Circle()
                        .fill(swatch.swiftUIColor)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(selection.wrappedValue == swatch.id ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selection.wrappedValue == swatch.id ? 2.5 : 1)
                        )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
                .accessibilityLabel("Palette color \(swatch.name)")
            }
        }
    }
}
