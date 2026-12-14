import AppKit
import SwiftUI

// MARK: - Native Whole-Row Disclosure Group Style (macOS Control Center Ergonomics)

struct WholeRowDisclosureGroupStyle: DisclosureGroupStyle {
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if reduceMotion {
                    configuration.isExpanded.toggle()
                } else {
                    withAnimation(.snappy(duration: 0.2)) {
                        configuration.isExpanded.toggle()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 10)
                    configuration.label
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isHovering ? Color.primary.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovering = hovering
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

            if configuration.isExpanded {
                configuration.content
                    .padding(.top, 6)
                    .padding(.horizontal, 6)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Pure SwiftUI MenuBarExtra (.window) Content

struct MicProMenuBarView: View {
    @Bindable var store: MicProStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("popoverRoutingExpanded") private var routingExpanded = false
    @AppStorage("popoverTuningExpanded") private var tuningExpanded = false

    private var canInteractTX: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.lc3Active
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if store.linkNeedsReset {
                linkRecoveryRow
            }

            Divider()

            primarySection

            if let errorText = store.inlineCommandError {
                inlineErrorRow(errorText)
            }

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
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .alert(
            store.pendingGuardedAction?.action.actionTitle ?? "Microphone Is in Use",
            isPresented: Binding(
                get: { store.pendingGuardedAction?.surface == .menuBar },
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
            Text("\(store.activeMicClientSummary) is currently using Mic Pro.\n\n\(store.pendingGuardedAction?.action.warningDetail ?? "")")
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 11) {
            MicHardwareSilhouetteView(
                preview: store.deviceVerifiedWallpaper,
                connected: store.bluetoothConnected || store.usbVolumeName != nil,
                recording: store.internalRecording,
                size: 48
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text("Mic Pro")
                        .font(.headline)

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
            if store.internalRecording { return .red }
            if store.lc3Active { return .blue }
            if store.isMicActiveInOtherApp { return .orange }
            return .green
        }
        if store.usbVolumeName != nil { return .teal }
        return .secondary.opacity(0.45)
    }

    private var statusTextColor: Color {
        if store.bluetoothConnected && (store.txCommon?.mute == true || store.internalRecording) {
            return .red
        }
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
            .background(.quaternary, in: Capsule())
        } else if store.usbVolumeName != nil {
            Text("USB-C")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.teal)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.teal.opacity(0.14), in: Capsule())
        }
    }

    private var linkRecoveryRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text("Bluetooth link unresponsive")
                .font(.caption)
            Spacer()
            Button("Reconnect") {
                store.resetBluetoothConnection()
            }
            .controlSize(.mini)
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func inlineErrorRow(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let retry = store.retryLastFailedCommand {
                Button("Retry") {
                    retry()
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
            }
            Button {
                store.clearInlineCommandError()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss message")
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - Primary Section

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
                    openStudio(.recordings)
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
                        store.toggleDeviceHandoff(from: .menuBar)
                    } else {
                        store.toggleBluetoothConnection(from: .menuBar)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.busy)
            }
        } else if !store.port10Authorized || store.waitingForPowerButton || store.justUnlockedCelebration {
            UnlockHardwareCoachView(store: store, compact: true)
        } else if let common = store.txCommon {
            liveControlsSection(common: common)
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

    private func liveControlsSection(common: TXCommonState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Native Toggle(.button) controls with confirmed state + inline mini spinners
            HStack(spacing: 8) {
                let mutePending = store.isFieldPending("mute")
                Toggle(isOn: Binding(
                    get: { common.mute },
                    set: { newVal in
                        guard newVal != common.mute else { return }
                        store.setTXSetting(group: .txCommon, field: "mute", value: newVal ? "on" : "off")
                    }
                )) {
                    HStack(spacing: 5) {
                        if mutePending {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: common.mute ? "mic.slash.fill" : "mic.fill")
                        }
                        Text(common.mute ? "Muted" : "Mute")
                    }
                    .frame(maxWidth: .infinity)
                }
                .toggleStyle(.button)
                .controlSize(.regular)
                .tint(common.mute ? .red : .accentColor)
                .disabled(!canInteractTX || mutePending)

                let recPending = store.isFieldPending("recording")
                Toggle(isOn: Binding(
                    get: { common.recording },
                    set: { newVal in
                        guard newVal != common.recording else { return }
                        store.setTXSetting(group: .txCommon, field: "recording", value: newVal ? "on" : "off")
                    }
                )) {
                    HStack(spacing: 5) {
                        if recPending {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: common.recording ? "record.circle.fill" : "record.circle")
                        }
                        Text(common.recording ? "Recording" : "Record")
                    }
                    .frame(maxWidth: .infinity)
                }
                .toggleStyle(.button)
                .controlSize(.regular)
                .tint(common.recording ? .red : .accentColor)
                .disabled(!canInteractTX || recPending)
            }

            // Native macOS Gain Stepper row
            HStack(spacing: 8) {
                Text("Gain")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if store.isFieldPending("gain_db") {
                    ProgressView().controlSize(.mini)
                }
                Spacer()
                Text("\(common.gainDB >= 0 ? "+" : "")\(common.gainDB) dB")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .frame(minWidth: 44, alignment: .trailing)
                Stepper(
                    "Gain",
                    value: Binding(
                        get: { common.gainDB },
                        set: { next in
                            guard next != common.gainDB else { return }
                            store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(next)")
                        }
                    ),
                    in: -12...12,
                    step: 1
                )
                .labelsHidden()
                .controlSize(.small)
                .disabled(!canInteractTX || store.isFieldPending("gain_db"))
            }

            // Native Segmented Noise Canceling row
            HStack(spacing: 8) {
                Text("Noise Canceling")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if store.isFieldPending("noise_reduction") {
                    ProgressView().controlSize(.mini)
                }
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
                .disabled(!canInteractTX || store.isSuperPointingActive || store.isFieldPending("noise_reduction"))
            }
        }
    }

    // MARK: - HD Live Monitor Row

    private var hdMonitorRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(store.lc3Active ? Color.accentColor : Color.primary.opacity(0.08))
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
                .foregroundStyle(store.lc3Active ? Color.accentColor : Color.secondary)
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
                    store.startLC3Monitor(from: .menuBar)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.liblc3Available || !store.sppPort12Available)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Whole-Row Native Disclosure Sections

    private var audioRoutingDisclosure: some View {
        DisclosureGroup(isExpanded: $routingExpanded) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Input")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)

                    Picker("Input", selection: Binding(
                        get: { store.selectedInputUID },
                        set: { uid in
                            guard !uid.isEmpty, uid != store.selectedInputUID else { return }
                            store.selectSystemAudio(uid: uid, direction: .input)
                        }
                    )) {
                        ForEach(store.inputDevices) { dev in
                            Text(dev.name).tag(dev.uid)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(store.busy || store.inputDevices.isEmpty)
                }

                GridRow {
                    Text("Output")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)

                    Picker("Output", selection: Binding(
                        get: { store.selectedOutputUID },
                        set: { uid in
                            guard !uid.isEmpty, uid != store.selectedOutputUID else { return }
                            store.selectSystemAudio(uid: uid, direction: .output)
                        }
                    )) {
                        ForEach(store.outputDevices) { dev in
                            Text(dev.name).tag(dev.uid)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(store.busy || store.outputDevices.isEmpty)
                }
            }
            .padding(.bottom, 2)
        } label: {
            HStack {
                Text("Audio Routing")
                    .font(.caption.weight(.medium))
                Spacer()
                if !routingExpanded {
                    Text(compactOutputName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .disclosureGroupStyle(WholeRowDisclosureGroupStyle())
    }

    private var compactOutputName: String {
        store.outputDevices.first(where: { $0.uid == store.selectedOutputUID })?.name ?? ""
    }

    @ViewBuilder
    private var soundTuningDisclosure: some View {
        if let common = store.txCommon {
            DisclosureGroup(isExpanded: $tuningExpanded) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Text("Voice Tone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if store.isFieldPending("tone") {
                            ProgressView().controlSize(.mini)
                        }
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
                        .frame(width: 174)
                        .disabled(!canInteractTX || store.isFieldPending("tone"))
                    }

                    // Three mutually exclusive confirmed voice profiles with active checkmark state
                    HStack(spacing: 6) {
                        ForEach(AudioProfilePreset.all) { preset in
                            let isActive = store.activeProfileID == preset.id
                            let isPending = store.pendingProfileID == preset.id
                            Group {
                                if isActive {
                                    Button {
                                        store.applyAudioPreset(preset)
                                    } label: {
                                        profilePillLabel(preset: preset, isActive: true, isPending: isPending)
                                    }
                                    .buttonStyle(.borderedProminent)
                                } else {
                                    Button {
                                        store.applyAudioPreset(preset)
                                    } label: {
                                        profilePillLabel(preset: preset, isActive: false, isPending: isPending)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .controlSize(.small)
                            .disabled(!canInteractTX || store.pendingProfileID != nil)
                            .help(preset.subtitle)
                        }
                    }
                }
                .padding(.bottom, 2)
            } label: {
                HStack {
                    Text("Voice Tone & Profiles")
                        .font(.caption.weight(.medium))
                    Spacer()
                    if !tuningExpanded {
                        Text(tuningDisclosureSummary(common: common))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disclosureGroupStyle(WholeRowDisclosureGroupStyle())
        }
    }

    private func profilePillLabel(preset: AudioProfilePreset, isActive: Bool, isPending: Bool) -> some View {
        HStack(spacing: 4) {
            if isPending {
                ProgressView().controlSize(.mini)
            } else if isActive {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
            }
            Text(preset.shortName)
                .font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity)
    }

    private func tuningDisclosureSummary(common: TXCommonState) -> String {
        if let activeID = store.activeProfileID,
           let preset = AudioProfilePreset.all.first(where: { $0.id == activeID }) {
            return preset.shortName
        }
        switch common.tone {
        case "full": return "Warm"
        case "bright": return "Bright"
        default: return "Natural"
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                openStudio(nil)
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
                    openStudio(.eink)
                } label: {
                    Label("E-Ink Studio…", systemImage: "photo.artframe")
                }
                Button {
                    openStudio(.settings)
                } label: {
                    Label("Mic Settings…", systemImage: "slider.horizontal.3")
                }
                Button {
                    openStudio(.recordings)
                } label: {
                    Label("Recordings…", systemImage: "folder")
                }
                Button {
                    openSettingsWindow()
                } label: {
                    Label("Settings…", systemImage: "gearshape")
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
                        Label("Refresh Connection", systemImage: "arrow.clockwise")
                    }

                    Button {
                        store.toggleDeviceHandoff(from: .menuBar)
                    } label: {
                        Label("Switch to Phone", systemImage: "iphone")
                    }

                    Button {
                        store.toggleBluetoothConnection(from: .menuBar)
                    } label: {
                        Label("Disconnect Bluetooth", systemImage: "bolt.horizontal.circle")
                    }
                }

                Divider()
                Button("Quit Mic Pro") {
                    NSApp.terminate(nil)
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

    private func openStudio(_ section: StudioSection?) {
        store.requestOpenStudio(section: section)
        dismiss()
    }

    private func openSettingsWindow() {
        store.requestOpenSettings()
        dismiss()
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
                    ProgressView(
                        value: Double(store.unlockSecondsRemaining),
                        total: Double(max(1, store.unlockTotalSeconds))
                    )
                    .progressViewStyle(.linear)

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
                    .foregroundStyle(Color.accentColor)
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
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
            )
        }
    }

    private var physicalMicButtonIllustration: some View {
        ZStack {
            Circle()
                .fill(Color(nsColor: .darkGray).opacity(0.9))
                .frame(width: 44, height: 44)
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                )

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

            Circle()
                .strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                .frame(width: 9, height: 9)
                .offset(x: 9, y: 11)
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}
