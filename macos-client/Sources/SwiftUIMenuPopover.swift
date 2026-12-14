import SwiftUI

struct MicProMenuPopoverView: View {
    @Bindable var store: MicProStore
    let onOpenStudio: (StudioSection?) -> Void
    let onQuit: () -> Void

    private var canWriteTX: Bool {
        store.bluetoothConnected && store.primaryControlAvailable && store.port10Authorized && !store.busy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection
            Divider()
            txCommandSection
            Divider()
            audioRoutingSection
            Divider()
            safeLC3MonitorSection
            footerSection
        }
        .padding(14)
        .frame(width: 364)
        .alert(
            store.pendingGuardedAction?.actionTitle ?? "Microphone In Use",
            isPresented: Binding(
                get: { store.pendingGuardedAction != nil },
                set: { if !$0 { store.cancelPendingGuardedAction() } }
            )
        ) {
            Button("Continue Anyway", role: .destructive) {
                store.confirmPendingGuardedAction()
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingGuardedAction()
            }
        } message: {
            Text("\(store.activeMicClientSummary) is currently capturing audio from Mic Pro.\n\n\(store.pendingGuardedAction?.warningDetail ?? "")")
        }
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            MicHardwareSilhouetteView(
                preview: store.deviceVerifiedWallpaper,
                connected: store.bluetoothConnected,
                recording: store.internalRecording,
                size: 64
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Mic Pro \(store.serialSuffix)")
                        .font(.headline)
                    if let fw = store.firmwareVersion {
                        Text(fw)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(store.batteryPercent.map { "\($0)%" } ?? "—")
                        .font(.title3.weight(.semibold).monospacedDigit())
                }

                Text(
                    store.bluetoothConnected
                        ? (store.batteryIsPort10Live ? "Port 10 live · \(store.chargingLabel)" : (store.batteryIsCached ? "Connected · Cached battery" : store.chargingLabel))
                        : (store.handoffSuppressed ? "Handed off to Phone" : "Bluetooth Disconnected")
                )
                .font(.caption)
                .foregroundStyle(store.bluetoothConnected ? Color.green : Color.secondary)
                .lineLimit(1)

                if store.isMicActiveInOtherApp {
                    Label("In use: \(store.activeMicClientSummary)", systemImage: "mic.badge.exclamationmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else {
                    Text(store.einkAutoSyncing ? "Syncing E-Ink display…" : "No app actively capturing mic")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var txCommandSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("TX Live Controls", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if store.port10Authorized {
                    Menu {
                        ForEach(AudioProfilePreset.all) { preset in
                            Button {
                                store.applyAudioPreset(preset)
                            } label: {
                                Text("\(preset.name) — \(preset.subtitle)")
                            }
                        }
                    } label: {
                        Label("Presets", systemImage: "sparkles")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!canWriteTX)
                }
            }

            if !store.port10Authorized {
                HStack(spacing: 8) {
                    Text(store.waitingForPowerButton ? "Press TX Power Button once…" : "Unlock live TX controls via Power Button")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if store.waitingForPowerButton {
                        Button("Cancel") { store.cancelPort10() }
                            .controlSize(.small)
                    } else {
                        Button("Authorize") { store.startPort10Authorize() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(store.busy || !store.primaryControlAvailable)
                    }
                }
            } else if let common = store.txCommon {
                // Row 1: Mute + Onboard Rec + Input Gain
                HStack(spacing: 8) {
                    Button {
                        store.setTXSetting(group: .txCommon, field: "mute", value: common.mute ? "off" : "on")
                    } label: {
                        Label(common.mute ? "Muted" : "Mute", systemImage: common.mute ? "mic.slash.fill" : "mic.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(common.mute ? .red : nil)
                    .controlSize(.small)
                    .disabled(!canWriteTX)

                    Button {
                        store.setTXSetting(group: .txCommon, field: "recording", value: common.recording ? "off" : "on")
                    } label: {
                        Label(common.recording ? "Rec ON" : "Onboard Rec", systemImage: common.recording ? "record.circle.fill" : "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(common.recording ? .red : nil)
                    .controlSize(.small)
                    .disabled(!canWriteTX)

                    HStack(spacing: 3) {
                        Button {
                            let next = max(-12, common.gainDB - 1)
                            if next != common.gainDB { store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(next)") }
                        } label: {
                            Image(systemName: "minus")
                        }
                        .controlSize(.small)
                        .disabled(!canWriteTX || common.gainDB <= -12)
                        .help("Decrease TX gain")

                        Text("\(common.gainDB >= 0 ? "+" : "")\(common.gainDB)dB")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .frame(width: 40)

                        Button {
                            let next = min(12, common.gainDB + 1)
                            if next != common.gainDB { store.setTXSetting(group: .txCommon, field: "gain_db", value: "\(next)") }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .controlSize(.small)
                        .disabled(!canWriteTX || common.gainDB >= 12)
                        .help("Increase TX gain")
                    }
                }

                // Row 2: AI Noise Reduction & Voice Tone
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.isSuperPointingActive ? "AI-NR (Locked: Super Pointing)" : "AI Noise Reduction")
                            .font(.caption2)
                            .foregroundStyle(store.isSuperPointingActive ? Color.orange : Color.secondary)
                        Picker("AI Noise Reduction", selection: Binding(
                            get: { common.noiseReduction },
                            set: { val in
                                guard val != common.noiseReduction else { return }
                                store.setTXSetting(group: .txCommon, field: "noise_reduction", value: val)
                            }
                        )) {
                            Text("Off").tag("off")
                            Text("Weak").tag("weak")
                            Text("Strong").tag("strong")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .disabled(!canWriteTX || store.isSuperPointingActive)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Voice Tone")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Picker("Voice Tone", selection: Binding(
                            get: { common.tone },
                            set: { val in
                                guard val != common.tone else { return }
                                store.setTXSetting(group: .txCommon, field: "tone", value: val)
                            }
                        )) {
                            Text("Norm").tag("normal")
                            Text("Full").tag("full")
                            Text("Bright").tag("bright")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .disabled(!canWriteTX)
                    }
                }
            } else {
                HStack {
                    Text("Loading TX settings…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Refresh") { store.refreshTXSettings() }
                        .controlSize(.small)
                        .disabled(store.busy || !store.primaryControlAvailable)
                }
            }
        }
    }

    private var audioRoutingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Input", selection: Binding(
                get: { store.selectedInputUID },
                set: { store.selectSystemAudio(uid: $0, direction: .input) }
            )) {
                ForEach(store.inputDevices, id: \.uid) { dev in
                    Text(dev.name).tag(dev.uid)
                }
            }
            .controlSize(.small)
            .disabled(store.busy)

            Picker("Output", selection: Binding(
                get: { store.selectedOutputUID },
                set: { store.selectSystemAudio(uid: $0, direction: .output) }
            )) {
                ForEach(store.outputDevices, id: \.uid) { dev in
                    Text(dev.name).tag(dev.uid)
                }
            }
            .controlSize(.small)
            .disabled(store.busy)
        }
    }

    private var safeLC3MonitorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("48 kHz LC3 Live Monitor", systemImage: "waveform.badge.mic")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()
                if store.lc3Active {
                    Text(store.lc3Packets > 0 ? String(format: "%.1f dB · %d fr", store.lc3RMSDB, store.lc3Frames) : "Waiting for stream…")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(store.lc3Packets > 0 ? Color.green : Color.orange)
                } else if store.isMicActiveInOtherApp {
                    Text("HFP active")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }

            HStack(spacing: 8) {
                if store.lc3Active {
                    Button(role: .destructive) {
                        store.stopLC3Session()
                    } label: {
                        Label("Stop 48 kHz Stream", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                } else {
                    Button {
                        store.startLC3Monitor()
                    } label: {
                        Label(
                            store.isMicActiveInOtherApp ? "Start Monitor (HFP Busy!)" : "Start Live 48 kHz Monitor",
                            systemImage: store.isMicActiveInOtherApp ? "exclamationmark.shield" : "headphones"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .disabled(store.busy || !store.liblc3Available || !store.sppPort12Available)
                }

                Button {
                    onOpenStudio(.audio48k)
                } label: {
                    Image(systemName: "waveform")
                }
                .controlSize(.small)
                .help("Open 48 kHz HD Audio Recorder & Meter in Studio")
            }
        }
    }

    private var footerSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    store.triggerBlink()
                } label: {
                    Label("Strobe", systemImage: "lightbulb.max.fill")
                }
                .controlSize(.small)
                .help("Flash status LEDs rapidly (4× burst) to locate mic")
                .disabled(store.busy || !store.primaryControlAvailable)

                Button {
                    store.triggerVibrate()
                } label: {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                }
                .controlSize(.small)
                .help(store.isSuperPointingActive ? "Unavailable while Super Pointing is active" : "Vibrate Mic Pro once")
                .disabled(store.busy || !store.primaryControlAvailable)

                Button {
                    onOpenStudio(.settings)
                } label: {
                    Label("18 Settings", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)

                Button {
                    onOpenStudio(.eink)
                } label: {
                    Label("E-Ink", systemImage: "photo")
                }
                .controlSize(.small)
            }

            Button {
                onOpenStudio(nil)
            } label: {
                Label("Open Mic Pro Studio  ⌃⌥M", systemImage: "macwindow")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            HStack {
                Button(store.bluetoothConnected ? "Disconnect" : "Connect") {
                    store.toggleBluetoothConnection()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(store.busy || store.handoffSuppressed)

                Spacer()

                Button("Quit") {
                    onQuit()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
