import SwiftUI

struct SwiftUIOverviewView: View {
    @Bindable var store: MicProStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroCard

                if store.isMicActiveInOtherApp {
                    micGuardBanner
                }

                if store.bluetoothConnected && (!store.port10Authorized || store.waitingForPowerButton) {
                    port10AuthorizationBanner
                }

                quickJumpRow

                if store.port10Authorized {
                    audioPresetsStrip
                }

                HStack(alignment: .top, spacing: 16) {
                    audioRoutingCard
                    tactileControlsCard
                }
            }
            .padding(22)
        }
        .navigationTitle("Overview")
    }

    private var heroCard: some View {
        HStack(spacing: 22) {
            ZStack(alignment: .bottomTrailing) {
                MicHardwareSilhouetteView(
                    preview: store.deviceVerifiedWallpaper,
                    connected: store.bluetoothConnected,
                    recording: store.internalRecording,
                    size: 132
                )
                if store.einkAutoSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Insta360 Mic Pro TX")
                        .font(.title2.weight(.semibold))
                    Text(store.serialSuffix)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    if let fw = store.firmwareVersion {
                        Text("FW \(fw)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    statusPill(
                        store.bluetoothConnected ? "Bluetooth Connected" : "Bluetooth Disconnected",
                        color: store.bluetoothConnected ? .green : .secondary,
                        icon: "dot.radiowaves.left.and.right"
                    )
                    statusPill(
                        store.primaryControlAvailable ? (store.port10Authorized ? "Port 10 Authorized" : "Port 10 Ready") : "Port 10 Offline",
                        color: store.port10Authorized ? .green : (store.primaryControlAvailable ? .orange : .secondary),
                        icon: store.port10Authorized ? "checkmark.shield.fill" : "lock.shield"
                    )
                    statusPill(
                        store.sppPort12Available && store.liblc3Available ? "48 kHz LC3 Ready" : "LC3 Unavailable",
                        color: store.sppPort12Available && store.liblc3Available ? .blue : .secondary,
                        icon: "waveform"
                    )
                    if let usb = store.usbVolumeName {
                        statusPill("USB: \(usb)", color: .teal, icon: "externaldrive.fill")
                    }
                }

                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(store.batteryPercent.map { "\($0)%" } ?? "—")
                                .font(.system(size: 32, weight: .semibold))
                                .monospacedDigit()
                            if store.powerConnected {
                                Image(systemName: "bolt.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                        Text(batterySubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()
                        .frame(height: 44)

                    VStack(alignment: .leading, spacing: 4) {
                        Label(store.activityText, systemImage: store.isMicActiveInOtherApp ? "mic.badge.exclamationmark" : "mic.fill")
                            .font(.subheadline)
                            .foregroundStyle(store.isMicActiveInOtherApp ? Color.orange : Color.primary)
                        Label(store.recordingStatusText, systemImage: store.internalRecording ? "record.circle.fill" : "record.circle")
                            .font(.caption)
                            .foregroundStyle(store.internalRecording ? Color.red : Color.secondary)
                        Text(store.handoffDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var batterySubtitle: String {
        if store.batteryIsPort10Live {
            return "Port 10 live (0x1005) · \(store.chargingLabel)"
        }
        if store.batteryIsCached {
            return "macOS cached · \(store.chargingLabel)"
        }
        return "\(store.batterySource ?? "Device") · \(store.chargingLabel)"
    }

    private var micGuardBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mic Guard Active · \(store.activeMicClientSummary) is capturing audio")
                    .font(.subheadline.weight(.semibold))
                Text("Port 10 settings & E-Ink stay safe, while disruptive actions (48 kHz LC3, Disconnect, Handoff) require explicit confirmation so your live audio isn't cut off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)
        )
    }

    private var port10AuthorizationBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: store.waitingForPowerButton ? "hand.tap.fill" : "key.radiowaves.forward.fill")
                .font(.title2)
                .foregroundStyle(store.waitingForPowerButton ? Color.blue : Color.orange)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(store.waitingForPowerButton ? "Press the TX Power Button Once Now" : "Unlock All 18 TX Settings & Auto-Sync E-Ink")
                    .font(.headline)
                Text(
                    store.waitingForPowerButton
                        ? store.port10StatusMessage
                        : "One physical power-button tap authorizes Port 10 without entering BLE pairing mode or dropping audio."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if store.waitingForPowerButton {
                ProgressView()
                    .controlSize(.small)
                Button("Cancel") {
                    store.cancelPort10()
                }
            } else {
                Button("Authorize via Power Button") {
                    store.startPort10Authorize()
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.busy || !store.primaryControlAvailable)
            }
        }
        .padding(14)
        .background(
            (store.waitingForPowerButton ? Color.blue : Color.orange).opacity(0.11),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder((store.waitingForPowerButton ? Color.blue : Color.orange).opacity(0.35), lineWidth: 1)
        )
    }

    private var quickJumpRow: some View {
        HStack(spacing: 12) {
            quickCard(
                title: "48 kHz HD Audio",
                subtitle: store.lc3Active ? "LIVE · \(store.lc3Frames) frames" : "48 kHz LC3 WAV & Live Monitor",
                icon: "waveform.badge.mic",
                tint: .blue
            ) {
                store.selectedSection = .audio48k
            }

            quickCard(
                title: "All 18 TX Settings",
                subtitle: store.txCommon != nil ? "Gain \(store.txCommon!.gainDB >= 0 ? "+" : "")\(store.txCommon!.gainDB) dB · NR \(store.txCommon!.noiseReduction)" : "Gain, AI-NR, 32-bit float, tone",
                icon: "slider.horizontal.3",
                tint: .purple
            ) {
                store.selectedSection = .settings
            }

            quickCard(
                title: "E-Ink Studio 2.0",
                subtitle: "\(store.backups.count) backups · Badges, QR & AI",
                icon: "photo.artframe",
                tint: .teal
            ) {
                store.selectedSection = .eink
            }
        }
    }

    private var audioPresetsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("One-Click Audio Profiles", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let active = store.activePresetName {
                    Text("Applying \(active)…")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }
            HStack(spacing: 10) {
                ForEach(AudioProfilePreset.all) { preset in
                    Button {
                        store.applyAudioPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(preset.name, systemImage: preset.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(preset.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.busy || !store.primaryControlAvailable)
                }
            }
        }
    }

    private func quickCard(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var audioRoutingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Independent Audio Routing", systemImage: "arrow.triangle.branch")
                .font(.headline)
            Text("Switch macOS default microphone without hijacking your speakers or AirPods.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Mac Input Device")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Mac Input Device", selection: Binding(
                    get: { store.selectedInputUID },
                    set: { store.selectSystemAudio(uid: $0, direction: .input) }
                )) {
                    ForEach(store.inputDevices, id: \.uid) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .disabled(store.busy)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Mac Output Device")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Mac Output Device", selection: Binding(
                    get: { store.selectedOutputUID },
                    set: { store.selectSystemAudio(uid: $0, direction: .output) }
                )) {
                    ForEach(store.outputDevices, id: \.uid) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .disabled(store.busy)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var tactileControlsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Find My Mic & Connection", systemImage: "dot.radiowaves.right")
                .font(.headline)
            Text("Rapid LED strobe flashes status lights unmistakably and restores original state automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    store.triggerBlink()
                } label: {
                    Label("Strobe (\(store.strobeCycles)×)", systemImage: "lightbulb.max.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.busy || !store.primaryControlAvailable)

                Button {
                    store.triggerVibrate()
                } label: {
                    Label("Vibrate", systemImage: "iphone.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .disabled(store.busy || !store.primaryControlAvailable)
                .help(store.isSuperPointingActive ? "Unavailable while Sound Pickup Direction is 'Super Pointing'" : "Trigger haptic cue via AI-NR toggle")
            }

            HStack(spacing: 10) {
                Text("Strobe bursts")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Strobe bursts", selection: $store.strobeCycles) {
                    Text("2×").tag(2)
                    Text("4× Rapid").tag(4)
                    Text("6× Long").tag(6)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            if store.isSuperPointingActive {
                Label("Vibrate cue unavailable while 'Super Pointing' locks AI-NR — use Rapid LED Strobe.", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    store.toggleBluetoothConnection()
                } label: {
                    Label(store.bluetoothConnected ? "Disconnect Mic" : "Connect Mic", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .disabled(store.busy || store.handoffSuppressed)

                Button {
                    store.toggleDeviceHandoff()
                } label: {
                    Label(store.handoffSuppressed ? "Return to Mac" : "Send to Phone", systemImage: "iphone")
                        .frame(maxWidth: .infinity)
                }
                .disabled(store.busy)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func statusPill(_ text: String, color: Color, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }
}
