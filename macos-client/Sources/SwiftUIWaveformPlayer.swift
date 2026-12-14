import AVFoundation
import SwiftUI

/// Extracts normalized PCM amplitude envelopes from a local WAV file off the main actor.
actor WaveformPeakCache {
    static let shared = WaveformPeakCache()
    private var cache: [String: (peaks: [Float], duration: TimeInterval)] = [:]

    func load(url: URL, barCount: Int = 72) -> (peaks: [Float], duration: TimeInterval) {
        let key = "\(url.path)#\(barCount)"
        if let hit = cache[key] { return hit }

        let fallback = (Array(repeating: Float(0.12), count: barCount), TimeInterval(0))
        guard let file = try? AVAudioFile(forReading: url) else { return fallback }
        let format = file.processingFormat
        let totalFrames = Int(file.length)
        let duration = format.sampleRate > 0 ? Double(totalFrames) / format.sampleRate : 0
        guard totalFrames > 0 else { return (fallback.0, duration) }

        let framesPerBin = max(1, totalFrames / barCount)
        let readChunk = AVAudioFrameCount(min(framesPerBin, 32768))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: readChunk) else {
            return (fallback.0, duration)
        }

        var rawPeaks = Array(repeating: Float(0), count: barCount)
        var frameCursor = 0

        while frameCursor < totalFrames {
            let remaining = totalFrames - frameCursor
            let toRead = AVAudioFrameCount(min(Int(readChunk), remaining))
            do {
                try file.read(into: buffer, frameCount: toRead)
            } catch {
                break
            }
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            if let channelData = buffer.floatChannelData {
                let samples = channelData[0]
                for i in 0..<count {
                    let bin = min(barCount - 1, (frameCursor + i) / framesPerBin)
                    let mag = abs(samples[i])
                    if mag > rawPeaks[bin] {
                        rawPeaks[bin] = mag
                    }
                }
            }
            frameCursor += count
        }

        // Normalize dynamically so quiet speech clips still draw a rich, readable waveform.
        let maxPeak = max(rawPeaks.max() ?? 0.01, 0.05)
        let normalized = rawPeaks.map { peak -> Float in
            let scaled = pow(min(1.0, peak / maxPeak), 0.75)
            return max(0.08, min(1.0, scaled))
        }
        let result = (normalized, duration)
        cache[key] = result
        return result
    }
}

/// Apple Voice Memos-inspired interactive waveform playback widget with 30 Hz playhead & scrubbing.
struct SwiftUIWaveformPlayer: View {
    @Bindable var store: MicProStore
    let url: URL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var peaks: [Float] = Array(repeating: 0.14, count: 72)
    @State private var fileDuration: TimeInterval = 0
    @State private var isScrubbing = false
    @State private var scrubFraction: Double = 0

    private var isActiveURL: Bool {
        store.playingTakeURL == url
    }

    private var isPlayingThis: Bool {
        isActiveURL && store.isAudioPlaying
    }

    private var resolvedDuration: TimeInterval {
        if isActiveURL && store.playbackDuration > 0 {
            return store.playbackDuration
        }
        return fileDuration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: isPlayingThis ? "speaker.wave.2.fill" : "waveform")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isPlayingThis ? Color.accentColor : Color.secondary)
                Text(url.lastPathComponent)
                    .font(.caption.monospaced().weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    store.revealInFinder(url)
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Show clip in Finder")
                .accessibilityLabel("Show clip in Finder")
            }

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlayingThis)) { _ in
                let liveTime: TimeInterval = {
                    if isScrubbing { return scrubFraction * resolvedDuration }
                    if isActiveURL { return store.wavPlayer.currentTime }
                    return 0
                }()
                let progress = resolvedDuration > 0 ? max(0, min(1, liveTime / resolvedDuration)) : 0
                let liveMeter = (isPlayingThis && !reduceMotion) ? store.wavPlayer.normalizedMeter() : 0

                VStack(spacing: 6) {
                    GeometryReader { geo in
                        let width = max(1, geo.size.width)
                        Canvas { context, size in
                            let count = max(1, peaks.count)
                            let spacing: CGFloat = 2.5
                            let barWidth = max(2, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
                            let playheadX = size.width * progress

                            for (index, amp) in peaks.enumerated() {
                                let x = CGFloat(index) * (barWidth + spacing)
                                let barCenterX = x + barWidth / 2
                                let isPlayed = barCenterX <= playheadX
                                let distFromHead = abs(barCenterX - playheadX)
                                let headBoost: CGFloat = (isPlayingThis && distFromHead < 16)
                                    ? CGFloat(liveMeter) * 0.14 * (1 - distFromHead / 16)
                                    : 0
                                let heightFrac = min(1.0, CGFloat(amp) + headBoost)
                                let barHeight = max(4, size.height * heightFrac * 0.88)
                                let y = (size.height - barHeight) / 2
                                let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
                                let color: Color = isPlayed
                                    ? Color.accentColor
                                    : Color.primary.opacity(0.22)
                                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                            }

                            // Crisp vertical playhead needle
                            if progress > 0 || isPlayingThis || isScrubbing {
                                let needle = CGRect(x: max(1, min(size.width - 2, playheadX - 1)), y: 0, width: 2, height: size.height)
                                context.fill(Path(roundedRect: needle, cornerRadius: 1), with: .color(.red))
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isScrubbing = true
                                    scrubFraction = max(0, min(1, value.location.x / width))
                                }
                                .onEnded { value in
                                    let frac = max(0, min(1, value.location.x / width))
                                    isScrubbing = false
                                    if resolvedDuration > 0 {
                                        store.wavPlayer.seek(to: frac * resolvedDuration, url: url)
                                    }
                                }
                        )
                    }
                    .frame(height: 52)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Audio waveform")
                    .accessibilityValue("\(formatTimestamp(liveTime)) of \(formatTimestamp(resolvedDuration))")

                    HStack(spacing: 12) {
                        Text(formatTimestamp(liveTime))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)

                        Spacer()

                        HStack(spacing: 14) {
                            Button {
                                store.wavPlayer.skip(by: -5, url: url)
                            } label: {
                                Image(systemName: "gobackward.5")
                                    .font(.body)
                            }
                            .buttonStyle(.borderless)
                            .help("Back 5 seconds")
                            .accessibilityLabel("Skip back 5 seconds")

                            Button {
                                store.wavPlayer.toggle(url: url)
                            } label: {
                                Image(systemName: isPlayingThis ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .help(isPlayingThis ? "Pause (Space)" : "Play (Space)")
                            .accessibilityLabel(isPlayingThis ? "Pause clip" : "Play clip")

                            Button {
                                store.wavPlayer.skip(by: 5, url: url)
                            } label: {
                                Image(systemName: "goforward.5")
                                    .font(.body)
                            }
                            .buttonStyle(.borderless)
                            .help("Forward 5 seconds")
                            .accessibilityLabel("Skip forward 5 seconds")
                        }

                        Spacer()

                        Text("-\(formatTimestamp(max(0, resolvedDuration - liveTime)))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
        .task(id: url) {
            let loaded = await WaveformPeakCache.shared.load(url: url, barCount: 72)
            peaks = loaded.peaks
            fileDuration = loaded.duration
        }
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }
}
