import AppKit
import SwiftUI

struct SwiftUIAudio48kView: View {
    @Bindable var store: MicProStore
    @State private var showStreamDiagnostics = false
    @State private var selectedClipURL: URL?

    private var activePlayerURL: URL? {
        selectedClipURL ?? store.playingTakeURL ?? store.lc3LastSavedURL ?? store.lc3RecentTakes.first?.url
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                headerBanner

                if !store.bluetoothConnected, let usb = store.usbVolumeName {
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive.fill.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Plugged in via USB-C (\(usb))")
                                .font(.subheadline.weight(.semibold))
                            Text("Unplug USB-C to stream wireless 48 kHz audio over Bluetooth.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                } else if store.isMicActiveInOtherApp && !store.lc3Active {
                    HStack(spacing: 12) {
                        Image(systemName: "mic.badge.exclamationmark")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone Is Active in \(store.activeMicClientSummary)")
                                .font(.subheadline.weight(.semibold))
                            Text("Pause audio in \(store.activeMicClientSummary) before starting 48 kHz HD mode, or switch it to the Virtual Microphone below.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(13)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                }

                liveMeterCard

                virtualMicCard

                HStack(alignment: .top, spacing: 12) {
                    liveMonitorCard
                    recordAndListenCard
                }

                if let clipURL = activePlayerURL {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Clip Playback")
                            .font(.subheadline.weight(.semibold))
                        SwiftUIWaveformPlayer(store: store, url: clipURL)
                    }
                }

                if !store.lc3RecentTakes.isEmpty {
                    recentTakesCard
                }
            }
            .padding(16)
        }
        .navigationTitle("HD Audio")
        .onChange(of: store.lc3LastSavedURL) { _, newURL in
            if let newURL {
                selectedClipURL = newURL
            }
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text("Studio-Quality 48 kHz Wireless Audio")
                    .font(.headline)
                Text("Stream or record full-bandwidth 48 kHz voice with onboard noise canceling directly over Bluetooth — no USB receiver required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !store.liblc3Available {
                Text("Codec Missing")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var liveMeterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    store.lc3Opening
                        ? "Connecting HD Audio…"
                        : store.lc3Active
                            ? (store.lc3Mode == .recording ? "Recording 48 kHz WAV" : "HD Live Monitor Active")
                            : "Signal Level",
                    systemImage: store.lc3Active ? "dot.radiowaves.left.and.right" : "waveform"
                )
                .font(.headline)
                .foregroundStyle(store.lc3Active ? (store.lc3Mode == .recording ? Color.red : Color.accentColor) : Color.primary)

                Spacer()

                if store.lc3Opening {
                    ProgressView()
                        .controlSize(.mini)
                } else if store.lc3Active {
                    Text(elapsedLabel)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(store.lc3Mode == .recording ? Color.red : Color.accentColor)
                }

                Text(
                    store.lc3Opening
                        ? "Connecting"
                        : store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3RMSDB) : "Idle"
                )
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
            }

            Canvas { context, size in
                let bars = store.lc3LevelHistory
                let count = max(1, bars.count)
                let spacing: CGFloat = 3
                let barWidth = max(2, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
                for (index, level) in bars.enumerated() {
                    let clamped = max(0.04, min(1.0, level))
                    let barHeight = size.height * clamped
                    let x = CGFloat(index) * (barWidth + spacing)
                    let y = (size.height - barHeight) / 2
                    let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
                    let color: Color = !store.lc3Active ? Color.secondary.opacity(0.22)
                        : clamped > 0.85 ? .red
                        : clamped > 0.60 ? .orange
                        : .green
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                }
            }
            .frame(height: 36)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                store.lc3Active
                    ? String(format: "48 kilohertz audio level meter, %.1f decibels", store.lc3RMSDB)
                    : "48 kilohertz audio level meter, idle"
            )

            if let err = store.lc3LastError {
                HStack(spacing: 8) {
                    Label(err, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if !store.lc3Active && store.sppPort12Available && store.liblc3Available {
                        Button("Retry") {
                            store.retryLastLC3Action()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                    }

                    Button {
                        store.dismissLC3Error()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss message")
                    .accessibilityLabel("Dismiss HD audio message")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            DisclosureGroup("Stream Details", isExpanded: $showStreamDiagnostics) {
                HStack(spacing: 18) {
                    metricCell("Average", store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3RMSDB) : "—")
                    metricCell("Peak", store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3PeakDB) : "—")
                    metricCell("Frames", "\(store.lc3Frames)")
                    metricCell("Packet Errors", "\(store.lc3CrcErrors + store.lc3DecodeErrors)")
                }
                .padding(.top, 4)
            }
            .disclosureGroupStyle(WholeRowDisclosureGroupStyle())
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    // MARK: - Native Core Audio Process Tap Virtual Microphone (macOS 14.2+)

    private var virtualMicCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: store.virtualMicActive ? "mic.badge.plus" : "mic.and.signal.meter")
                    .font(.title3)
                    .foregroundStyle(store.virtualMicActive ? Color.green : Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Virtual Microphone for Zoom, Meet & OBS")
                            .font(.headline)
                        Text(store.virtualMicActive ? "Active" : "Native Core Audio Tap")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(store.virtualMicActive ? Color.green : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                (store.virtualMicActive ? Color.green : Color.secondary).opacity(0.14),
                                in: Capsule()
                            )
                    }
                    Text(
                        store.virtualMicActive
                            ? "Select “\(CoreAudioVirtualMic.aggregateName)” as your microphone in Zoom, Google Meet, Chrome, Discord, or OBS."
                            : "Exposes your 48 kHz wireless stream as “\(CoreAudioVirtualMic.aggregateName)” using Apple’s built-in Core Audio Taps API — no virtual cable driver required."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if store.virtualMicActive {
                    Button(role: .destructive) {
                        store.disableVirtualMic()
                    } label: {
                        Label("Turn Off", systemImage: "stop.circle.fill")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        store.enableVirtualMic()
                    } label: {
                        Label("Enable Virtual Mic", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.virtualMicSupported || !store.sppPort12Available || !store.liblc3Available)
                }
            }

            if store.virtualMicActive {
                HStack(spacing: 12) {
                    Toggle("Also hear myself in headphones", isOn: Binding(
                        get: { store.virtualMicHearInHeadphones },
                        set: { store.setVirtualMicHearInHeadphones($0) }
                    ))
                    .font(.caption)
                    .help("Off keeps local speakers silent so apps receive your 48 kHz voice with zero echo.")

                    Spacer()

                    if store.selectedInputUID != CoreAudioVirtualMic.aggregateUID {
                        Button("Set as Mac Default Input") {
                            store.setVirtualMicAsMacDefaultInput()
                        }
                        .controlSize(.small)
                    } else {
                        Label("Mac Default Input", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
                .padding(.top, 2)
            }

            if let vmErr = store.virtualMicError {
                HStack(spacing: 8) {
                    Label(vmErr, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("Open System Settings…") {
                        store.openSystemAudioPrivacySettings()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(
            store.virtualMicActive
                ? Color.green.opacity(0.06)
                : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    store.virtualMicActive
                        ? Color.green.opacity(0.35)
                        : Color(nsColor: .separatorColor).opacity(0.5),
                    lineWidth: 1
                )
        )
    }

    private var liveMonitorCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("HD Live Monitor", systemImage: "headphones")
                .font(.headline)
            Text("Hear your live 48 kHz voice in headphones. Switch playback outputs anytime without dropping Bluetooth.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Playback Output")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Playback Output", selection: Binding(
                    get: { store.lc3MonitorOutputUID },
                    set: { uid in store.selectMonitorOutput(uid: uid) }
                )) {
                    Text("System Default Output").tag("")
                    ForEach(store.outputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 4)

            if store.lc3Active && store.lc3Mode == .monitoring {
                Button(role: .destructive) {
                    store.stopLC3Session()
                } label: {
                    if store.lc3Opening {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Connecting…")
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label("Stop Live Monitor", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                Button {
                    store.startLC3Monitor(from: .studio)
                } label: {
                    Label("Start Live Monitor", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.lc3Active || !store.liblc3Available || !store.sppPort12Available)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private var recordAndListenCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Quick 48 kHz Recorder", systemImage: "record.circle")
                .font(.headline)
            Text("Capture a clean 48 kHz WAV clip directly on your Mac to audition voice tone and room acoustics.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Clip Length")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Clip Length", selection: $store.lc3RecordDurationSeconds) {
                    Text("5s").tag(5)
                    Text("10s").tag(10)
                    Text("30s").tag(30)
                    Text("Manual").tag(0)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(store.lc3Active)
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Auto-play finished clip", isOn: $store.autoPlayTestClip)
                    .font(.caption)
                Toggle("Listen in headphones while recording", isOn: $store.lc3MonitorWhileRecording)
                    .font(.caption)
                    .disabled(store.lc3Active)
            }

            if store.lc3Active && store.lc3Mode == .recording {
                Button(role: .destructive) {
                    store.stopLC3Session()
                } label: {
                    if store.lc3Opening {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Connecting…")
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label("Stop Recording", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                Button {
                    store.startLC3Recording(from: .studio)
                } label: {
                    Label(
                        store.lc3RecordDurationSeconds > 0
                            ? "Record \(store.lc3RecordDurationSeconds)s Clip"
                            : "Start Recording",
                        systemImage: "record.circle.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.lc3Active || !store.liblc3Available || !store.sppPort12Available)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private var recentTakesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Saved 48 kHz Clips", systemImage: "waveform.path")
                    .font(.headline)
                Spacer()
                Button {
                    store.refreshRecentTakes()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh clips")
                .accessibilityLabel("Refresh saved 48 kHz clips")
            }

            ForEach(store.lc3RecentTakes.prefix(5)) { take in
                let isSelected = activePlayerURL == take.url
                let isPlaying = store.playingTakeURL == take.url && store.isAudioPlaying
                HStack(spacing: 10) {
                    Button {
                        selectedClipURL = take.url
                        store.wavPlayer.toggle(url: take.url)
                    } label: {
                        Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(isPlaying ? Color.red : Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help(isPlaying ? "Pause clip" : "Play clip")
                    .accessibilityLabel(isPlaying ? "Pause \(take.name)" : "Play \(take.name)")

                    VStack(alignment: .leading, spacing: 1) {
                        Text(take.name)
                            .font(.caption.monospaced().weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        Text(MicStyle.bytes(take.sizeBytes))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedClipURL = take.url
                    }

                    Spacer()

                    Button("Show in Finder") {
                        store.revealInFinder(take.url)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(isSelected ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private var elapsedLabel: String {
        if let target = store.lc3TargetDuration {
            return String(format: "%.1fs / %.0fs", store.lc3Elapsed, target)
        }
        return String(format: "%.1fs", store.lc3Elapsed)
    }

    private func metricCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
