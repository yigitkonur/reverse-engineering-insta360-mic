import SwiftUI

struct SwiftUISettingsView: View {
    @Bindable var store: MicProStore

    private var canWrite: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.busy
    }

    var body: some View {
        VStack(spacing: 0) {
            topStatusBar
            Divider()
            Form {
                if !store.port10Authorized || store.waitingForPowerButton {
                    Section {
                        authorizationRow
                    }
                }

                if store.port10Authorized {
                    Section("Quick Audio Profiles") {
                        HStack(spacing: 8) {
                            ForEach(AudioProfilePreset.all) { preset in
                                Button {
                                    store.applyAudioPreset(preset)
                                } label: {
                                    Label(preset.name, systemImage: preset.icon)
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!canWrite)
                            }
                        }
                    }
                }

                if let common = store.txCommon {
                    Section("Audio & Voice (TX Common · 0x1000)") {
                        Toggle("Onboard Recording", isOn: commonBoolBinding(\.recording, field: "recording"))
                            .disabled(!canWrite)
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

                        Picker("AI Noise Reduction", selection: commonStringBinding(\.noiseReduction, field: "noise_reduction")) {
                            Text("Off").tag("off")
                            Text("Weak").tag("weak")
                            Text("Strong").tag("strong")
                        }
                        .pickerStyle(.segmented)
                        .disabled(!canWrite || store.isSuperPointingActive)

                        if store.isSuperPointingActive {
                            Label("AI Noise Reduction is locked by TX firmware while Sound Pickup Direction is 'Super Pointing'.", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }

                        Toggle("Pure Vocals", isOn: commonBoolBinding(\.pureVocals, field: "pure_vocals"))
                            .disabled(!canWrite)

                        Picker("Voice Tone", selection: commonStringBinding(\.tone, field: "tone")) {
                            Text("Normal").tag("normal")
                            Text("Full").tag("full")
                            Text("Bright").tag("bright")
                        }
                        .pickerStyle(.segmented)
                        .disabled(!canWrite)
                    }
                }

                if store.txMore != nil {
                    Section("Pickup & Internal Recording (TX More · 0x1012)") {
                        Toggle("32-Bit Float Recording", isOn: moreBoolBinding(\.bit32Float, field: "bit_32_float"))
                            .disabled(!canWrite)
                        Toggle("Internal Stereo Recording", isOn: moreBoolBinding(\.internalRecordStereo, field: "internal_record_stereo"))
                            .disabled(!canWrite)
                        Toggle("Loop Recording", isOn: moreBoolBinding(\.loopRecording, field: "loop_recording"))
                            .disabled(!canWrite)

                        Picker("Record File Type", selection: moreStringBinding(\.recordFileType, field: "record_file_type")) {
                            Text("Original Only").tag("original")
                            Text("Original + Processed").tag("original_and_processed")
                        }
                        .disabled(!canWrite)

                        Toggle("Low-Cut Filter", isOn: moreBoolBinding(\.lowCut, field: "low_cut"))
                            .disabled(!canWrite)

                        Picker("Auto Gain", selection: moreStringBinding(\.autoGain, field: "auto_gain")) {
                            Text("Off").tag("off")
                            Text("Auto").tag("auto")
                            Text("Dynamic").tag("dynamic")
                        }
                        .pickerStyle(.segmented)
                        .disabled(!canWrite)

                        Picker("Sound Pickup Direction", selection: moreStringBinding(\.soundDirection, field: "sound_direction")) {
                            Text("Omnidirectional").tag("omnidirectional")
                            Text("Front").tag("front")
                            Text("Front & Back").tag("front_and_back")
                            Text("Super Pointing").tag("super_pointing")
                        }
                        .disabled(!canWrite)
                    }

                    Section("Hardware & Controls (TX More · 0x1012)") {
                        Picker("Power Button Behavior", selection: moreStringBinding(\.powerButton, field: "power_button")) {
                            Text("Record → Noise Reduction").tag("record_then_noise_reduction")
                            Text("Noise Reduction → Record").tag("noise_reduction_then_record")
                        }
                        .disabled(!canWrite)

                        Toggle("Disable Hardware Buttons (Child Lock)", isOn: moreBoolBinding(\.disableButtons, field: "disable_buttons"))
                            .disabled(!canWrite)
                        Toggle("Haptic Vibration Feedback", isOn: moreBoolBinding(\.vibration, field: "vibration"))
                            .disabled(!canWrite)
                        Toggle("Status LEDs", isOn: moreBoolBinding(\.led, field: "led"))
                            .disabled(!canWrite)
                        Toggle("Auto Power Off", isOn: moreBoolBinding(\.autoPowerOff, field: "auto_power_off"))
                            .disabled(!canWrite)
                    }
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No TX settings snapshot loaded yet.")
                                .font(.headline)
                            Text("Authorize Port 10 once with a single power-button tap, or click Refresh Settings above to read all 18 hardware fields.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Protocol Safety & Wire Snapshot") {
                    LabeledContent("TX Common (0x1000)") {
                        Text(store.txCommonHex.isEmpty ? "Not read yet" : store.txCommonHex)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    LabeledContent("TX More (0x1012)") {
                        Text(store.txMoreHex.isEmpty ? "Not read yet" : store.txMoreHex)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    LabeledContent("Auto-Delete After Transfer (0x1017)") {
                        if let autoDel = store.autoDeleteAfterTransfer {
                            Text(autoDel ? "ON" : "OFF (Safe)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(autoDel ? .orange : .green)
                        } else {
                            Text("Read on refresh")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Every write uses an 8-step guarded whole-group transaction: preflight read, byte diff, commit guard, write 0x1015, and exact postflight readback verification.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .navigationTitle("TX Settings")
    }

    private var topStatusBar: some View {
        HStack(spacing: 12) {
            Label(
                store.port10Authorized ? "Port 10 Authorized · Writable" : "Port 10 Locked · Tap Authorize",
                systemImage: store.port10Authorized ? "checkmark.shield.fill" : "lock.shield"
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(store.port10Authorized ? .green : .orange)

            if let feedback = store.lastSettingFeedback {
                Text("·  \(feedback)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if store.port10Active {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                store.refreshTXSettings()
            } label: {
                Label("Refresh 18 Settings", systemImage: "arrow.clockwise")
            }
            .disabled(store.busy || !store.primaryControlAvailable)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var authorizationRow: some View {
        HStack(spacing: 12) {
            Image(systemName: store.waitingForPowerButton ? "hand.tap.fill" : "key.fill")
                .font(.title2)
                .foregroundStyle(store.waitingForPowerButton ? .blue : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.waitingForPowerButton ? "Press your Mic Pro TX Power Button once now…" : "One-Time Port 10 Physical Authorization")
                    .font(.headline)
                Text(store.waitingForPowerButton ? store.port10StatusMessage : "Required by TX firmware before reading or modifying all 18 settings over Bluetooth.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.waitingForPowerButton {
                Button("Cancel") { store.cancelPort10() }
            } else {
                Button("Authorize via Power Button") { store.startPort10Authorize() }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy || !store.primaryControlAvailable)
            }
        }
        .padding(.vertical, 4)
    }

    private func commonBoolBinding(_ keyPath: KeyPath<TXCommonState, Bool>, field: String) -> Binding<Bool> {
        Binding(
            get: { store.txCommon?[keyPath: keyPath] ?? false },
            set: { newValue in
                guard store.txCommon?[keyPath: keyPath] != newValue else { return }
                store.setTXSetting(group: .txCommon, field: field, value: newValue ? "on" : "off")
            }
        )
    }

    private func commonStringBinding(_ keyPath: KeyPath<TXCommonState, String>, field: String) -> Binding<String> {
        Binding(
            get: { store.txCommon?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard store.txCommon?[keyPath: keyPath] != newValue else { return }
                store.setTXSetting(group: .txCommon, field: field, value: newValue)
            }
        )
    }

    private func moreBoolBinding(_ keyPath: KeyPath<TXMoreState, Bool>, field: String) -> Binding<Bool> {
        Binding(
            get: { store.txMore?[keyPath: keyPath] ?? false },
            set: { newValue in
                guard store.txMore?[keyPath: keyPath] != newValue else { return }
                store.setTXSetting(group: .txMore, field: field, value: newValue ? "on" : "off")
            }
        )
    }

    private func moreStringBinding(_ keyPath: KeyPath<TXMoreState, String>, field: String) -> Binding<String> {
        Binding(
            get: { store.txMore?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard store.txMore?[keyPath: keyPath] != newValue else { return }
                store.setTXSetting(group: .txMore, field: field, value: newValue)
            }
        )
    }
}
