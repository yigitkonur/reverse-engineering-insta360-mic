import AppKit
import SwiftUI

struct SwiftUIAudio48kView: View {
    @Bindable var store: MicProStore
    @State private var copiedBlackHoleCmd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                explainerHeader

                if store.isMicActiveInOtherApp {
                    hfpConflictWarningCard
                }

                liveMeterCard

                HStack(alignment: .top, spacing: 16) {
                    recordAndListenCard
                    liveMonitorBridgeCard
                }

                if !store.lc3RecentTakes.isEmpty {
                    recentTakesCard
                }
            }
            .padding(22)
        }
        .navigationTitle("48 kHz HD Audio")
    }

    private var explainerHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 4) {
                Text("Receiverless 48 kHz / 96 kbps LC3 Audio Engine")
                    .font(.headline)
                Text("Normal macOS Bluetooth recording uses 16 kHz HFP (telephony quality). This engine taps RFCOMM Port 12 directly, decodes 48 kHz LC3 with onboard AI Noise Reduction via liblc3, and records studio WAV or streams live.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                capabilityBadge(
                    store.liblc3Available ? "liblc3 Loaded" : "liblc3 Missing",
                    ok: store.liblc3Available
                )
                capabilityBadge(
                    store.sppPort12Available ? "RFCOMM Port 12 Ready" : "Port 12 Offline",
                    ok: store.sppPort12Available
                )
            }
        }
        .padding(14)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.blue.opacity(0.22), lineWidth: 1)
        )
    }

    private var hfpConflictWarningCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Classic Bluetooth HFP Busy: \(store.activeMicClientSummary)")
                    .font(.subheadline.weight(.semibold))
                Text("The Mic Pro TX DSP cannot run 16 kHz HFP and 48 kHz Port 12 LC3 at the same time. Pause \(store.activeMicClientSummary) (or switch its input to BlackHole 2ch) before starting 48 kHz recording/monitoring so frames stream cleanly without dropping audio.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var liveMeterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    store.lc3Active
                        ? (store.lc3Mode == .recording ? "LIVE RECORDING · 48 kHz LC3" : "LIVE MONITOR · 48 kHz LC3")
                        : "Live 48 kHz Signal Monitor",
                    systemImage: store.lc3Active ? "dot.radiowaves.left.and.right" : "waveform"
                )
                .font(.headline)
                .foregroundStyle(store.lc3Active ? (store.lc3Mode == .recording ? Color.red : Color.green) : Color.primary)

                Spacer()

                if store.lc3Active {
                    Text(elapsedLabel)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(store.lc3Mode == .recording ? Color.red : Color.green)
                }
                if let batt = store.batteryPercent {
                    Label("TX Battery \(batt)%", systemImage: "battery.75")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
                if let nr = store.lc3NoiseReduction {
                    let nrName = [0: "Off", 1: "Weak", 2: "Strong"][Int(nr)] ?? "\(nr)"
                    Label("On-Chip NR: \(nrName)", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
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
                    let color: Color = !store.lc3Active ? Color.secondary.opacity(0.25)
                        : clamped > 0.85 ? .red
                        : clamped > 0.60 ? .orange
                        : .green
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                }
            }
            .frame(height: 62)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                store.lc3Active
                    ? String(format: "48 kilohertz audio level meter, RMS %.1f decibels, peak %.1f decibels", store.lc3RMSDB, store.lc3PeakDB)
                    : "48 kilohertz audio level meter, idle"
            )

            HStack(spacing: 18) {
                metricCell("RMS Level", store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3RMSDB) : "—")
                metricCell("Peak Level", store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3PeakDB) : "—")
                metricCell("Session Peak", store.lc3Packets > 0 ? String(format: "%.1f dB", store.lc3OverallPeakDB) : "—")
                metricCell("LC3 Frames", "\(store.lc3Frames)")
                metricCell("CRC / Decode Err", "\(store.lc3CrcErrors) / \(store.lc3DecodeErrors)")
            }

            if let err = store.lc3LastError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var recordAndListenCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Record & Listen (48 kHz WAV)", systemImage: "record.circle")
                .font(.headline)
            Text("Talk into the Mic Pro TX and play the decoded 48 kHz WAV right back. Empty 0-frame files are automatically discarded.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Recording Duration")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Recording Duration", selection: $store.lc3RecordDurationSeconds) {
                    Text("5s Test").tag(5)
                    Text("10s").tag(10)
                    Text("30s").tag(30)
                    Text("Manual").tag(0)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(store.lc3Active)
            }

            Toggle("Monitor live through output while recording", isOn: $store.lc3MonitorWhileRecording)
                .font(.subheadline)
                .disabled(store.lc3Active)

            HStack(spacing: 10) {
                if store.lc3Active && store.lc3Mode == .recording {
                    Button(role: .destructive) {
                        store.stopLC3Session()
                    } label: {
                        Label("Stop Recording", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button {
                        store.startLC3Recording()
                    } label: {
                        Label(
                            store.lc3RecordDurationSeconds > 0
                                ? "Record \(store.lc3RecordDurationSeconds)s at 48 kHz"
                                : "Start Manual 48 kHz Recording",
                            systemImage: "record.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy || !store.liblc3Available || !store.sppPort12Available)
                }
            }

            if let lastURL = store.lc3LastSavedURL {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        let isPlayingThis = store.playingTakeURL == lastURL
                        Button {
                            store.wavPlayer.toggle(url: lastURL)
                        } label: {
                            Label(isPlayingThis ? "Stop Playback" : "Play Last 48 kHz Take", systemImage: isPlayingThis ? "stop.circle.fill" : "play.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            store.revealInFinder(lastURL)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("Reveal latest 48 kHz WAV in Finder")
                    }

                    Text(lastURL.lastPathComponent)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if store.playingTakeURL == lastURL {
                        ProgressView(value: store.playbackProgress)
                            .progressViewStyle(.linear)
                    }
                }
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

    private var liveMonitorBridgeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Live Monitor & Virtual Mic Bridge", systemImage: "headphones")
                .font(.headline)
            Text("Stream 48 kHz LC3 live to headphones, speakers, or BlackHole 2ch so Zoom, Meet, Discord, or Fast Talk receive 48 kHz audio without touching 16 kHz HFP.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("48 kHz Live Monitor Output")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Monitor Output", selection: $store.lc3MonitorOutputUID) {
                    Text("System Default Output").tag("")
                    ForEach(store.outputDevices, id: \.uid) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .disabled(store.lc3Active)
            }

            HStack(spacing: 10) {
                if store.lc3Active && store.lc3Mode == .monitoring {
                    Button(role: .destructive) {
                        store.stopLC3Session()
                    } label: {
                        Label("Stop Live Monitor", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button {
                        store.startLC3Monitor()
                    } label: {
                        Label("Start Live 48 kHz Monitor", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(store.busy || !store.liblc3Available || !store.sppPort12Available)
                }
            }

            Divider()

            if let bh = store.blackHoleOutputDevice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(bh.name) Detected!")
                            .font(.caption.weight(.semibold))
                        Text("Pick it above, start Live Monitor, then choose \(bh.name) as your Microphone in Zoom / Meet / OBS.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.lc3MonitorOutputUID != bh.uid {
                        Button("Select") {
                            store.lc3MonitorOutputUID = bh.uid
                        }
                        .controlSize(.small)
                        .disabled(store.lc3Active)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Want 48 kHz mic input inside Zoom / Meet / Fast Talk?", systemImage: "info.circle")
                        .font(.caption.weight(.semibold))
                    Text("Install BlackHole 2ch once, route Live Monitor to BlackHole 2ch above, and pick BlackHole 2ch as your microphone — avoiding 16 kHz HFP conflicts completely:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("brew install --cask blackhole-2ch")
                            .font(.caption.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        Button(copiedBlackHoleCmd ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew install --cask blackhole-2ch", forType: .string)
                            copiedBlackHoleCmd = true
                        }
                        .controlSize(.small)
                    }
                }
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

    private var recentTakesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recent 48 kHz Takes", systemImage: "music.note.list")
                    .font(.headline)
                Spacer()
                Button {
                    store.refreshRecentTakes()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh recent 48 kHz recordings")
            }

            ForEach(store.lc3RecentTakes) { take in
                HStack(spacing: 10) {
                    let isPlaying = store.playingTakeURL == take.url
                    Button {
                        store.wavPlayer.toggle(url: take.url)
                    } label: {
                        Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(isPlaying ? Color.red : Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help(isPlaying ? "Stop playback" : "Play 48 kHz WAV recording")

                    VStack(alignment: .leading, spacing: 1) {
                        Text(take.name)
                            .font(.subheadline.monospaced())
                            .lineLimit(1)
                        Text(MicStyle.bytes(take.sizeBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Show in Finder") {
                        store.revealInFinder(take.url)
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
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
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func capabilityBadge(_ text: String, ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(ok ? Color.green : Color.red)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((ok ? Color.green : Color.red).opacity(0.12), in: Capsule())
    }
}
