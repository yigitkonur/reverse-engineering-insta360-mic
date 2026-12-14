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
            VStack(spacing: 0) {
                modePickerBar
                Divider()
                inspectorContent
            }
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

    private var modePickerBar: some View {
        HStack {
            Picker("Creation Mode", selection: $store.einkCreatorMode) {
                ForEach(EInkCreatorMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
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
                .padding(18)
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
                    store.importToLibrary(url: url)
                    return true
                } isTargeted: { targeted in
                    isDropTargeted = targeted
                }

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
                            Label("Sync / Backup", systemImage: "arrow.down.circle")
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
                        HStack(spacing: 6) {
                            Text("On-Device E-Ink Screen")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            if store.einkAutoSyncing {
                                ProgressView().controlSize(.mini)
                            }
                        }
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

    @ViewBuilder
    private var inspectorContent: some View {
        switch store.einkCreatorMode {
        case .photo:
            photoInspectorForm
        case .templates:
            templatesAndQRForm
        case .aiGenerate:
            aiGeneratorForm
        case .library:
            libraryView
        }
    }

    private var photoInspectorForm: some View {
        Form {
            Section("Image & 6-Color E-Ink Palette") {
                Picker("Scale Fit", selection: $store.einkFit) {
                    Text("Contain").tag(WallpaperRenderOptions.Fit.contain)
                    Text("Cover").tag(WallpaperRenderOptions.Fit.cover)
                }
                .pickerStyle(.segmented)
                .onChange(of: store.einkFit) { _, _ in store.rerenderWallpaper() }

                LabeledContent("Background Pigment") {
                    paletteSwatchRow(selection: $store.einkBackgroundIndex, rerenderBlank: true)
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
            }

            verifiedBackupsSection
        }
        .formStyle(.grouped)
    }

    private var templatesAndQRForm: some View {
        Form {
            Section("One-Click Status Badges (Offline, Zero Speckle)") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                    ForEach(WallpaperTemplates.presets) { preset in
                        Button {
                            store.applyBadgePreset(preset)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(EInkPaletteColor.all[preset.bgIndex].swiftUIColor)
                                    .frame(width: 12, height: 12)
                                Text(preset.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)

                TextField("Headline", text: $store.badgeHeadline, prompt: Text("ON AIR"))
                TextField("Subline", text: $store.badgeSubline, prompt: Text("LIVE MIC"))

                LabeledContent("Background") {
                    badgeSwatchRow(selection: $store.badgeBgIndex)
                }
                LabeledContent("Text Color") {
                    badgeSwatchRow(selection: $store.badgeTextIndex)
                }
                LabeledContent("Accent Bar") {
                    badgeSwatchRow(selection: $store.badgeAccentIndex)
                }

                Button {
                    store.renderCustomBadge()
                } label: {
                    Label("Apply Status Badge to Preview", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
            }

            Section("Instant Scannable QR Code (Clip-On Business Card)") {
                TextField("URL or Text", text: $store.qrPayload, prompt: Text("https://..."))
                TextField("Caption (optional)", text: $store.qrCaption, prompt: Text("@handle or SCAN ME"))

                HStack {
                    Button {
                        store.renderQRWallpaper()
                    } label: {
                        Label("Render QR Code to Preview", systemImage: "qrcode")
                    }
                    .buttonStyle(.borderedProminent)

                    Text("Rendered in pure Black on White for fast camera scan.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            verifiedBackupsSection
        }
        .formStyle(.grouped)
    }

    private var aiGeneratorForm: some View {
        Form {
            Section("Prompt-to-E-Ink (Cloudflare Worker · 1 req/min/IP)") {
                TextField("Describe your E-Ink art", text: $store.aiPrompt, prompt: Text("e.g. minimalist cyberpunk cat with headphones"))

                HStack(spacing: 6) {
                    ForEach(["Cyberpunk cat", "Retro mic badge", "Lightning bolt", "Coffee & waves"], id: \.self) { idea in
                        Button(idea) {
                            store.aiPrompt = idea
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Picker("Visual Style", selection: $store.aiStyle) {
                    ForEach(EInkAIStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Image Model", selection: $store.aiModel) {
                    ForEach(EInkAIModel.allCases) { model in
                        Text(model.label).tag(model)
                    }
                }

                Toggle("Transparent RGBA background (clean over chosen pigment)", isOn: $store.aiTransparentBg)

                HStack(spacing: 10) {
                    Button {
                        store.generateAIWallpaper()
                    } label: {
                        if store.aiGenerating {
                            Label("Generating (~10s)…", systemImage: "sparkles")
                        } else if store.aiRateLimitCountdown > 0 {
                            Label("Rate limit · wait \(store.aiRateLimitCountdown)s", systemImage: "clock")
                        } else {
                            Label("Generate 6-Color E-Ink Art", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.aiGenerating || store.aiRateLimitCountdown > 0 || store.aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if store.aiGenerating {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                if let aiErr = store.aiError {
                    Label(aiErr, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Cloudflare Worker Proxy Configuration") {
                TextField("Worker URL", text: $store.aiWorkerURL, prompt: Text("https://micpro-eink-ai.<account>.workers.dev"))
                    .onSubmit { store.saveAIWorkerURL() }
                    .onChange(of: store.aiWorkerURL) { _, _ in store.saveAIWorkerURL() }

                Text("Upstream credentials live strictly inside your Cloudflare Worker secret (wrangler secret put IMAGE_API_KEY) — never inside the Mac app. The Worker enforces 1 request/minute per IP.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            verifiedBackupsSection
        }
        .formStyle(.grouped)
    }

    private var libraryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Saved & Built-in Wallpapers (\(store.libraryAssets.count))")
                        .font(.headline)
                    Spacer()
                    Button {
                        store.chooseImagePanel()
                    } label: {
                        Label("Import Image…", systemImage: "plus")
                    }
                    .controlSize(.small)
                }

                if store.libraryAssets.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                        Text("Your wallpaper library is empty.")
                            .font(.subheadline.weight(.medium))
                        Text("Import any PNG/JPEG (or drop it on the mic preview) and it will be saved here for instant reuse.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12)], spacing: 12) {
                        ForEach(store.libraryAssets, id: \.id) { asset in
                            Button {
                                store.loadLibraryAsset(asset)
                            } label: {
                                VStack(spacing: 6) {
                                    if let img = store.libraryThumbnails[asset.id] {
                                        Image(nsImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 84, height: 84)
                                            .clipShape(Circle())
                                    } else {
                                        Circle()
                                            .fill(Color.secondary.opacity(0.2))
                                            .frame(width: 84, height: 84)
                                    }
                                    Text(asset.title)
                                        .font(.caption2.weight(.medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private var verifiedBackupsSection: some View {
        Section("Verified E-Ink Backups (\(store.backups.count))") {
            if store.backups.isEmpty {
                Text("Connect & authorize Mic Pro to auto-sync your current screen, or click 'Sync / Backup'.")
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
                            HStack(spacing: 6) {
                                Text(entry.createdAt)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                if entry.isCurrentOnDevice {
                                    Text("On Device")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.green.opacity(0.14), in: Capsule())
                                }
                            }
                            Text(entry.id.prefix(12))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") {
                            store.restoreBackup(entry)
                        }
                        .controlSize(.small)
                        .disabled(store.busy || !store.primaryControlAvailable || entry.isCurrentOnDevice)
                        .help(entry.isCurrentOnDevice ? "This exact backup is already displayed on your Mic Pro" : "Restore this verified backup to Mic Pro over Port 10")
                    }
                }
            }
        }
    }

    private func paletteSwatchRow(selection: Binding<Int>, rerenderBlank: Bool = false) -> some View {
        HStack(spacing: 6) {
            ForEach(EInkPaletteColor.all) { swatch in
                Button {
                    selection.wrappedValue = swatch.id
                    if rerenderBlank && store.sourceImageName == "Solid Background" {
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

    private func badgeSwatchRow(selection: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(EInkPaletteColor.all) { swatch in
                Button {
                    selection.wrappedValue = swatch.id
                    store.renderCustomBadge()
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
                .accessibilityLabel("Badge color \(swatch.name)")
            }
        }
    }
}
