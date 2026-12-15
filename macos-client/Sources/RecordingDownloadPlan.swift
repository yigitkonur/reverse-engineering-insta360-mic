import Foundation

/// Firmware v2 read stream: START 35, DATA 43, END 38; supports both static OGG and live WAV→OGG transcode.
/// For WAV→OGG transcode on FW 2.2.0.4+, temporarily switches group 0x1017 rec_mode 0→1 (OPUS encoder),
/// verifies every byte with packet CRC-16 + OggS CRC-32 + EOS, keeps the original recording, and restores rec_mode→0.
final class RecordingDownloadPlan {
    enum State {
        case safetyStart, switchingToOpus, settlingOpus, start, receiving, verifying, safetyEnd, ending, restoringWavMode, ready, failed
    }
    private(set) var state: State = .safetyStart
    private(set) var error: String?
    private var verified = false
    var file: Data? { verified ? try? Data(contentsOf: spool.url) : nil }
    var fileURL: URL? { verified ? spool.url : nil }
    let spool: RecordingSpool
    let asynchronousValidation: Bool
    let isTranscode: Bool
    let alwaysRestoreWavMode: Bool
    var onUpdate: (() -> Void)?
    private var transferStarted = Date()
    private(set) var size = 0
    let identifier: Data
    let identity: Data
    private var message: UInt16 = 0xE0
    private var pending: (UInt16, UInt16)?
    private var block = 0
    private var count = 0
    private(set) var wholeCRC: UInt16 = 0
    private(set) var deviceCRCMatches: Bool?
    private var firstDataAt: Date?
    private var lastDataAt: Date?
    let maxBytes: Int
    private var sawFinal = false
    private var resume = 0
    private(set) var resumes = 0
    private var streamingVariableLength = false

    // Temporary OPUS mode switch state for WAV→OGG wireless transcode (always restored to baseline WAV mode).
    private var baselineRecAttrs: Data?
    private(set) var switchedModeForTranscode = false
    private(set) var modeRestored = true
    private(set) var settleUntil: Date?
    private var pendingFailureMessage: String?

    init(metadata: Data, identity: Data, isTranscode: Bool = false, alwaysRestoreWavMode: Bool = false, asynchronousValidation: Bool = true, maxBytes: Int = 512 * 1024 * 1024) throws {
        guard (1...512 * 1024 * 1024).contains(maxBytes) else { throw ProtocolError.invalidSettings }
        self.maxBytes = maxBytes
        self.isTranscode = isTranscode
        self.alwaysRestoreWavMode = alwaysRestoreWavMode
        self.asynchronousValidation = asynchronousValidation
        spool = try RecordingSpool()
        guard identity.count == 32 else { throw ProtocolError.invalidSettings }
        self.identity = identity
        guard metadata.count >= 68, metadata.prefix(64).contains(0) else { throw ProtocolError.invalidSettings }
        identifier = Data(metadata.prefix(68))
    }

    /// Call periodically (e.g. from InteractiveSerialTest.tick) to advance out of `.settlingOpus` once the DSP settles.
    @discardableResult
    func advanceSettleIfReady(now: Date = Date()) -> Bool {
        guard state == .settlingOpus, let until = settleUntil, now >= until else { return false }
        settleUntil = nil
        state = .start
        return true
    }

    func nextRequest() -> Data? {
        guard pending == nil else { return nil }
        let cmd: UInt16; let body: Data
        switch state {
        case .safetyStart, .safetyEnd:
            cmd = 0x1014
            body = Data([0x17, 0x10, 0, 0]) + identity
        case .switchingToOpus:
            guard var proposed = baselineRecAttrs, proposed.count >= 18 else { return nil }
            proposed[7] = 1 // rec_mode = OPUS (required by FW 2.2.0.4 leaudio_transcode_start)
            cmd = 0x1015
            body = Data([1, 0x17, 0x10]) + identity + proposed
        case .restoringWavMode:
            guard let baseline = baselineRecAttrs, baseline.count >= 18 else { return nil }
            cmd = 0x1015
            body = Data([1, 0x17, 0x10]) + identity + baseline
        case .start:
            cmd = 0x35
            body = identifier + Data([200, 0, resume == 0 ? 0 : 1]) + encoded32(UInt32(resume))
        case .ending:
            cmd = 0x38
            body = identifier + Data([0])
        default:
            return nil
        }
        message &+= 1
        pending = (cmd, message)
        return wallpaperFrame(cmd, Data([UInt8(message & 255), UInt8(message >> 8)]) + body)
    }

    func consume(_ frame: Frame) {
        guard frame.sequence >> 14 == 0 else { return }
        if let pending = pending, frame.command == pending.0, frame.payload.count >= 3, little16(frame.payload, 0) == pending.1 {
            self.pending = nil
            let status = frame.payload[2]
            if state == .restoringWavMode {
                modeRestored = (status == 0)
                if let failure = pendingFailureMessage {
                    pendingFailureMessage = nil
                    failImmediately(failure)
                } else {
                    state = .ready
                }
                return
            }
            guard status == 0 else {
                if state == .switchingToOpus {
                    failImmediately("Could not switch Mic Pro into wireless transcode mode (status=\(status))")
                } else {
                    fail("Download request rejected, status=\(status)")
                }
                return
            }
            let body = Data(frame.payload.dropFirst(3))
            if state == .safetyStart || state == .safetyEnd {
                // FW 2.0.x returns 55-byte body (18B values); FW 2.2.0.4+ returns 57-byte body (20B values) with 3-zero trailer and byte 37 = auto_delete_after_transfer.
                guard (55...64).contains(body.count), body.prefix(32) == identity, little16(body, 32) == 0x1017, body[37] == 0, body.suffix(3) == Data([0, 0, 0]) else {
                    fail("Cannot confirm auto-delete after transfer is off; stopping download without changing settings")
                    return
                }
                if state == .safetyStart {
                    let values = Data(body[34..<(body.count - 3)])
                    if isTranscode && values.count >= 18 && values[7] == 0 {
                        baselineRecAttrs = values
                        state = .switchingToOpus
                    } else if isTranscode && values.count >= 18 && values[7] == 1 && alwaysRestoreWavMode {
                        var wav = values
                        wav[7] = 0
                        baselineRecAttrs = wav
                        switchedModeForTranscode = true
                        modeRestored = false
                        state = .start
                    } else {
                        baselineRecAttrs = values
                        state = .start
                    }
                } else {
                    state = .ending
                }
            } else if state == .switchingToOpus {
                switchedModeForTranscode = true
                modeRestored = false
                settleUntil = Date().addingTimeInterval(0.85)
                state = .settlingOpus
            } else if state == .start {
                guard body.count == 86, body.prefix(68) == identifier, body[84] == 2, body[85] == 0, little32(body, 74) == 0 else {
                    fail("Unknown recording transfer manifest format")
                    return
                }
                let newBlock = Int(little16(body, 68))
                let newSize = Int(little32(body, 70))
                let newCount = Int(little32(body, 78))
                let newCRC = little16(body, 82)
                let variableLen = isTranscode || newCRC == 0
                if resume != 0 && !variableLen && (newBlock != block || newSize != size || newCount != count || newCRC != wholeCRC) {
                    fail("Resume manifest changed")
                    return
                }
                block = newBlock
                size = newSize
                count = newCount
                wholeCRC = newCRC
                streamingVariableLength = variableLen
                guard (1...240).contains(block), (1...maxBytes).contains(size),
                      variableLen || count == (size + block - 1) / block else {
                    fail("Invalid transfer manifest or size exceeds byte limit; original recording kept")
                    return
                }
                do {
                    try spool.configure(total: size, block: block, count: max(1, count), streaming: variableLen)
                } catch {
                    fail("Failed to configure temporary recording spool")
                    return
                }
                state = .receiving
            } else {
                guard body.isEmpty, verified, spool.complete else { fail("Invalid download end reply"); return }
                if streamingVariableLength && spool.actualTotal > 0 {
                    size = spool.actualTotal
                }
                if switchedModeForTranscode && !modeRestored {
                    state = .restoringWavMode
                } else {
                    state = .ready
                }
            }
            return
        }

        // Device notification that WAV→OGG transcoding completed (informational; final 0x43 packet carries p[6] == 1).
        if frame.command == 0x1034 {
            return
        }

        if frame.command == 0x39 {
            if state == .receiving, frame.payload.count == 69, frame.payload.prefix(68) == identifier, frame.payload[68] == 16, resumes < 8 {
                let next = spool.contiguous
                if next > resume && (streamingVariableLength || next < count) {
                    resume = next
                    resumes += 1
                    state = .start
                    pending = nil
                    return
                }
            }
            fail("Device aborted recording transfer, reason=\(frame.payload.last ?? 255), received \(spool.packets)/\(count) packets, \(spool.received)/\(size) bytes, final=\(sawFinal)")
            return
        }

        guard state == .receiving, frame.command == 0x43 else { return }
        let p = frame.payload
        guard p.count >= 9 else { fail("Incomplete recording data packet"); return }
        let seq = Int(little32(p, 2))
        let isFinalPacket = p[6] == 1
        let bytes = Data(p.dropFirst(8))

        guard p[6] <= 1, p[7] <= 1, wallpaperCRC(Data(p.dropFirst(2))) == little16(p, 0) else {
            fail("Invalid recording packet header or CRC")
            return
        }
        if streamingVariableLength {
            guard (1...block).contains(bytes.count), (seq + 1) * block <= maxBytes else {
                fail("Invalid transcoded packet length or size limit exceeded")
                return
            }
        } else {
            guard seq < count, bytes.count == (seq == count - 1 ? size - seq * block : block),
                  isFinalPacket == (seq == count - 1) else {
                fail("Invalid recording packet length or sequence")
                return
            }
        }

        let receivedBefore = spool.received
        do {
            try spool.put(seq, bytes, isFinal: isFinalPacket)
        } catch {
            fail("Duplicate packet conflict or temporary spool write failed")
            return
        }
        if spool.received > receivedBefore {
            if firstDataAt == nil { firstDataAt = Date() }
            lastDataAt = Date()
        }
        if isFinalPacket {
            sawFinal = true
            if streamingVariableLength && spool.actualTotal > 0 {
                size = spool.actualTotal
                count = seq + 1
            }
        }
        if spool.complete && sawFinal {
            state = .verifying
            if asynchronousValidation {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let self = self else { return }
                    let result = Result { try self.spool.validate() }
                    DispatchQueue.main.async { self.finishValidation(result); self.onUpdate?() }
                }
            } else {
                finishValidation(Result { try spool.validate() })
            }
        }
    }

    private func finishValidation(_ result: Result<OggFileValidation, Error>) {
        guard state == .verifying else { return }
        switch result {
        case .success(let validation):
            deviceCRCMatches = wholeCRC == 0 ? nil : (validation.crc16 == wholeCRC)
            verified = true
            state = .safetyEnd
        case .failure:
            fail("Recording length or OGG page integrity check failed")
        }
    }

    var progress: RecordingTransferProgress {
        let phase: String
        switch state {
        case .switchingToOpus, .settlingOpus: phase = "Enabling Wireless Transcoder…"
        case .receiving: phase = isTranscode ? "Transcoding & Downloading over Bluetooth" : "Bluetooth Download"
        case .verifying: phase = "Verifying Audio Integrity"
        case .safetyEnd, .ending: phase = "Confirming Retention"
        case .restoringWavMode: phase = "Restoring WAV Mode"
        case .ready: phase = "Complete"
        case .failed: phase = error ?? "Incomplete"
        default: phase = "Preparing Download"
        }
        return RecordingTransferProgress(received: spool.received, total: max(size, spool.received), started: transferStarted, phase: phase)
    }

    var measurements: [String: Any] {
        let span = firstDataAt.flatMap { first in lastDataAt.map { $0.timeIntervalSince(first) } }
        return [
            "payload_bytes_per_packet": block,
            "unique_packets": spool.packets,
            "resumes": resumes,
            "download_max_bytes": maxBytes,
            "transcoded_wav": streamingVariableLength,
            "mode_switched_for_transcode": switchedModeForTranscode,
            "mode_restored": modeRestored,
            "data_window_seconds": span as Any? ?? NSNull(),
            "data_window_kib_per_second": span.flatMap { $0 > 0 ? Double(spool.received) / $0 / 1024 : nil } as Any? ?? NSNull(),
            "data_window_basis": "first_unique_packet_to_last_unique_packet; excludes auth/list/verification/close",
        ]
    }

    var deadlineSeconds: TimeInterval { min(21600, max(180, Double(size) / 4096 + 60)) }
    func publish(to target: URL) throws { guard state == .ready, verified else { throw ProtocolError.invalidSettings }; try spool.publish(to: target) }
    func cancel() { failImmediately("Cancelled; original recording kept.") }
    func timeout() { failImmediately("Recording download timed out; incomplete file discarded") }

    /// Builds a one-shot 0x1015 (0x1017 rec_mode=0) restore frame when tearing down mid-transcode.
    func requestModeRestoreFrame() -> Data? {
        guard switchedModeForTranscode, !modeRestored, var baseline = baselineRecAttrs, baseline.count >= 18 else { return nil }
        baseline[7] = 0
        message &+= 1
        let body = Data([1, 0x17, 0x10]) + identity + baseline
        return wallpaperFrame(0x1015, Data([UInt8(message & 255), UInt8(message >> 8)]) + body)
    }

    private func fail(_ value: String) {
        // If we switched rec_mode from WAV->OPUS, restore WAV mode before closing the channel!
        if switchedModeForTranscode && !modeRestored && pending == nil && state != .restoringWavMode {
            pendingFailureMessage = value
            verified = false
            spool.discard()
            state = .restoringWavMode
            return
        }
        failImmediately(value)
    }

    private func failImmediately(_ value: String) {
        error = value
        state = .failed
        verified = false
        spool.discard()
    }
}

/// Ogg pages carry their own non-reflected CRC32. Require complete pages and EOS.
func validOggFile(_ data: Data) -> Bool {
    var offset = 0; var finalFlags: UInt8 = 0
    guard data.count >= 27 else { return false }
    while offset < data.count {
        guard offset + 27 <= data.count, Data(data[offset..<(offset + 4)]) == Data("OggS".utf8), data[offset + 4] == 0 else { return false }
        let segments = Int(data[offset + 26]); guard offset + 27 + segments <= data.count else { return false }
        let payload = data[(offset + 27)..<(offset + 27 + segments)].reduce(0) { $0 + Int($1) }
        let end = offset + 27 + segments + payload; guard end <= data.count else { return false }
        let expected = little32(data, offset + 22); var crc: UInt32 = 0
        for i in offset..<end {
            let byte: UInt8 = (offset + 22..<offset + 26).contains(i) ? 0 : data[i]
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x80000000 == 0 ? crc << 1 : (crc << 1) ^ 0x04C11DB7 }
        }
        guard crc == expected else { return false }
        finalFlags = data[offset + 5]; offset = end
    }
    return offset == data.count && finalFlags & 4 != 0
}
