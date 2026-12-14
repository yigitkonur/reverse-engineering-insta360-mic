import SwiftUI

struct MicProMenuPopoverView: View {
    @Bindable var store: MicProStore
    let onOpenStudio: (StudioSection?) -> Void
    let onQuit: () -> Void

    @AppStorage("popoverRoutingExpanded") private var routingExpanded = false
    @AppStorage("popoverTuningExpanded") private var tuningExpanded = false

    /// Controls stay interactive during rapid taps (optimistic + coalesced queue), only locking when offline or during HD streaming.
    private var canInteractTX: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.lc3Active
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection

            if store.linkNeedsReset {
                linkRecoveryBanner
            }

            Divider()

            primarySection

            if store.bluetoothConnected {
                hdMonitorRow
            }

            Divider()

            audioRoutingDisclosure

            if store.bluetoothConnected && store.port10Authorized, store.txCommon != nil {
                soundTuningDisclosure
            }

            Divider()

            footerBar
        }
        .padding(14)
        .frame(width: 336)
        .fixedSize(horizontal: false, vertical: true)
        .alert(
            store.pendingGuardedAction?.actionTitle ?? "Microphone Is in Use",
            isPresented: Binding(
                get: { store.pendingGuardedAction != nil },
                set: { if !$0 { store.cancelPendingGuardedAction() } }
            )
        ) {
            Button("Continue", role: .destructive) {
                store.confirmPendingGuardedAction()
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingGuardedAction()
            }
        } message: {
            Text("\(store.activeMicClientSummary) is currently using Mic Pro.\n\n\(store.pendingGuardedAction?.warningDetail ?? "")")
        }
    }

    // MARK: - Header (Calm, Zero Noise, No "Not charging")

    private var headerSection: some View {
        HStack(spacing: 11) {
            MicHardwareSilhouetteView(
                preview: store.deviceVerifiedWallpaper,
                connected: store.bluetoothConnected || store.usbVolumeName != nil,
                recording: store.internalRecording,
                size: 50
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text("Mic Pro")
                        .font(.headline)

                    if store.settingWriteInFlight {
                        ProgressView()
                            .controlSize(.mini)
                            .help("Syncing setting with microphone")
                    }

                    Spacer(minLength: 4)

                    topRightStatusPill
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    Text(cleanStatusLine)
                        .font(.caption)
                        .foregroundStyle(statusTextColor)
                        .lineLimit(1)
                }
            }
        }
    }

    private var statusDotColor: Color {
        if store.bluetoothConnected {
            if store.txCommon?.mute == true { return .red }
            if store.lc3Active { return .blue }
            if store.isMicActiveInOtherApp { return .orange }
            return .green
        }
        if store.usbVolumeName != nil { return .teal }
        return .secondary.opacity(0.45)
    }

    private var statusTextColor: Color {
        if store.bluetoothConnected && store.txCommon?.mute == true { return .red }
        if store.isMicActiveInOtherApp { return .orange }
        return .secondary
    }

    private var cleanStatusLine: String {
        if store.bluetoothConnected {
            if store.txCommon?.mute == true { return "Muted" }
            if store.internalRecording { return "Recording on device" }
            if store.lc3Active {
                return store.lc3Packets > 0
                    ? String(format: "HD Monitor · %.0f dB", store.lc3RMSDB)
                    : "Starting HD Monitor…"
            }
            if store.isMicActiveInOtherApp {
                return "Active in \(store.activeMicClientSummary)"
            }
            if store.einkAutoSyncing {
                return "Syncing E-Ink display…"
            }
            if store.powerConnected {
                return "Connected · Charging"
            }
            return "Connected"
        }
        if let usb = store.usbVolumeName {
            return "USB Drive (\(usb))"
        }
        return store.handoffSuppressed ? "Switched to Phone" : "Disconnected"
    }

    @ViewBuilder
    private var topRightStatusPill: some View {
        if let batt = store.batteryPercent, store.bluetoothConnected {
            HStack(spacing: 3) {
                if store.powerConnected {
                    Image(systemName: "bolt.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Text("\(batt)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.07), in: Capsule())
        } else if store.usbVolumeName != nil {
            Text("USB-C")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.teal)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.teal.opacity(0.14), in: Capsule())
        }
    }

    private var linkRecoveryBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                .foregroundStyle(.orange)
            Text("Audio link unresponsive")
                .font(.caption.weight(.medium))
            Spacer()
            Button("Reconnect") {
                store.resetBluetoothConnection()
            }
            .controlSize(.mini)
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Primary Section (USB / Offline / Interactive Unlock / Instant Live Controls)

    @ViewBuilder
    private var primarySection: some View {
        if !store.bluetoothConnected, store.usbVolumeName != nil {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("32-Bit Float Recordings Ready")
                        .font(.caption.weight(.semibold))
                    Text("Unplug USB-C to resume wireless audio.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Browse") {
                    store.recordingTransport = "usb"
                    onOpenStudio(.recordings)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .controlSize(.small)
            }
        } else if !store.bluetoothConnected {
            HStack(spacing: 10) {
                Text(store.handoffSuppressed ? "Paused for phone use" : "Turn on Mic Pro to connect")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(store.handoffSuppressed ? "Return to Mac" : "Connect") {
                    if store.handoffSuppressed {
                        store.toggleDeviceHandoff()
                    } else {
                        store.toggleBluetoothConnection()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.busy)
            }
        } else if !store.port10Authorized || store.waitingForPowerButton || store.justUnlockedCelebration {
            UnlockHardwareCoachView(store: store, compact: true)
        } else if let common = store.txCommon {
            liveControlsGrid(common: common)
        } else {
            HStack {
                Text("Reading microphone state…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Sync") { store.refreshTXSettings() }
                    .controlSize(.small)
            }
        }
    }

    private func liveControlsGrid(common: TXCommonState) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                // Instant optimistic Mute button — never disabled mid-tap!
                Button {
                    store.setTXSetting(group: .txCommon, field: "mute", value: common.mute ? "off" : "on")
                } label: {
                    Label(common.mute ? "Muted" : "Mute", systemImage: common.mute ? "mic.slash.fill" : "mic.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .tint(common.mute ? .red : Color.secondary.opacity(0.22))
                .foregroundStyle(common.mute ? .white : .primary)
                .controlSize(.small)
                .disabled(!canInteractTX)

                // Instant optimistic On-Device Backup Record button
                Button {
                    store.setTXSetting(group: .txCommon, field: "recording", value: common.recording ? "off" : "on")
                } label: {
                    Label(common.recording ? "Rec ON" : "Record", systemImage: common.recording ? "record.circle.fill" : "record.circle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .tint(common.recording ? .red : Color.secondary.opacity(0.22))
                .foregroundStyle(common.recording ? .white : .primary)
                .controlSize(.small)
                .disabled(!canInteractTX)

                // Compact Gain Pill
                HStack(spacing: 2) {
                    Button {
                        let next = max(-12, common.gainDB - 1)
                        if next != common.gainDB {
                            store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(next)")
                        }
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canInteractTX || common.gainDB <= -12)
                    .help("Decrease input gain")
                    .accessibilityLabel("Decrease input gain")

                    Text("\(common.gainDB >= 0 ? "+" : "")\(common.gainDB) dB")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .frame(width: 44)

                    Button {
                        let next = min(12, common.gainDB + 1)
                        if next != common.gainDB {
                            store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(next)")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canInteractTX || common.gainDB >= 12)
                    .help("Increase input gain")
                    .accessibilityLabel("Increase input gain")
                }
                .padding(.horizontal, 4)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }

            // Clean 3-level Noise Canceling row (Plain English: Off / Low / High)
            HStack(spacing: 8) {
                Text("Noise Canceling")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Noise Canceling", selection: Binding(
                    get: { common.noiseReduction },
                    set: { val in
                        guard val != common.noiseReduction else { return }
                        store.setTXSetting(group: .txCommon, field: "noise_reduction", value: val)
                    }
                )) {
                    Text("Off").tag("off")
                    Text("Low").tag("weak")
                    Text("High").tag("strong")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 156)
                .disabled(!canInteractTX || store.isSuperPointingActive)
            }
        }
    }

    // MARK: - Control-Center Style HD Live Monitor Row

    private var hdMonitorRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(store.lc3Active ? Color.blue : Color.primary.opacity(0.08))
                    .frame(width: 28, height: 28)
                Image(systemName: store.lc3Active ? "waveform" : "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(store.lc3Active ? .white : .primary)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("HD Live Monitor")
                    .font(.caption.weight(.semibold))
                Text(
                    store.lc3Active
                        ? (store.lc3Packets > 0 ? String(format: "48 kHz live · %.0f dB", store.lc3RMSDB) : "Connecting…")
                        : (store.isMicActiveInOtherApp ? "Active in \(store.activeMicClientSummary)" : "48 kHz headphone preview")
                )
                .font(.caption2)
                .foregroundStyle(store.lc3Active ? Color.blue : Color.secondary)
                .lineLimit(1)
            }

            Spacer()

            if store.lc3Active {
                Button("Stop") {
                    store.stopLC3Session()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            } else {
                Button("Listen") {
                    store.startLC3Monitor()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.liblc3Available || !store.sppPort12Available)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }

    // MARK: - Progressive Disclosure Sections

    private var audioRoutingDisclosure: some View {
        DisclosureGroup(isExpanded: $routingExpanded) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                GridRow {
                    Text("Input")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)

                    FullWidthAudioMenuPicker(
                        label: "Input",
                        selectedID: store.selectedInputUID,
                        options: store.inputDevices.map { AudioMenuOption(id: $0.uid, title: $0.name) },
                        compact: true,
                        disabled: store.busy
                    ) { uid in
                        store.selectSystemAudio(uid: uid, direction: .input)
                    }
                }

                GridRow {
                    Text("Output")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)

                    FullWidthAudioMenuPicker(
                        label: "Output",
                        selectedID: store.selectedOutputUID,
                        options: store.outputDevices.map { AudioMenuOption(id: $0.uid, title: $0.name) },
                        compact: true,
                        disabled: store.busy
                    ) { uid in
                        store.selectSystemAudio(uid: uid, direction: .output)
                    }
                }
            }
            .padding(.top, 6)
        } label: {
            HStack {
                Text("Audio Routing")
                    .font(.caption.weight(.medium))
                Spacer()
                if !routingExpanded {
                    Text(compactOutputName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var compactOutputName: String {
        store.outputDevices.first(where: { $0.uid == store.selectedOutputUID })?.name ?? ""
    }

    @ViewBuilder
    private var soundTuningDisclosure: some View {
        if let common = store.txCommon {
            DisclosureGroup(isExpanded: $tuningExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Voice Tone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Voice Tone", selection: Binding(
                            get: { common.tone },
                            set: { val in
                                guard val != common.tone else { return }
                                store.setTXSetting(group: .txCommon, field: "tone", value: val)
                            }
                        )) {
                            Text("Natural").tag("normal")
                            Text("Warm").tag("full")
                            Text("Bright").tag("bright")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .frame(width: 170)
                        .disabled(!canInteractTX)
                    }

                    HStack(spacing: 6) {
                        ForEach(AudioProfilePreset.all) { preset in
                            Button {
                                store.applyAudioPreset(preset)
                            } label: {
                                Text(shortPresetTitle(preset))
                                    .font(.caption2.weight(.medium))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(!canInteractTX)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                HStack {
                    Text("Voice Tone & Profiles")
                        .font(.caption.weight(.medium))
                    Spacer()
                    if !tuningExpanded {
                        Text(common.tone.capitalized)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func shortPresetTitle(_ preset: AudioProfilePreset) -> String {
        switch preset.id {
        case "studio_bright": return "Studio"
        case "noisy_cafe": return "Noisy"
        case "podcast_natural": return "Podcast"
        case "field_32bit": return "32-Bit"
        default: return preset.name
        }
    }

    // MARK: - Minimal Apple Footer (One Primary Action + Overflow Menu)

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                onOpenStudio(nil)
            } label: {
                HStack {
                    Label("Open Mic Pro Studio", systemImage: "macwindow")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("⌃⌥M")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Menu {
                Button {
                    onOpenStudio(.eink)
                } label: {
                    Label("E-Ink Screen…", systemImage: "photo.artframe")
                }
                Button {
                    onOpenStudio(.settings)
                } label: {
                    Label("All Microphone Settings…", systemImage: "slider.horizontal.3")
                }
                Button {
                    onOpenStudio(.recordings)
                } label: {
                    Label("Recordings…", systemImage: "folder")
                }

                if store.bluetoothConnected {
                    Divider()
                    Button {
                        store.triggerBlink()
                    } label: {
                        Label("Locate Mic (Flash Lights)", systemImage: "lightbulb.max")
                    }
                    .disabled(store.busy || !store.primaryControlAvailable)

                    Button {
                        store.resetBluetoothConnection()
                    } label: {
                        Label("Refresh Audio Connection", systemImage: "arrow.clockwise")
                    }

                    Button {
                        store.toggleDeviceHandoff()
                    } label: {
                        Label("Switch to Phone", systemImage: "iphone")
                    }

                    Button {
                        store.toggleBluetoothConnection()
                    } label: {
                        Label("Disconnect Bluetooth", systemImage: "bolt.horizontal.circle")
                    }
                }

                Divider()
                Button("Quit Mic Pro") {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .frame(width: 24, height: 24)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("More actions")
            .accessibilityLabel("More actions")
        }
    }
}

// MARK: - Interactive Physical Power-Button Unlock Coach

struct UnlockHardwareCoachView: View {
    @Bindable var store: MicProStore
    var compact: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseRing = false

    var body: some View {
        if store.justUnlockedCelebration {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Controls Unlocked")
                        .font(.subheadline.weight(.semibold))
                    Text("Mute, Gain, and Noise Canceling are ready.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(compact ? 10 : 14)
            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        } else if store.waitingForPowerButton {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    physicalMicButtonIllustration

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Press ⏻ Once on Mic")
                                .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                            Spacer()
                            Text("\(store.unlockSecondsRemaining)s")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.12), in: Capsule())
                        }
                        Text("Quick single tap on the power button — don't hold it down.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    GeometryReader { geo in
                        let fraction = min(1.0, max(0.0, Double(store.unlockSecondsRemaining) / Double(max(1, store.unlockTotalSeconds))))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(Color.blue)
                                .frame(width: geo.size.width * fraction)
                        }
                    }
                    .frame(height: 5)

                    Button("Cancel") {
                        store.cancelPort10()
                    }
                    .controlSize(.mini)
                }
            }
            .padding(compact ? 10 : 14)
            .background(Color.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue.opacity(0.28), lineWidth: 1)
            )
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    pulseRing = true
                }
            }
            .onDisappear {
                pulseRing = false
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "lock.open.rotation")
                    .font(compact ? .subheadline : .title3)
                    .foregroundStyle(.blue)
                    .frame(width: compact ? 22 : 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(compact ? "Live Controls Locked" : "Enable Live Microphone Controls")
                        .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    Text(compact ? "Click Unlock, then tap ⏻ once on your mic." : "Click Unlock, then single-press the Power button (⏻) on your Mic Pro once.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Button("Unlock") {
                    store.startPort10Authorize()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.busy || !store.primaryControlAvailable)
            }
            .padding(compact ? 9 : 13)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
            )
        }
    }

    /// Mini diagram of the round Mic Pro TX highlighting the left-bottom Power button (⏻) pulsing.
    private var physicalMicButtonIllustration: some View {
        ZStack {
            Circle()
                .fill(Color(nsColor: .darkGray).opacity(0.9))
                .frame(width: 44, height: 44)
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                )

            // Pulsing Power button target at bottom-left of bezel
            ZStack {
                Circle()
                    .stroke(Color.blue.opacity(pulseRing ? 0.25 : 0.85), lineWidth: 2)
                    .frame(width: pulseRing ? 24 : 15, height: pulseRing ? 24 : 15)
                Circle()
                    .fill(Color.blue)
                    .frame(width: 14, height: 14)
                Image(systemName: "power")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
            }
            .offset(x: -7, y: 11)

            // Inactive record button on bottom-right for spatial reference
            Circle()
                .strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                .frame(width: 9, height: 9)
                .offset(x: 9, y: 11)
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}

// MARK: - Shared Full-Width Flush Audio Dropdown

struct AudioMenuOption: Identifiable {
    let id: String
    let title: String
}

struct FullWidthAudioMenuPicker: View {
    let label: String
    let selectedID: String
    let options: [AudioMenuOption]
    var compact: Bool = false
    var disabled: Bool = false
    let onSelect: (String) -> Void

    private var selectedTitle: String {
        options.first(where: { $0.id == selectedID })?.title
            ?? options.first?.title
            ?? "Unavailable"
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    onSelect(option.id)
                } label: {
                    if option.id == selectedID {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedTitle)
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(disabled ? .tertiary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: compact ? 9 : 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .controlColor),
                in: RoundedRectangle(cornerRadius: compact ? 6 : 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 6 : 7)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityValue(selectedTitle)
    }
}
