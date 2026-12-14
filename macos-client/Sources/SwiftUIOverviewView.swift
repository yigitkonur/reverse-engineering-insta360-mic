import SwiftUI

struct SwiftUIOverviewView: View {
    @Bindable var store: MicProStore
    @State private var showConnectionAdvanced = false

    private var canInteractTX: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.lc3Active
    }

    var body: some View {
        Form {
            Section {
                heroHeader
            }

            if store.linkNeedsReset {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bluetooth Link Needs Refresh")
                                .font(.subheadline.weight(.semibold))
                            Text("The wireless command channel stopped responding. Refresh the Bluetooth connection to restore microphone audio and controls.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Refresh Connection") {
                            store.resetBluetoothConnection()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(.vertical, 4)
                }
            }

            if store.bluetoothConnected && (!store.port10Authorized || store.waitingForPowerButton || store.justUnlockedCelebration) {
                Section {
                    UnlockHardwareCoachView(store: store, compact: false)
                }
            }

            if let errorText = store.inlineCommandError {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let retry = store.retryLastFailedCommand {
                            Button("Retry") { retry() }
                                .controlSize(.small)
                        }
                        Button {
                            store.clearInlineCommandError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Dismiss error")
                    }
                }
            }

            if store.isMicActiveInOtherApp {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "mic.badge.exclamationmark")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone Active in \(store.activeMicClientSummary)")
                                .font(.subheadline.weight(.medium))
                            Text("Settings and E-Ink updates stay safe while you speak. Disruptive actions ask before pausing your live audio.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if store.bluetoothConnected && store.port10Authorized, let common = store.txCommon {
                Section("Quick Controls") {
                    LabeledContent {
                        HStack(spacing: 10) {
                            if store.isFieldPending("gain_db") {
                                ProgressView().controlSize(.mini)
                            }
                            Text("\(common.gainDB >= 0 ? "+" : "")\(common.gainDB) dB")
                                .font(.body.monospacedDigit().weight(.medium))
                                .frame(width: 56, alignment: .trailing)
                            Stepper(
                                "Input Gain",
                                value: Binding(
                                    get: { common.gainDB },
                                    set: { val in
                                        let clamped = max(-12, min(12, val))
                                        guard clamped != common.gainDB else { return }
                                        store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(clamped)")
                                    }
                                ),
                                in: -12...12
                            )
                            .labelsHidden()
                            .disabled(!canInteractTX || store.isFieldPending("gain_db"))
                        }
                    } label: {
                        Text("Input Gain")
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("noise_reduction") {
                                ProgressView().controlSize(.mini)
                            }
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
                            .frame(width: 210)
                            .disabled(!canInteractTX || store.isSuperPointingActive || store.isFieldPending("noise_reduction"))
                        }
                    } label: {
                        Text("Noise Canceling")
                    }

                    LabeledContent("Voice Profile") {
                        HStack(spacing: 6) {
                            ForEach(AudioProfilePreset.all) { preset in
                                let isActive = store.activeProfileID == preset.id
                                let isPending = store.pendingProfileID == preset.id
                                Group {
                                    if isActive {
                                        Button {
                                            store.applyAudioPreset(preset)
                                        } label: {
                                            profileLabel(preset: preset, active: true, pending: isPending)
                                        }
                                        .buttonStyle(.borderedProminent)
                                    } else {
                                        Button {
                                            store.applyAudioPreset(preset)
                                        } label: {
                                            profileLabel(preset: preset, active: false, pending: isPending)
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
                }
            }

            Section("Audio Routing") {
                Picker("Mac Input", selection: Binding(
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
                .pickerStyle(.menu)
                .disabled(store.busy || store.inputDevices.isEmpty)

                Picker("Mac Output", selection: Binding(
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
                .pickerStyle(.menu)
                .disabled(store.busy || store.outputDevices.isEmpty)
            }

            Section {
                DisclosureGroup("Locate, Phone Switch & Connection", isExpanded: $showConnectionAdvanced) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Button {
                                store.triggerBlink()
                            } label: {
                                Label("Flash Status Lights", systemImage: "lightbulb.max.fill")
                            }
                            .disabled(store.busy || !store.primaryControlAvailable)

                            Button {
                                store.triggerVibrate()
                            } label: {
                                Label("Vibrate Cue", systemImage: "iphone.radiowaves.left.and.right")
                            }
                            .disabled(store.busy || !store.primaryControlAvailable)
                            .help(store.isSuperPointingActive ? "Unavailable while directional Super Pointing is active" : "Trigger brief haptic pulse on transmitter")

                            Spacer()

                            Picker("Flash Count", selection: $store.strobeCycles) {
                                Text("2×").tag(2)
                                Text("4×").tag(4)
                                Text("6×").tag(6)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .frame(width: 136)
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button {
                                store.toggleBluetoothConnection(from: .studio)
                            } label: {
                                Label(store.bluetoothConnected ? "Disconnect Bluetooth" : "Connect Bluetooth", systemImage: "bolt.horizontal.circle")
                            }
                            .disabled(store.busy || store.handoffSuppressed || (!store.bluetoothConnected && store.usbVolumeName != nil))

                            Button {
                                store.toggleDeviceHandoff(from: .studio)
                            } label: {
                                Label(store.handoffSuppressed ? "Return to Mac" : "Switch to Phone", systemImage: "iphone")
                            }
                            .disabled(store.busy)

                            if store.bluetoothConnected {
                                Button {
                                    store.resetBluetoothConnection()
                                } label: {
                                    Label("Refresh Link", systemImage: "arrow.clockwise")
                                }
                                .disabled(store.busy)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .disclosureGroupStyle(WholeRowDisclosureGroupStyle())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
    }

    private func profileLabel(preset: AudioProfilePreset, active: Bool, pending: Bool) -> some View {
        HStack(spacing: 4) {
            if pending {
                ProgressView().controlSize(.mini)
            } else if active {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
            }
            Text(preset.name)
        }
    }

    private var heroHeader: some View {
        HStack(spacing: 20) {
            ZStack(alignment: .bottomTrailing) {
                MicHardwareSilhouetteView(
                    preview: store.deviceVerifiedWallpaper,
                    connected: store.bluetoothConnected || store.usbVolumeName != nil,
                    recording: store.internalRecording,
                    size: 108
                )
                if store.einkAutoSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(5)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Insta360 Mic Pro")
                        .font(.title2.weight(.semibold))
                    if !store.serialSuffix.isEmpty {
                        Text(store.serialSuffix)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(heroStatusColor)
                        .frame(width: 8, height: 8)
                    Text(heroStatusSummary)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(heroStatusTextColor)
                }

                HStack(spacing: 8) {
                    if store.bluetoothConnected, store.port10Authorized, let common = store.txCommon {
                        let mutePending = store.isFieldPending("mute")
                        Toggle(isOn: Binding(
                            get: { common.mute },
                            set: { val in
                                guard val != common.mute else { return }
                                store.setTXSetting(group: .txCommon, field: "mute", value: val ? "on" : "off")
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
                        }
                        .toggleStyle(.button)
                        .tint(common.mute ? .red : .accentColor)
                        .controlSize(.small)
                        .disabled(!canInteractTX || mutePending)

                        let recPending = store.isFieldPending("recording")
                        Toggle(isOn: Binding(
                            get: { common.recording },
                            set: { val in
                                guard val != common.recording else { return }
                                store.setTXSetting(group: .txCommon, field: "recording", value: val ? "on" : "off")
                            }
                        )) {
                            HStack(spacing: 5) {
                                if recPending {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: common.recording ? "record.circle.fill" : "record.circle")
                                }
                                Text(common.recording ? "Recording" : "Record Backup")
                            }
                        }
                        .toggleStyle(.button)
                        .tint(common.recording ? .red : .accentColor)
                        .controlSize(.small)
                        .disabled(!canInteractTX || recPending)
                    } else if !store.bluetoothConnected, store.usbVolumeName != nil {
                        Button {
                            store.recordingTransport = "usb"
                            store.selectedSection = .recordings
                        } label: {
                            Label("Browse USB Recordings", systemImage: "folder.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .controlSize(.small)
                    } else if !store.bluetoothConnected {
                        Button(store.handoffSuppressed ? "Return to Mac" : "Connect Microphone") {
                            if store.handoffSuppressed {
                                store.toggleDeviceHandoff(from: .studio)
                            } else {
                                store.toggleBluetoothConnection(from: .studio)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.busy)
                    }

                    Button {
                        store.selectedSection = .audio48k
                    } label: {
                        Label(store.lc3Active ? "HD Monitor Live" : "HD Audio", systemImage: "headphones")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        store.selectedSection = .eink
                    } label: {
                        Label("Customize E-Ink", systemImage: "photo.artframe")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private var heroStatusColor: Color {
        if store.bluetoothConnected {
            if store.txCommon?.mute == true || store.internalRecording { return .red }
            if store.lc3Active { return .blue }
            if store.isMicActiveInOtherApp { return .orange }
            return .green
        }
        if store.usbVolumeName != nil { return .teal }
        return .secondary.opacity(0.45)
    }

    private var heroStatusTextColor: Color {
        if store.bluetoothConnected && (store.txCommon?.mute == true || store.internalRecording) {
            return .red
        }
        return .secondary
    }

    private var heroStatusSummary: String {
        if store.bluetoothConnected {
            var parts: [String] = []
            if store.txCommon?.mute == true {
                parts.append("Microphone Muted")
            } else if store.internalRecording {
                parts.append("Recording on Device")
            } else if store.lc3Active {
                parts.append("48 kHz HD Audio Active")
            } else {
                parts.append("Connected")
            }
            if let batt = store.batteryPercent {
                parts.append(store.powerConnected ? "Charging \(batt)%" : "\(batt)% Battery")
            }
            return parts.joined(separator: " · ")
        }
        if let usb = store.usbVolumeName {
            return "USB-C Drive Mounted (\(usb)) · Wireless audio paused while plugged in"
        }
        return store.handoffSuppressed ? "Paused for Phone Use" : "Disconnected"
    }
}
