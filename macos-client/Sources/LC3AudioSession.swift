import Foundation
import AVFoundation
import IOBluetooth

/// Live RFCOMM Port 12 (SPP 0x1101) 48 kHz LC3 HD audio session.
/// Decodes FC EF FD F1 frames via liblc3, optionally records to 48 kHz WAV and/or plays live to CoreAudio output.
final class LC3AudioSession: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum Mode: String { case idle, recording, monitoring }

    weak var probe: Probe?
    private(set) var mode: Mode = .idle
    private var channel: IOBluetoothRFCOMMChannel?
    private var parser = LC3PacketStream()
    private var decoder: DynamicLC3Decoder?
    private var wavWriter: WAVWriter?
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var playbackFormat: AVAudioFormat?
    private var timer: Timer?

    private(set) var requestID: String?
    private(set) var startedAt: Date?
    private(set) var targetDuration: TimeInterval?
    private(set) var outputPath: String?
    private(set) var monitorEnabled = false
    private(set) var packetCount = 0
    private(set) var frameCount = 0
    private(set) var crcErrors = 0
    private(set) var decodeErrors = 0
    private(set) var lastNoiseReduction: UInt8?
    private(set) var lastBatteryPercent: UInt8?
    private(set) var latestRMSDB: Double = -120.0
    private(set) var latestPeakDB: Double = -120.0
    private(set) var peakOverallDB: Double = -120.0
    private var sumSqTotal: Double = 0
    private var sampleTotal: Int = 0
    private(set) var lastSummary: [String: Any]?
    private var opening = false
    private var openStartedAt: Date?

    var active: Bool { mode != .idle || opening }

    init(probe: Probe) {
        self.probe = probe
        super.init()
    }

    func statusSnapshot() -> [String: Any] {
        var info: [String: Any] = [
            "active": active,
            "mode": mode.rawValue,
            "liblc3_available": DynamicLC3Decoder.availableLibraryPath != nil,
            "liblc3_path": DynamicLC3Decoder.availableLibraryPath as Any? ?? NSNull(),
            "sample_rate": 48_000,
            "bitrate_kbps": 96,
            "packets": packetCount,
            "frames": frameCount,
            "crc_errors": crcErrors,
            "decode_errors": decodeErrors,
            "rms_db": (latestRMSDB * 10).rounded() / 10,
            "peak_db": (latestPeakDB * 10).rounded() / 10,
            "monitor_enabled": monitorEnabled,
            "noise_reduction": lastNoiseReduction.map { Int($0) } as Any? ?? NSNull(),
            "spp_battery_percent": lastBatteryPercent.map { Int($0) } as Any? ?? NSNull(),
            "output_path": outputPath as Any? ?? NSNull(),
        ]
        if let startedAt = startedAt, active {
            info["elapsed_seconds"] = (Date().timeIntervalSince(startedAt) * 100).rounded() / 100
        }
        if let last = lastSummary {
            info["last_session"] = last
        }
        return info
    }

    func startRecord(id: String, seconds: TimeInterval, outPath: String?, monitor: Bool) {
        guard !active else {
            probe?.agentReply(id, ["ok": false, "error": "lc3_session_already_active"])
            return
        }
        guard (1...300).contains(seconds) else {
            probe?.agentReply(id, ["ok": false, "error": "seconds must be between 1 and 300"])
            return
        }
        let resolvedPath: String
        if let custom = outPath, !custom.isEmpty {
            resolvedPath = (custom as NSString).expandingTildeInPath
        } else {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            resolvedPath = projectRoot + "/recordings/lc3-48khz-\(stamp).wav"
        }
        startCommon(id: id, mode: .recording, duration: seconds, wavPath: resolvedPath, monitor: monitor)
    }

    func startMonitor(id: String?) {
        guard !active else {
            if let id = id { probe?.agentReply(id, ["ok": false, "error": "lc3_session_already_active"]) }
            return
        }
        startCommon(id: id, mode: .monitoring, duration: nil, wavPath: nil, monitor: true)
    }

    func stop(id: String? = nil, error: String? = nil) {
        timer?.invalidate()
        timer = nil
        opening = false
        let prevMode = mode
        mode = .idle
        if let ch = channel {
            _ = ch.close()
            channel = nil
        }
        stopAudioEngine()
        var writeErr: String?
        if let writer = wavWriter {
            do { try writer.finalize() }
            catch { writeErr = error.localizedDescription }
            wavWriter = nil
        }
        decoder = nil
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let overallRMS = sampleTotal > 0 ? {
            let r = sqrt(sumSqTotal / Double(sampleTotal))
            return r > 1e-6 ? 20.0 * log10(r) : -120.0
        }() : -120.0
        let finalErr = error ?? writeErr
        let summary: [String: Any] = [
            "ok": finalErr == nil && (prevMode == .monitoring || frameCount > 0),
            "mode": prevMode.rawValue,
            "sample_rate": 48_000,
            "channels": 1,
            "bit_depth": 16,
            "bitrate_kbps": 96,
            "packets": packetCount,
            "frames": frameCount,
            "crc_errors": crcErrors,
            "decode_errors": decodeErrors,
            "rms_db": (overallRMS * 10).rounded() / 10,
            "peak_db": (peakOverallDB * 10).rounded() / 10,
            "elapsed_seconds": (elapsed * 100).rounded() / 100,
            "noise_reduction": lastNoiseReduction.map { Int($0) } as Any? ?? NSNull(),
            "spp_battery_percent": lastBatteryPercent.map { Int($0) } as Any? ?? NSNull(),
            "output_path": outputPath as Any? ?? NSNull(),
            "error": finalErr as Any? ?? (prevMode == .recording && frameCount == 0 ? "no_lc3_frames_received" : NSNull()),
        ]
        lastSummary = summary
        probe?.log("LC3 48kHz session stopped (\(prevMode.rawValue)): frames=\(frameCount) crcErr=\(crcErrors) rms=\(String(format: "%.1f", overallRMS))dB")
        let pendingID = requestID
        requestID = nil
        if let pendingID = pendingID {
            probe?.agentReply(pendingID, summary)
        }
        if let id = id, id != pendingID {
            probe?.agentReply(id, summary)
        }
        probe?.refreshBatteryDisplay()
    }

    private func startCommon(id: String?, mode: Mode, duration: TimeInterval?, wavPath: String?, monitor: Bool) {
        guard let probe = probe else { return }
        guard !probe.handoffSuppressed else {
            if let id = id { probe.agentReply(id, ["ok": false, "error": "handed_off; return-to-mac required"]) }
            return
        }
        guard !probe.deviceTransactionBusy else {
            if let id = id { probe.agentReply(id, ["ok": false, "error": "busy"]) }
            return
        }
        guard let device = SystemBattery.device(), device.isConnected(),
              let services = device.services as? [IOBluetoothSDPServiceRecord],
              let spp = services.first(where: { $0.matchesUUID16(0x1101) }) else {
            if let id = id { probe.agentReply(id, ["ok": false, "error": "spp_port_12_unavailable"]) }
            return
        }
        var port: BluetoothRFCOMMChannelID = 12
        guard spp.getRFCOMMChannelID(&port) == 0 else {
            if let id = id { probe.agentReply(id, ["ok": false, "error": "spp_channel_id_unavailable"]) }
            return
        }
        do {
            let dec = try DynamicLC3Decoder(sampleRate: 48_000, frameDurationUs: 10_000)
            let writer = try wavPath.map { try WAVWriter(url: URL(fileURLWithPath: $0), sampleRate: 48_000, channels: 1) }
            if monitor {
                try startAudioEngine()
            }
            self.decoder = dec
            self.wavWriter = writer
        } catch {
            stopAudioEngine()
            if let id = id { probe.agentReply(id, ["ok": false, "error": error.localizedDescription]) }
            return
        }

        self.requestID = mode == .recording ? id : nil
        self.mode = mode
        self.targetDuration = duration
        self.outputPath = wavPath
        self.monitorEnabled = monitor
        self.parser = LC3PacketStream()
        self.packetCount = 0
        self.frameCount = 0
        self.crcErrors = 0
        self.decodeErrors = 0
        self.lastNoiseReduction = nil
        self.lastBatteryPercent = nil
        self.latestRMSDB = -120.0
        self.latestPeakDB = -120.0
        self.peakOverallDB = -120.0
        self.sumSqTotal = 0
        self.sampleTotal = 0
        self.startedAt = nil
        self.opening = true
        self.openStartedAt = Date()

        probe.log("LC3 48kHz: opening RFCOMM port \(port) (\(mode.rawValue), monitor=\(monitor))")
        var ch: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelAsync(&ch, withChannelID: port, delegate: self)
        self.channel = ch
        if result != kIOReturnSuccess {
            stop(id: id, error: String(format: "rfcomm12_open_failed_0x%08X", result))
            return
        }
        if mode == .monitoring, let id = id {
            // Monitor stays running continuously; reply once channel opens (handled in openComplete).
            self.requestID = id
        }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func tick() {
        if opening, let openStarted = openStartedAt, Date().timeIntervalSince(openStarted) > 5.0 {
            stop(error: "rfcomm12_open_timeout")
            return
        }
        if mode == .recording, let started = startedAt, let dur = targetDuration, Date().timeIntervalSince(started) >= dur {
            stop()
        }
    }

    private func startAudioEngine() throws {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false) else {
            throw LC3Error.decoderInitFailed
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        node.play()
        self.audioEngine = engine
        self.playerNode = node
        self.playbackFormat = format
    }

    private func stopAudioEngine() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        playbackFormat = nil
    }

    private func schedulePlayback(samples: [Int16]) {
        guard let node = playerNode, let fmt = playbackFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let chData = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let dst = chData[0]
        for i in 0..<samples.count {
            dst[i] = Float(samples[i]) / 32768.0
        }
        node.scheduleBuffer(buffer, completionHandler: nil)
    }

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.opening else { return }
            self.opening = false
            guard error == kIOReturnSuccess else {
                self.stop(error: String(format: "rfcomm12_open_status_0x%08X", error))
                return
            }
            self.channel = rfcommChannel
            self.startedAt = Date()
            // Send read-only GET noise reduction to wake the 48 kHz LC3plus stream.
            var wake = Array(serialNoiseRequest())
            let wr = wake.withUnsafeMutableBytes { rfcommChannel.writeSync($0.baseAddress, length: UInt16($0.count)) }
            self.probe?.log("LC3 48kHz: port 12 open, wake write=\(wr)")
            if wr != kIOReturnSuccess {
                self.stop(error: String(format: "rfcomm12_wake_write_0x%08X", wr))
                return
            }
            if self.mode == .monitoring, let id = self.requestID {
                self.requestID = nil
                self.probe?.agentReply(id, ["ok": true, "mode": "monitoring", "sample_rate": 48_000, "bitrate_kbps": 96])
            }
        }
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let chunk = Data(bytes: dataPointer, count: dataLength)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.mode != .idle, let decoder = self.decoder else { return }
            for event in self.parser.append(chunk) {
                switch event {
                case .invalidCRC:
                    self.crcErrors += 1
                case .control(let reading):
                    if reading.subcommand == 0x05 { self.lastNoiseReduction = reading.value }
                    else if reading.subcommand == 0x13 { self.lastBatteryPercent = reading.value }
                case .audio(let packet):
                    self.packetCount += 1
                    var packetSamples: [Int16] = []
                    packetSamples.reserveCapacity(packet.frames.count * decoder.frameSamples)
                    for frame in packet.frames {
                        let (pcm, ok) = decoder.decodeS16(frame.data)
                        self.frameCount += 1
                        if !ok { self.decodeErrors += 1 }
                        packetSamples.append(contentsOf: pcm)
                    }
                    let stats = DynamicLC3Decoder.levelStats(samples: packetSamples)
                    self.latestRMSDB = stats.rmsDB
                    self.latestPeakDB = stats.peakDB
                    if stats.peakDB > self.peakOverallDB { self.peakOverallDB = stats.peakDB }
                    for s in packetSamples {
                        let v = Double(s) / 32768.0
                        self.sumSqTotal += v * v
                    }
                    self.sampleTotal += packetSamples.count
                    if let writer = self.wavWriter {
                        do { try writer.append(samples: packetSamples) }
                        catch { self.stop(error: error.localizedDescription); return }
                    }
                    if self.monitorEnabled {
                        self.schedulePlayback(samples: packetSamples)
                    }
                }
            }
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.active else { return }
            self.channel = nil
            self.stop(error: self.mode == .recording && self.frameCount == 0 ? "rfcomm12_closed_early" : nil)
        }
    }
}
