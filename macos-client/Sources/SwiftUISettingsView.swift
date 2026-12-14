import SwiftUI

struct SwiftUISettingsView: View {
    @Bindable var store: MicProStore
    @State private var showTechnicalDetails = false

    private var canWrite: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.lc3Active
    }

    var body: some View {
        Form {
            if !store.bluetoothConnected {
                Section {
                    offlineConnectionRow
                }
            } else if !store.port10Authorized || store.waitingForPowerButton || store.justUnlockedCelebration {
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

            if store.bluetoothConnected && store.port10Authorized {
                Section("Voice Profiles") {
                    HStack(spacing: 8) {
                        ForEach(AudioProfilePreset.all) { preset in
                            let isActive = store.activeProfileID == preset.id
                            let isPending = store.pendingProfileID == preset.id
                            Group {
                                if isActive {
                                    Button {
                                        store.applyAudioPreset(preset)
                                    } label: {
                                        profileCardLabel(preset: preset, active: true, pending: isPending)
                                    }
                                    .buttonStyle(.borderedProminent)
                                } else {
                                    Button {
                                        store.applyAudioPreset(preset)
                                    } label: {
                                        profileCardLabel(preset: preset, active: false, pending: isPending)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .disabled(!canWrite || store.pendingProfileID != nil)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let common = store.txCommon {
                Section("Sound & Noise Canceling") {
                    fieldToggleRow("Mute Microphone", field: "mute", isOn: commonBoolBinding(\.mute, field: "mute"))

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
                                    set: { newValue in
                                        let clamped = max(-12, min(12, newValue))
                                        guard clamped != common.gainDB else { return }
                                        store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(clamped)")
                                    }
                                ),
                                in: -12...12
                            )
                            .labelsHidden()
                            .disabled(!canWrite || store.isFieldPending("gain_db"))
                        }
                    } label: {
                        Text("Input Gain")
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("noise_reduction") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Noise Canceling", selection: commonStringBinding(\.noiseReduction, field: "noise_reduction")) {
                                Text("Off").tag("off")
                                Text("Low").tag("weak")
                                Text("High").tag("strong")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                            .disabled(!canWrite || store.isSuperPointingActive || store.isFieldPending("noise_reduction"))
                        }
                    } label: {
                        Text("Noise Canceling")
                    }

                    if store.isSuperPointingActive {
                        Label("Noise Canceling is managed automatically while Pickup Pattern is set to Directional (Super Pointing).", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("tone") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Voice Tone", selection: commonStringBinding(\.tone, field: "tone")) {
                                Text("Natural").tag("normal")
                                Text("Warm").tag("full")
                                Text("Bright").tag("bright")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                            .disabled(!canWrite || store.isFieldPending("tone"))
                        }
                    } label: {
                        Text("Voice Tone")
                    }

                    fieldToggleRow("Voice Clarity Boost (Pure Vocals)", field: "pure_vocals", isOn: commonBoolBinding(\.pureVocals, field: "pure_vocals"))
                }
            }

            if store.txMore != nil {
                Section("Pickup & On-Device Recording") {
                    if store.txCommon != nil {
                        fieldToggleRow("Record Backup on Transmitter", field: "recording", isOn: commonBoolBinding(\.recording, field: "recording"))
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("sound_direction") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Pickup Pattern", selection: moreStringBinding(\.soundDirection, field: "sound_direction")) {
                                Text("All Directions (Omni)").tag("omnidirectional")
                                Text("Front Only").tag("front")
                                Text("Front & Back").tag("front_and_back")
                                Text("Directional (Super Pointing)").tag("super_pointing")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .disabled(!canWrite || store.isFieldPending("sound_direction"))
                        }
                    } label: {
                        Text("Pickup Pattern")
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("auto_gain") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Automatic Leveling (Auto Gain)", selection: moreStringBinding(\.autoGain, field: "auto_gain")) {
                                Text("Off").tag("off")
                                Text("Standard").tag("auto")
                                Text("Dynamic").tag("dynamic")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                            .disabled(!canWrite || store.isFieldPending("auto_gain"))
                        }
                    } label: {
                        Text("Automatic Leveling")
                    }

                    fieldToggleRow("Low-Cut Wind Filter", field: "low_cut", isOn: moreBoolBinding(\.lowCut, field: "low_cut"))
                    fieldToggleRow("32-Bit Float Backup (USB-C)", field: "bit_32_float", isOn: moreBoolBinding(\.bit32Float, field: "bit_32_float"))
                    fieldToggleRow("Stereo Backup Recording", field: "internal_record_stereo", isOn: moreBoolBinding(\.internalRecordStereo, field: "internal_record_stereo"))
                    fieldToggleRow("Loop Recording", field: "loop_recording", isOn: moreBoolBinding(\.loopRecording, field: "loop_recording"))

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("record_file_type") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Saved Tracks", selection: moreStringBinding(\.recordFileType, field: "record_file_type")) {
                                Text("Original Track Only").tag("original")
                                Text("Original + Processed Track").tag("original_and_processed")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .disabled(!canWrite || store.isFieldPending("record_file_type"))
                        }
                    } label: {
                        Text("Saved Tracks")
                    }
                }

                Section("Buttons, Lights & Haptics") {
                    fieldToggleRow("Status Lights", field: "led", isOn: moreBoolBinding(\.led, field: "led"))
                    fieldToggleRow("Vibration Feedback", field: "vibration", isOn: moreBoolBinding(\.vibration, field: "vibration"))
                    fieldToggleRow("Lock Physical Buttons", field: "disable_buttons", isOn: moreBoolBinding(\.disableButtons, field: "disable_buttons"))
                    fieldToggleRow("Auto Power Off When Idle", field: "auto_power_off", isOn: moreBoolBinding(\.autoPowerOff, field: "auto_power_off"))

                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.isFieldPending("power_button") {
                                ProgressView().controlSize(.mini)
                            }
                            Picker("Side Button Shortcut", selection: moreStringBinding(\.powerButton, field: "power_button")) {
                                Text("Record, then Noise Canceling").tag("record_then_noise_reduction")
                                Text("Noise Canceling, then Record").tag("noise_reduction_then_record")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .disabled(!canWrite || store.isFieldPending("power_button"))
                        }
                    } label: {
                        Text("Side Button Shortcut")
                    }
                }
            } else if store.bluetoothConnected {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Settings Not Loaded Yet")
                                .font(.subheadline.weight(.semibold))
                            Text("Unlock controls above or click Sync to load all 18 microphone settings.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Sync Now") {
                            store.refreshTXSettings()
                        }
                        .disabled(store.busy || !store.primaryControlAvailable)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                DisclosureGroup("Technical Details", isExpanded: $showTechnicalDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Auto-Delete After Transfer") {
                            if let autoDel = store.autoDeleteAfterTransfer {
                                Text(autoDel ? "Enabled" : "Off (Keep Files)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(autoDel ? .orange : .green)
                            } else {
                                Text("—")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        LabeledContent("Common Register") {
                            Text(store.txCommonHex.isEmpty ? "—" : store.txCommonHex)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        LabeledContent("Extended Register") {
                            Text(store.txMoreHex.isEmpty ? "—" : store.txMoreHex)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .disclosureGroupStyle(WholeRowDisclosureGroupStyle())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Mic Settings")
    }

    private func profileCardLabel(preset: AudioProfilePreset, active: Bool, pending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if pending {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: active ? "checkmark.circle.fill" : preset.icon)
                        .font(.caption.weight(.semibold))
                }
                Text(preset.name)
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
            }
            Text(preset.subtitle)
                .font(.caption2)
                .foregroundStyle(active ? .white.opacity(0.85) : .secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldToggleRow(_ title: String, field: String, isOn: Binding<Bool>) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if store.isFieldPending(field) {
                    ProgressView().controlSize(.mini)
                }
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!canWrite || store.isFieldPending(field))
            }
        } label: {
            Text(title)
        }
    }

    private var offlineConnectionRow: some View {
        HStack(spacing: 12) {
            Image(systemName: store.usbVolumeName != nil ? "externaldrive.fill.badge.checkmark" : "antenna.radiowaves.left.and.right.slash")
                .font(.title2)
                .foregroundStyle(store.usbVolumeName != nil ? Color.teal : Color.secondary)

            VStack(alignment: .leading, spacing: 3) {
                if let usb = store.usbVolumeName {
                    Text("Plugged in via USB-C (\(usb))")
                        .font(.subheadline.weight(.semibold))
                    Text("Wireless controls sleep while USB storage is mounted. Unplug USB-C to adjust live microphone settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Microphone Disconnected")
                        .font(.subheadline.weight(.semibold))
                    Text("Turn on your Mic Pro and connect over Bluetooth to adjust settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if store.usbVolumeName != nil {
                Button("Browse Recordings") {
                    store.recordingTransport = "usb"
                    store.selectedSection = .recordings
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            } else {
                Button(store.handoffSuppressed ? "Return to Mac" : "Connect") {
                    if store.handoffSuppressed {
                        store.toggleDeviceHandoff(from: .studio)
                    } else {
                        store.toggleBluetoothConnection(from: .studio)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.busy)
            }
        }
        .padding(.vertical, 4)
    }

    private func commonBoolBinding(_ keyPath: KeyPath<TXCommonState, Bool>, field: String) -> Binding<Bool> {
        Binding(
            get: { store.txCommon?[keyPath: keyPath] ?? false },
            set: { newVal in
                guard store.txCommon?[keyPath: keyPath] != newVal else { return }
                store.setTXSetting(group: .txCommon, field: field, value: newVal ? "on" : "off")
            }
        )
    }

    private func commonStringBinding(_ keyPath: KeyPath<TXCommonState, String>, field: String) -> Binding<String> {
        Binding(
            get: { store.txCommon?[keyPath: keyPath] ?? "" },
            set: { newVal in
                guard store.txCommon?[keyPath: keyPath] != newVal else { return }
                store.setTXSetting(group: .txCommon, field: field, value: newVal)
            }
        )
    }

    private func moreBoolBinding(_ keyPath: KeyPath<TXMoreState, Bool>, field: String) -> Binding<Bool> {
        Binding(
            get: { store.txMore?[keyPath: keyPath] ?? false },
            set: { newVal in
                guard store.txMore?[keyPath: keyPath] != newVal else { return }
                store.setTXSetting(group: .txMore, field: field, value: newVal ? "on" : "off")
            }
        )
    }

    private func moreStringBinding(_ keyPath: KeyPath<TXMoreState, String>, field: String) -> Binding<String> {
        Binding(
            get: { store.txMore?[keyPath: keyPath] ?? "" },
            set: { newVal in
                guard store.txMore?[keyPath: keyPath] != newVal else { return }
                store.setTXSetting(group: .txMore, field: field, value: newVal)
            }
        )
    }
}
