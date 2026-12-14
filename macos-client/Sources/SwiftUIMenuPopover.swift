import SwiftUI

struct MicProMenuPopoverView: View {
    @Bindable var store: MicProStore
    let onOpenStudio: (StudioSection?) -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top device status strip
            HStack(spacing: 12) {
                MicHardwareSilhouetteView(
                    preview: store.deviceVerifiedWallpaper,
                    connected: store.bluetoothConnected,
                    recording: store.internalRecording,
                    size: 62
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Mic Pro \(store.serialSuffix)")
                            .font(.headline)
                        Spacer()
                        let batt = store.sppBatteryPercent ?? store.batteryPercent
                        Text(batt.map { "\($0)%" } ?? "—")
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    Text(
                        store.bluetoothConnected
                            ? (store.sppBatteryPercent != nil ? "Live SPP · \(store.chargingLabel)" : (store.batteryIsCached ? "Connected · Cached battery" : store.chargingLabel))
                            : (store.handoffSuppressed ? "Handed off to Phone" : "Bluetooth Disconnected")
                    )
                    .font(.caption)
                    .foregroundStyle(store.bluetoothConnected ? Color.green : Color.secondary)
                    .lineLimit(1)

                    Text(store.activityText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Divider()

            // Quick 48 kHz LC3 HD Audio strip
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("48 kHz LC3 HD Audio", systemImage: "waveform.badge.mic")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    Spacer()
                    if store.lc3Active {
                        Text(String(format: "%.1f dB", store.lc3RMSDB))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                HStack(spacing: 8) {
                    if store.lc3Active {
                        Button(role: .destructive) {
                            store.stopLC3Session()
                        } label: {
                            Label("Stop 48 kHz", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                    } else {
                        Button {
                            store.startLC3Monitor()
                        } label: {
                            Label("Live Monitor", systemImage: "headphones")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .disabled(store.busy || !store.liblc3Available || !store.sppPort12Available)

                        Button {
                            store.lc3RecordDurationSeconds = 5
                            store.startLC3Recording()
                        } label: {
                            Label("Rec 5s WAV", systemImage: "record.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .disabled(store.busy || !store.liblc3Available || !store.sppPort12Available)
                    }
                }
            }

            // Independent macOS Audio Routing pickers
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

            Divider()

            // Quick tactile & navigation shortcuts
            HStack(spacing: 6) {
                Button {
                    store.triggerVibrate()
                } label: {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                }
                .help("Vibrate Mic Pro once")
                .disabled(store.busy || !store.primaryControlAvailable)

                Button {
                    store.triggerBlink()
                } label: {
                    Image(systemName: "lightbulb.fill")
                }
                .help("Flash status LEDs")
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
                        .frame(maxWidth: .infinity)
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
        .padding(14)
        .frame(width: 344)
    }
}
