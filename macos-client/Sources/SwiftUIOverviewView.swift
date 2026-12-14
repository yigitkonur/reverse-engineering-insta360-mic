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
                        Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Audio Link Needs Refresh")
                                .font(.subheadline.weight(.semibold))
                            Text("The wireless command channel stopped responding. Refresh the Bluetooth connection to restore full microphone audio and controls.")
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

            if store.isMicActiveInOtherApp {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "mic.badge.exclamationmark")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone Active in \(store.activeMicClientSummary)")
                                .font(.subheadline.weight(.medium))
                            Text("Settings and E-Ink updates remain safe while you speak. Disruptive actions ask before pausing your live audio.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if store.bluetoothConnected && store.port10Authorized, let common = store.txCommon {
                Section("Quick Controls") {
                    LabeledContent("Input Gain") {
                        HStack(spacing: 10) {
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
                            .disabled(!canInteractTX)
                        }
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
                    .pickerStyle(.segmented)
                    .disabled(!canInteractTX || store.isSuperPointingActive)

                    LabeledContent("Sound Profile") {
                        HStack(spacing: 6) {
                            ForEach(AudioProfilePreset.all) { preset in
                                Button {
                                    store.applyAudioPreset(preset)
                                } label: {
                                    Text(shortPresetName(preset))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!canInteractTX)
                                .help(preset.subtitle)
                            }
                        }
                    }
                }
            }

            Section("Audio Routing") {
                LabeledContent("Mac Input") {
                    FullWidthAudioMenuPicker(
                        label: "Mac Input",
                        selectedID: store.selectedInputUID,
                        options: store.inputDevices.map { AudioMenuOption(id: $0.uid, title: $0.name) },
                        disabled: store.busy
                    ) { uid in
                        store.selectSystemAudio(uid: uid, direction: .input)
                    }
                    .frame(maxWidth: 320)
                }

                LabeledContent("Mac Output") {
                    FullWidthAudioMenuPicker(
                        label: "Mac Output",
                        selectedID: store.selectedOutputUID,
                        options: store.outputDevices.map { AudioMenuOption(id: $0.uid, title: $0.name) },
                        disabled: store.busy
                    ) { uid in
                        store.selectSystemAudio(uid: uid, direction: .output)
                    }
                    .frame(maxWidth: 320)
                }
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
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .frame(width: 140)
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button {
                                store.toggleBluetoothConnection()
                            } label: {
                                Label(store.bluetoothConnected ? "Disconnect Bluetooth" : "Connect Bluetooth", systemImage: "bolt.horizontal.circle")
                            }
                            .disabled(store.busy || store.handoffSuppressed || (!store.bluetoothConnected && store.usbVolumeName != nil))

                            Button {
                                store.toggleDeviceHandoff()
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
                    .padding(.top, 8)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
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
                    Text(store.serialSuffix)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(heroStatusColor)
                        .frame(width: 8, height: 8)
                    Text(heroStatusSummary)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(store.txCommon?.mute == true && store.bluetoothConnected ? Color.red : Color.secondary)
                }

                // Direct quick actions right inside the hero header
                HStack(spacing: 8) {
                    if store.bluetoothConnected, store.port10Authorized, let common = store.txCommon {
                        Button {
                            store.setTXSetting(group: .txCommon, field: "mute", value: common.mute ? "off" : "on")
                        } label: {
                            Label(common.mute ? "Muted" : "Mute", systemImage: common.mute ? "mic.slash.fill" : "mic.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(common.mute ? .red : .accentColor)
                        .controlSize(.small)
                        .disabled(!canInteractTX)

                        Button {
                            store.setTXSetting(group: .txCommon, field: "recording", value: common.recording ? "off" : "on")
                        } label: {
                            Label(common.recording ? "Recording" : "Record Backup", systemImage: common.recording ? "record.circle.fill" : "record.circle")
                        }
                        .buttonStyle(.bordered)
                        .tint(common.recording ? .red : nil)
                        .controlSize(.small)
                        .disabled(!canInteractTX)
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
                                store.toggleDeviceHandoff()
                            } else {
                                store.toggleBluetoothConnection()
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
            if store.txCommon?.mute == true { return .red }
            if store.lc3Active { return .blue }
            if store.isMicActiveInOtherApp { return .orange }
            return .green
        }
        if store.usbVolumeName != nil { return .teal }
        return .secondary.opacity(0.45)
    }

    private var heroStatusSummary: String {
        if store.bluetoothConnected {
            var parts: [String] = []
            if store.txCommon?.mute == true {
                parts.append("Microphone Muted")
            } else if store.lc3Active {
                parts.append("48 kHz HD Audio Active")
            } else {
                parts.append("Connected")
            }
            if let batt = store.batteryPercent {
                parts.append(store.powerConnected ? "Charging \(batt)%" : "\(batt)% Battery")
            }
            if store.internalRecording {
                parts.append("Recording Backup")
            }
            return parts.joined(separator: " · ")
        }
        if let usb = store.usbVolumeName {
            return "USB-C Drive Mounted (\(usb)) · Wireless audio paused while plugged in"
        }
        return store.handoffSuppressed ? "Paused for Phone Use" : "Disconnected"
    }

    private func shortPresetName(_ preset: AudioProfilePreset) -> String {
        switch preset.id {
        case "studio_bright": return "Studio"
        case "noisy_cafe": return "Noisy Room"
        case "podcast_natural": return "Podcast"
        case "field_32bit": return "32-Bit Field"
        default: return preset.name
        }
    }
}
