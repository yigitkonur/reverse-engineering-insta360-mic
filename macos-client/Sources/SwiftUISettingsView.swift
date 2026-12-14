import SwiftUI

struct SwiftUISettingsView: View {
    @Bindable var store: MicProStore
    @State private var showTechnicalDetails = false

    /// Stays responsive during rapid consecutive clicks thanks to optimistic state + coalescing queue.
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

            if store.bluetoothConnected && store.port10Authorized {
                Section("Sound Profiles") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(AudioProfilePreset.all) { preset in
                            Button {
                                store.applyAudioPreset(preset)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: preset.icon)
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(preset.name)
                                            .font(.caption.weight(.semibold))
                                        Text(preset.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!canWrite)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let common = store.txCommon {
                Section("Sound & Noise Canceling") {
                    Toggle("Mute Microphone", isOn: commonBoolBinding(\.mute, field: "mute"))
                        .disabled(!canWrite)

                    LabeledContent("Input Gain") {
                        HStack(spacing: 10) {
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
                            .disabled(!canWrite)
                        }
                    }

                    Picker("Noise Canceling", selection: commonStringBinding(\.noiseReduction, field: "noise_reduction")) {
                        Text("Off").tag("off")
                        Text("Low").tag("weak")
                        Text("High").tag("strong")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canWrite || store.isSuperPointingActive)

                    if store.isSuperPointingActive {
                        Label("Noise Canceling is managed automatically while Pickup Pattern is set to Directional (Super Pointing).", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("Voice Tone", selection: commonStringBinding(\.tone, field: "tone")) {
                        Text("Natural").tag("normal")
                        Text("Warm").tag("full")
                        Text("Bright").tag("bright")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canWrite)

                    Toggle("Voice Clarity Boost (Pure Vocals)", isOn: commonBoolBinding(\.pureVocals, field: "pure_vocals"))
                        .disabled(!canWrite)
                }
            }

            if store.txMore != nil {
                Section("Pickup & On-Device Recording") {
                    if store.txCommon != nil {
                        Toggle("Record Backup on Transmitter", isOn: commonBoolBinding(\.recording, field: "recording"))
                            .disabled(!canWrite)
                    }

                    Picker("Pickup Pattern", selection: moreStringBinding(\.soundDirection, field: "sound_direction")) {
                        Text("All Directions (Omni)").tag("omnidirectional")
                        Text("Front Only").tag("front")
                        Text("Front & Back").tag("front_and_back")
                        Text("Directional (Super Pointing)").tag("super_pointing")
                    }
                    .disabled(!canWrite)

                    Picker("Automatic Leveling (Auto Gain)", selection: moreStringBinding(\.autoGain, field: "auto_gain")) {
                        Text("Off").tag("off")
                        Text("Standard").tag("auto")
                        Text("Dynamic").tag("dynamic")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canWrite)

                    Toggle("Low-Cut Wind Filter", isOn: moreBoolBinding(\.lowCut, field: "low_cut"))
                        .disabled(!canWrite)

                    Toggle("32-Bit Float Backup (USB-C)", isOn: moreBoolBinding(\.bit32Float, field: "bit_32_float"))
                        .disabled(!canWrite)

                    Toggle("Stereo Backup Recording", isOn: moreBoolBinding(\.internalRecordStereo, field: "internal_record_stereo"))
                        .disabled(!canWrite)

                    Toggle("Loop Recording", isOn: moreBoolBinding(\.loopRecording, field: "loop_recording"))
                        .disabled(!canWrite)

                    Picker("Saved Tracks", selection: moreStringBinding(\.recordFileType, field: "record_file_type")) {
                        Text("Original Track Only").tag("original")
                        Text("Original + Processed Track").tag("original_and_processed")
                    }
                    .disabled(!canWrite)
                }

                Section("Buttons, Lights & Haptics") {
                    Toggle("Status Lights", isOn: moreBoolBinding(\.led, field: "led"))
                        .disabled(!canWrite)
                    Toggle("Vibration Feedback", isOn: moreBoolBinding(\.vibration, field: "vibration"))
                        .disabled(!canWrite)
                    Toggle("Lock Physical Buttons", isOn: moreBoolBinding(\.disableButtons, field: "disable_buttons"))
                        .disabled(!canWrite)
                    Toggle("Auto Power Off When Idle", isOn: moreBoolBinding(\.autoPowerOff, field: "auto_power_off"))
                        .disabled(!canWrite)

                    Picker("Side Button Shortcut", selection: moreStringBinding(\.powerButton, field: "power_button")) {
                        Text("Record, then Noise Canceling").tag("record_then_noise_reduction")
                        Text("Noise Canceling, then Record").tag("noise_reduction_then_record")
                    }
                    .disabled(!canWrite)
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
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Mic Settings")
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
                        store.toggleDeviceHandoff()
                    } else {
                        store.toggleBluetoothConnection()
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
