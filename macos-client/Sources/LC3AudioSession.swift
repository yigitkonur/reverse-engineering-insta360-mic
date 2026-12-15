import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import IOBluetooth

/// Live RFCOMM Port 12 (SPP 0x1101) 48 kHz LC3 HD audio session.
/// Decodes FC EF FD F1 frames via liblc3, optionally records to 48 kHz WAV and/or plays live to a chosen CoreAudio output.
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
    private(set) var lastSavedURL: URL?
    private(set) var selectedOutputDeviceID: AudioDeviceID?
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
    private(set) var levelHistory: [Double] = Array(repeating: 0, count: 48)
    private(set) var lastError: String?
    private var sumSqTotal: Double = 0
    private var sampleTotal: Int = 0
    private(set) var lastSummary: [String: Any]?
    private(set) var opening = false
    private var openStartedAt: Date?
    private var busyWaitTimer: Timer?
    private var busyWaitStartedAt: Date?
    private var lastPacketAt: Date?
    private var lastNotifyAt: Date = .distantPast
    private var configChangeObserver: NSObjectProtocol?
    private var engineRestartInFlight = false

    var onLiveUpdate: (() -> Void)?

    var active: Bool { mode != .idle || opening }
    var elapsedSeconds: TimeInterval {
        guard active, let startedAt = startedAt else { return 0 }
        return max(0, Date().timeIntervalSince(startedAt))
    }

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

    func startRecord(id: String?, seconds: TimeInterval?, outPath: String?, monitor: Bool, outputDeviceID: AudioDeviceID? = nil) {
        guard !active else {
            if let id = id { probe?.agentReply(id, ["ok": false, "error": "lc3_session_already_active"]) }
            return
        }
        if let seconds = seconds, !(1...300).contains(seconds) {
            if let id = id { probe?.agentReply(id, ["ok": false, "error": "seconds must be between 1 and 300"]) }
            return
        }
        let resolvedPath: String
        if let custom = outPath, !custom.isEmpty {
            resolvedPath = (custom as NSString).expandingTildeInPath
        } else {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            resolvedPath = projectRoot + "/recordings/lc3-48khz-\(stamp).wav"
        }
        startCommon(id: id, mode: .recording, duration: seconds, wavPath: resolvedPath, monitor: monitor, outputDeviceID: outputDeviceID)
    }

    func startMonitor(id: String?, outputDeviceID: AudioDeviceID? = nil) {
        guard !active else {
            if let id = id { probe?.agentReply(id, ["ok": false, "error": "lc3_session_already_active"]) }
            return
        }
        startCommon(id: id, mode: .monitoring, duration: nil, wavPath: nil, monitor: true, outputDeviceID: outputDeviceID)
    }

    /// Hot-swaps the monitor output device while Live Monitor is running without dropping the Bluetooth stream.
    func updateOutputDevice(_ outputDeviceID: AudioDeviceID?) {
        selectedOutputDeviceID = outputDeviceID
        guard active, monitorEnabled else { return }
        restartAudioEngineIfNeeded()
    }

    func clearError() {
        lastError = nil
        onLiveUpdate?()
    }

    func stop(id: String? = nil, error: String? = nil) {
        timer?.invalidate()
        timer = nil
        busyWaitTimer?.invalidate()
        busyWaitTimer = nil
        busyWaitStartedAt = nil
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
            // Never leave an empty 44-byte WAV header on disk if zero LC3 frames arrived.
            if prevMode == .recording && frameCount == 0, let path = outputPath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        decoder = nil
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let overallRMS = sampleTotal > 0 ? {
            let r = sqrt(sumSqTotal / Double(sampleTotal))
            return r > 1e-6 ? 20.0 * log10(r) : -120.0
        }() : -120.0
        let finalErr = error ?? writeErr ?? (prevMode == .recording && frameCount == 0 ? "no_lc3_frames_received" : nil)
        lastError = finalErr
        if prevMode == .recording && frameCount > 0 && finalErr == nil, let path = outputPath {
            lastSavedURL = URL(fileURLWithPath: path)
        }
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
        onLiveUpdate?()
    }

    private func startCommon(id: String?, mode: Mode, duration: TimeInterval?, wavPath: String?, monitor: Bool, outputDeviceID: AudioDeviceID?) {
        guard let probe = probe else { return }
        guard !probe.handoffSuppressed else {
            lastError = "Microphone is handed off to your phone. Click Return to Mac first."
            if let id = id { probe.agentReply(id, ["ok": false, "error": "handed_off; return-to-mac required"]) }
            onLiveUpdate?()
            return
        }
        // If a brief background telemetry poll or Port 10 command is finishing (~200-400ms),
        // wait smoothly up to 3 seconds instead of rejecting the user's click immediately.
        if probe.deviceTransactionBusy {
            lastError = nil
            opening = true
            self.mode = mode
            self.targetDuration = duration
            self.outputPath = wavPath
            self.selectedOutputDeviceID = outputDeviceID
            self.monitorEnabled = monitor
            self.requestID = id
            busyWaitStartedAt = Date()
            onLiveUpdate?()
            busyWaitTimer?.invalidate()
            let waitTimer = Timer(timeInterval: 0.1, repeats: true) { [weak self] t in
                guard let self, let probe = self.probe else { t.invalidate(); return }
                if !self.opening { t.invalidate(); return }
                if !probe.deviceTransactionBusy {
                    t.invalidate()
                    self.busyWaitTimer = nil
                    self.busyWaitStartedAt = nil
                    self.opening = false
                    self.mode = .idle
                    self.openPort12Now(id: id, mode: mode, duration: duration, wavPath: wavPath, monitor: monitor, outputDeviceID: outputDeviceID)
                    return
                }
                if let started = self.busyWaitStartedAt, Date().timeIntervalSince(started) >= 3.0 {
                    t.invalidate()
                    self.busyWaitTimer = nil
                    self.busyWaitStartedAt = nil
                    self.opening = false
                    self.mode = .idle
                    self.requestID = nil
                    self.lastError = "Another Bluetooth task is still running. Finish or cancel it, then click Retry."
                    if let id = id { probe.agentReply(id, ["ok": false, "error": "busy"]) }
                    self.onLiveUpdate?()
                }
            }
            busyWaitTimer = waitTimer
            RunLoop.main.add(waitTimer, forMode: .common)
            return
        }
        openPort12Now(id: id, mode: mode, duration: duration, wavPath: wavPath, monitor: monitor, outputDeviceID: outputDeviceID)
    }

    private func openPort12Now(id: String?, mode: Mode, duration: TimeInterval?, wavPath: String?, monitor: Bool, outputDeviceID: AudioDeviceID?) {
        guard let probe = probe else { return }
        let closedWarm = probe.port10Session?.closeWarmChannel() == true
        guard let device = SystemBattery.device(), device.isConnected(),
              let services = device.services as? [IOBluetoothSDPServiceRecord],
              let spp = services.first(where: { $0.matchesUUID16(0x1101) }) else {
            lastError = "Connect your Mic Pro over Bluetooth first."
            if let id = id { probe.agentReply(id, ["ok": false, "error": "spp_port_12_unavailable"]) }
            onLiveUpdate?()
            return
        }
        var port: BluetoothRFCOMMChannelID = 12
        guard spp.getRFCOMMChannelID(&port) == 0 else {
            lastError = "SPP RFCOMM channel ID unavailable"
            if let id = id { probe.agentReply(id, ["ok": false, "error": "spp_channel_id_unavailable"]) }
            onLiveUpdate?()
            return
        }
        do {
            let dec = try DynamicLC3Decoder(sampleRate: 48_000, frameDurationUs: 10_000)
            let writer = try wavPath.map { try WAVWriter(url: URL(fileURLWithPath: $0), sampleRate: 48_000, channels: 1) }
            if monitor {
                try startAudioEngine(outputDeviceID: outputDeviceID)
            }
            self.decoder = dec
            self.wavWriter = writer
        } catch {
            stopAudioEngine()
            lastError = error.localizedDescription
            if let id = id { probe.agentReply(id, ["ok": false, "error": error.localizedDescription]) }
            onLiveUpdate?()
            return
        }

        self.requestID = mode == .recording ? id : nil
        self.mode = mode
        self.targetDuration = duration
        self.outputPath = wavPath
        self.selectedOutputDeviceID = outputDeviceID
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
        self.levelHistory = Array(repeating: 0, count: 48)
        self.lastError = nil
        self.sumSqTotal = 0
        self.sampleTotal = 0
        self.startedAt = nil
        self.lastPacketAt = nil
        self.opening = true
        self.openStartedAt = Date()
        self.onLiveUpdate?()

        probe.log("LC3 48kHz: opening RFCOMM port \(port) (\(mode.rawValue), monitor=\(monitor))")
        let openAction = { [weak self] in
            guard let self, self.opening else { return }
            var ch: IOBluetoothRFCOMMChannel?
            let result = device.openRFCOMMChannelAsync(&ch, withChannelID: port, delegate: self)
            self.channel = ch
            if result != kIOReturnSuccess {
                self.stop(id: id, error: String(format: "rfcomm12_open_failed_0x%08X", result))
            }
        }
        if closedWarm {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: openAction)
        } else {
            openAction()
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
            stop(error: "Could not open HD audio link. Reconnect Bluetooth if the microphone is out of range.")
            return
        }
        // Proactive yield: if another Mac app opens standard Mic Pro audio while HD Monitor is streaming,
        // close HD stream immediately so the transmitter never deadlocks between both modes.
        if !opening, packetCount > 0 {
            let usage = PowerMonitor.usage(maxAge: 0.25)
            if (usage["mic_input_running"] as? Bool) == true {
                let clients = (usage["active_input_client_names"] as? [String]) ?? []
                let who = clients.isEmpty ? "another app" : clients.joined(separator: ", ")
                stop(error: "HD Live Monitor paused automatically because \(who) started using the microphone.")
                return
            }
            if let lastPkt = lastPacketAt, Date().timeIntervalSince(lastPkt) >= 1.8 {
                stop(error: "HD audio stream paused because the microphone switched modes.")
                return
            }
        }
        // First-frame stall watchdog when another app is already holding standard microphone input open.
        if !opening, let started = startedAt, packetCount == 0, Date().timeIntervalSince(started) >= 3.0 {
            let usage = PowerMonitor.usage(maxAge: 0)
            let clients = (usage["active_input_client_names"] as? [String]) ?? []
            let micBusy = (usage["mic_input_running"] as? Bool) == true
            if micBusy {
                let who = clients.isEmpty ? "another app" : clients.joined(separator: ", ")
                stop(error: "Microphone is active in \(who). Pause audio in \(who) first, then start HD Monitor.")
            } else {
                stop(error: "Microphone didn't start HD streaming. Try reconnecting Bluetooth.")
            }
            return
        }
        if mode == .recording, let started = startedAt, let dur = targetDuration, Date().timeIntervalSince(started) >= dur {
            stop()
        }
    }

    private func startAudioEngine(outputDeviceID: AudioDeviceID?) throws {
        stopAudioEngine()
        let engine = AVAudioEngine()
        if let devID = outputDeviceID, let audioUnit = engine.outputNode.audioUnit {
            var targetID = devID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &targetID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                throw AudioRoutingError(message: "Could not route monitor audio to the selected output device.")
            }
        }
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
        self.configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.restartAudioEngineIfNeeded()
        }
    }

    private func restartAudioEngineIfNeeded() {
        guard active, monitorEnabled, !engineRestartInFlight else { return }
        engineRestartInFlight = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self else { return }
            self.engineRestartInFlight = false
            guard self.active, self.monitorEnabled else { return }
            do {
                try self.startAudioEngine(outputDeviceID: self.selectedOutputDeviceID)
                self.probe?.log("LC3 48kHz: restarted AVAudioEngine after audio route/configuration change")
            } catch {
                self.probe?.log("LC3 48kHz: AVAudioEngine restart error: \(error.localizedDescription)")
            }
        }
    }

    private func stopAudioEngine() {
        if let obs = configChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            configChangeObserver = nil
        }
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        playbackFormat = nil
    }

    private func schedulePlayback(samples: [Int16]) {
        if let engine = audioEngine, !engine.isRunning {
            restartAudioEngineIfNeeded()
            return
        }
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
                    self.lastPacketAt = Date()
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
                    let normalized = max(0.0, min(1.0, (stats.rmsDB + 75.0) / 75.0))
                    if self.levelHistory.count >= 48 { self.levelHistory.removeFirst() }
                    self.levelHistory.append(normalized)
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
            let now = Date()
            if now.timeIntervalSince(self.lastNotifyAt) >= 0.06 {
                self.lastNotifyAt = now
                self.onLiveUpdate?()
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
