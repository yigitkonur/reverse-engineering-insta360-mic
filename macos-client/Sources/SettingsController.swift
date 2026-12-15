import Foundation
import IOBluetooth

/// Guarded Port 10 direct session for physical authorization (0x100E), full 18-setting read, and guarded whole-group SET.
final class Port10DirectSession: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum Mode { case idle, authorize, settingsGet, settingsSet }

    weak var probe: Probe?
    private(set) var mode: Mode = .idle
    private var channel: IOBluetoothRFCOMMChannel?
    private var stream = FrameStream()
    private var timer: Timer?
    private var warmIdleTimer: Timer?

    private var requestID: String?
    private var startedAt: Date?
    private var waitTimeout: TimeInterval = 60
    private var pending: (UInt16, UInt16)?
    private var messageID: UInt16 = 0x900
    private(set) var stage = "idle"
    private(set) var statusMessage = ""
    private(set) var lastRecAttrsData: Data?

    var onStateChange: ((String, String) -> Void)?
    var onCompleted: ((Mode, [String: Any]) -> Void)?

    private var identity: Data?
    private var wallpaperInventory: Data?
    private var commonData: Data?
    private var moreData: Data?
    private var recAttrsData: Data?
    private var batteryInfo: BatteryInfo?

    // For guarded settingsSet (single or atomic multi-field group batch)
    private var setGroup: TXSettingsCodec.Group?
    private var setChanges: [(String, String)] = []
    private var setField: String?
    private var setValue: String?
    private var requestedTargets: [(field: String, expectedByte: UInt8, offset: Int)] = []
    private var baselineGroupBytes: Data?
    private var proposedGroupBytes: Data?
    private var beforeSemantic: Any?
    private var afterSemantic: Any?
    private var setSent = false
    private var verifyRetryCount = 0
    private var verifyScheduleToken: UInt64 = 0
    private var asyncCompletion: (([String: Any]) -> Void)?

    var active: Bool { mode != .idle }
    var waitingForPowerButton: Bool { stage == "waiting_button" }

    init(probe: Probe) {
        self.probe = probe
        super.init()
    }

    func startAuthorize(id: String?, timeout: TimeInterval = 90) {
        waitTimeout = max(10, min(180, timeout))
        start(id: id, mode: .authorize)
    }

    func startSettingsGet(id: String?) {
        waitTimeout = 15
        start(id: id, mode: .settingsGet)
    }

    func startSettingsSet(id: String?, group: TXSettingsCodec.Group, field: String, value: String) {
        startSettingsSetBatch(id: id, group: group, changes: [(field, value)])
    }

    func startSettingsSetBatch(
        id: String?,
        group: TXSettingsCodec.Group,
        changes: [(String, String)],
        completion: (([String: Any]) -> Void)? = nil
    ) {
        self.setGroup = group
        self.setChanges = changes
        self.setField = changes.first?.0
        self.setValue = changes.first?.1
        self.requestedTargets = []
        self.verifyRetryCount = 0
        self.verifyScheduleToken &+= 1
        self.asyncCompletion = completion
        self.waitTimeout = 15
        start(id: id, mode: .settingsSet)
    }

    func cancel() {
        warmIdleTimer?.invalidate()
        warmIdleTimer = nil
        if !active {
            closeWarmChannel()
            return
        }
        finish(error: "cancelled_by_user")
    }

    /// Immediately releases any idle warm Port 10 RFCOMM channel before another transport opens.
    /// Returns true if an open warm channel was actually closed (callers should allow ~250ms before reopening Port 10).
    @discardableResult
    func closeWarmChannel() -> Bool {
        warmIdleTimer?.invalidate()
        warmIdleTimer = nil
        guard mode == .idle, let ch = channel else { return false }
        channel = nil
        _ = ch.close()
        return true
    }

    private func scheduleWarmClose() {
        warmIdleTimer?.invalidate()
        let t = Timer(timeInterval: 4.5, repeats: false) { [weak self] _ in
            self?.closeWarmChannel()
        }
        warmIdleTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func setStage(_ newStage: String, _ message: String) {
        stage = newStage
        statusMessage = message
        onStateChange?(newStage, message)
    }

    private func start(id: String?, mode: Mode) {
        guard let probe = probe else { return }
        guard !active, !probe.deviceTransactionBusy else {
            let reply: [String: Any] = ["ok": false, "error": "busy"]
            let cb = asyncCompletion; asyncCompletion = nil
            if let id = id { probe.agentReply(id, reply) }
            cb?(reply)
            onCompleted?(mode, reply)
            return
        }
        guard !probe.handoffSuppressed else {
            let reply: [String: Any] = ["ok": false, "error": "handed_off; return-to-mac required"]
            let cb = asyncCompletion; asyncCompletion = nil
            if let id = id { probe.agentReply(id, reply) }
            cb?(reply)
            onCompleted?(mode, reply)
            return
        }
        guard let device = SystemBattery.device(), device.isConnected(), probe.primaryControlAvailable else {
            let reply: [String: Any] = ["ok": false, "error": "port10_control_unavailable"]
            let cb = asyncCompletion; asyncCompletion = nil
            if let id = id { probe.agentReply(id, reply) }
            cb?(reply)
            onCompleted?(mode, reply)
            return
        }
        self.requestID = id
        self.mode = mode
        self.startedAt = Date()
        self.stream = FrameStream()
        self.pending = nil
        self.identity = nil
        self.wallpaperInventory = nil
        self.commonData = nil
        self.moreData = nil
        self.recAttrsData = nil
        self.batteryInfo = nil
        self.baselineGroupBytes = nil
        self.proposedGroupBytes = nil
        self.setSent = false
        warmIdleTimer?.invalidate()
        warmIdleTimer = nil

        // Fast warm-channel path: reuse open RFCOMM Port 10 for rapid Mute/Gain/Tone toggles (~95ms vs ~700ms).
        if mode == .settingsSet, let existing = channel, existing.isOpen(),
           probe.authorized, let cachedID = probe.identity, let grp = setGroup {
            self.identity = cachedID
            setStage("set_baseline", "Updating \(setField ?? "setting")…")
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
            timer = t
            RunLoop.main.add(t, forMode: .common)
            send(0x1014, body: groupQueryBody(grp, id: cachedID))
            return
        }

        if let stale = channel {
            channel = nil
            _ = stale.close()
        }

        setStage("opening", "Connecting to microphone…")

        probe.log("Port 10 direct session starting (\(mode))")
        var ch: IOBluetoothRFCOMMChannel?
        let res = device.openRFCOMMChannelAsync(&ch, withChannelID: 10, delegate: self)
        self.channel = ch
        if res != kIOReturnSuccess {
            finish(error: String(format: "port10_open_failed_0x%08X", res))
            return
        }
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func tick() {
        guard let started = startedAt else { return }
        if Date().timeIntervalSince(started) > waitTimeout {
            finish(error: stage == "waiting_button" ? "authorization_timeout_waiting_for_power_button" : "port10_timeout")
        }
    }

    private func send(_ cmd: UInt16, body: Data) {
        guard let ch = channel else { finish(error: "channel_closed"); return }
        messageID &+= 1
        pending = (cmd, messageID)
        let payload = Data([UInt8(messageID & 0xFF), UInt8(messageID >> 8)]) + body
        var bytes = Array(wallpaperFrame(cmd, payload))
        if cmd == 0x1015 { probe?.lastControlMutationAt = Date() }
        let res = bytes.withUnsafeMutableBytes { ch.writeSync($0.baseAddress, length: UInt16($0.count)) }
        if res != kIOReturnSuccess {
            finish(error: String(format: "port10_write_failed_0x%08X", res))
        }
    }

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.active else {
                _ = rfcommChannel?.close()
                return
            }
            guard error == kIOReturnSuccess else {
                self.finish(error: String(format: "port10_open_status_0x%08X", error))
                return
            }
            self.channel = rfcommChannel
            // Fast path when already authorized in session: skip redundant 0x1009/0x100D on settingsSet.
            if self.mode == .settingsSet, let probe = self.probe, probe.authorized, let cachedID = probe.identity, let grp = self.setGroup {
                self.identity = cachedID
                self.stage = "set_baseline"
                self.send(0x1014, body: self.groupQueryBody(grp, id: cachedID))
                return
            }
            self.stage = "identity"
            self.send(0x1009, body: Data())
        }
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let chunk = Data(bytes: dataPointer, count: dataLength)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.active else { return }
            for frame in self.stream.append(chunk) {
                self.handleFrame(frame)
                if !self.active { break }
            }
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.warmIdleTimer?.invalidate()
            self.warmIdleTimer = nil
            self.channel = nil
            guard self.active else { return }
            self.finish(error: "port10_closed_before_completion")
        }
    }

    private func handleFrame(_ frame: Frame) {
        guard frame.sequence >> 14 == 0 else { return }
        if frame.command == 0x100E && stage == "waiting_button", let id = identity {
            probe?.log("Port 10: received 0x100E physical power-button confirmation!")
            setStage("auth_recheck", "Power button confirmed! Reading full 18 settings…")
            send(0x100D, body: id)
            return
        }
        guard let pending = pending, frame.command == pending.0, frame.payload.count >= 3,
              little16(frame.payload, 0) == pending.1 else { return }
        self.pending = nil
        let status = frame.payload[2]
        let body = Data(frame.payload.dropFirst(3))

        switch stage {
        case "identity":
            guard status == 0, body.count >= 34, body[0] == 1 else { finish(error: "invalid_identity_response"); return }
            let raw = Data(body[1..<33])
            let serial = String(decoding: raw.dropFirst(16).prefix(while: { $0 != 0 }), as: UTF8.self)
            guard serial.hasSuffix(DeviceConfig.serialSuffix) else { finish(error: "serial_suffix_mismatch"); return }
            identity = raw
            wallpaperInventory = body
            stage = "auth"
            send(0x100D, body: raw)

        case "auth", "auth_recheck":
            guard status == 0, body.count == 33, body.prefix(32) == identity else { finish(error: "invalid_auth_response"); return }
            if body[32] == 1 {
                if mode == .authorize && stage == "auth" {
                    setStage("waiting_button", "Press the physical Power button on your Mic Pro TX once to authorize…")
                    probe?.log("Port 10: waiting for single physical power-button press on TX...")
                    return
                }
                finish(error: "needs_physical_authorization")
                return
            }
            guard body[32] == 0, let id = identity else { finish(error: "unknown_auth_state"); return }
            probe?.authorized = true
            probe?.identity = id
            if mode == .settingsSet, let grp = setGroup {
                setStage("set_baseline", "Reading preflight baseline for \(grp.rawValue)…")
                send(0x1014, body: groupQueryBody(grp, id: id))
            } else {
                setStage("common", "Reading TX Common & TX More settings…")
                send(0x1014, body: groupQueryBody(.txCommon, id: id))
            }

        case "common":
            guard status == 0, let id = identity,
                  let vals = try? settingsResponse(body, identity: id, group: 0x1000) else {
                finish(error: "invalid_common_response"); return
            }
            commonData = vals
            probe?.latestCommon = vals
            stage = "more"
            send(0x1014, body: groupQueryBody(.txMore, id: id))

        case "more":
            guard status == 0, let id = identity,
                  let vals = try? settingsResponse(body, identity: id, group: 0x1012) else {
                finish(error: "invalid_more_response"); return
            }
            moreData = vals
            probe?.latestMore = vals
            probe?.moreSettings = vals
            stage = "rec_attrs"
            send(0x1014, body: Data([0x17, 0x10, 0, 0]) + id)

        case "rec_attrs":
            if status == 0, let id = identity, body.count >= 38, body.prefix(32) == id, little16(body, 32) == 0x1017 {
                let payloadEnd = body.count == 55 ? 52 : body.count
                recAttrsData = Data(body[34..<payloadEnd])
                lastRecAttrsData = recAttrsData
                probe?.autoDeleteAfterTransfer = body[37] != 0
            } else {
                probe?.log("Port 10 0x1017 rec_attrs unexpected reply: status=\(status) len=\(body.count)")
            }
            stage = "battery"
            send(0x1005, body: Data())

        case "battery":
            if status == 0, let id = identity {
                batteryInfo = BatteryInfo.decode(body, identity: id)
                if let b = batteryInfo {
                    probe?.batteryPowerReading = BatteryPowerReading(info: b, at: Date())
                    probe?.batteryLevel = b.percent
                }
            }
            if probe?.firmwareVersion == nil {
                stage = "version"
                send(0x1001, body: Data())
            } else {
                finish(error: nil)
            }

        case "version":
            if status == 0, body.count >= 32 {
                let fw = String(decoding: body[16..<32].prefix(while: { $0 != 0 }), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !fw.isEmpty {
                    probe?.firmwareVersion = fw
                    probe?.log("Port 10 firmware version: \(fw)")
                }
            }
            finish(error: nil)

        case "set_baseline":
            if status != 0 {
                probe?.authorized = false
                stage = "identity"
                send(0x1009, body: Data())
                return
            }
            guard let id = identity, let grp = setGroup, !setChanges.isEmpty,
                  let vals = try? settingsResponse(body, identity: id, group: grp.code) else {
                finish(error: "invalid_baseline_settings"); return
            }
            do {
                let plan = try TXSettingsCodec.planMultiChange(group: grp, data: vals, changes: setChanges)
                baselineGroupBytes = vals
                proposedGroupBytes = plan.proposed
                requestedTargets = plan.requestedTargets
                beforeSemantic = plan.changedFields.first?.before ?? ""
                afterSemantic = plan.changedFields.first?.after ?? ""
                if plan.changedFields.isEmpty {
                    // Already at exact target values — verified no-op!
                    if grp == .txCommon { commonData = vals; probe?.latestCommon = vals }
                    else { moreData = vals; probe?.latestMore = vals; probe?.moreSettings = vals }
                    finish(error: nil)
                    return
                }
                guard !setSent else { finish(error: "duplicate_set_blocked"); return }
                setSent = true
                stage = "set_write"
                let writeBody = Data([1, UInt8(grp.code & 0xFF), UInt8(grp.code >> 8)]) + id + plan.proposed
                send(0x1015, body: writeBody)
            } catch {
                finish(error: "invalid_setting_value")
            }

        case "set_write":
            guard status == 0, body.isEmpty, let id = identity, let grp = setGroup else {
                finish(error: "device_rejected_set_status_\(status)"); return
            }
            // Wait for TX DSP / internal flash WAV open-close to settle before postflight readback.
            let includesRecording = setChanges.contains { $0.0 == "recording" }
            let settleDelay: TimeInterval = includesRecording ? 0.28 : 0.12
            stage = "set_verify_wait"
            verifyScheduleToken &+= 1
            let token = verifyScheduleToken
            DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { [weak self] in
                guard let self = self, self.active, self.verifyScheduleToken == token else { return }
                self.stage = "set_verify"
                self.send(0x1014, body: self.groupQueryBody(grp, id: id))
            }

        case "set_verify":
            guard status == 0, let id = identity, let grp = setGroup,
                  let vals = try? settingsResponse(body, identity: id, group: grp.code) else {
                finish(error: "postflight_readback_failed"); return
            }
            if grp == .txCommon { commonData = vals; probe?.latestCommon = vals }
            else { moreData = vals; probe?.latestMore = vals; probe?.moreSettings = vals }
            if !TXSettingsCodec.matchesTargets(data: vals, targets: requestedTargets) {
                if verifyRetryCount < 1 {
                    verifyRetryCount += 1
                    stage = "set_verify_wait"
                    verifyScheduleToken &+= 1
                    let token = verifyScheduleToken
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                        guard let self = self, self.active, self.verifyScheduleToken == token else { return }
                        self.stage = "set_verify"
                        self.send(0x1014, body: self.groupQueryBody(grp, id: id))
                    }
                    return
                }
                probe?.log("Port 10 postflight mismatch on \(grp.rawValue): expected=\(requestedTargets.map { "\($0.field)=\($0.expectedByte)" }.joined(separator: ",")) got=\(vals.map { String(format: "%02x", $0) }.joined(separator: " "))")
                finish(error: "postflight_mismatch_after_set")
                return
            }
            finish(error: nil)

        default:
            break
        }
    }

    private func groupQueryBody(_ group: TXSettingsCodec.Group, id: Data) -> Data {
        Data([UInt8(group.code & 0xFF), UInt8(group.code >> 8), 0, 0]) + id
    }

    private func finish(error: String?) {
        timer?.invalidate()
        timer = nil
        let finishedMode = mode
        mode = .idle
        setStage("idle", error == nil ? "Complete" : "Error: \(error!)")
        if error == nil {
            probe?.consecutiveTelemetryTimeouts = 0
        }
        if error == nil, channel?.isOpen() == true, finishedMode == .settingsSet || finishedMode == .settingsGet || finishedMode == .authorize {
            scheduleWarmClose()
        } else if let ch = channel {
            channel = nil
            _ = ch.close()
        }
        var reply: [String: Any] = ["ok": error == nil]
        if let error = error { reply["error"] = error }
        if finishedMode == .authorize || finishedMode == .settingsGet {
            reply["authorized"] = error == nil
            if let c = commonData, let decoded = try? TXSettingsCodec.decode(group: .txCommon, data: c) {
                reply["tx_common"] = decoded
                reply["tx_common_hex"] = c.map { String(format: "%02x", $0) }.joined(separator: " ")
            }
            if let m = moreData, let decoded = try? TXSettingsCodec.decode(group: .txMore, data: m) {
                reply["tx_more"] = decoded
                reply["tx_more_hex"] = m.map { String(format: "%02x", $0) }.joined(separator: " ")
            }
            if let r = recAttrsData {
                reply["recording_attrs_hex"] = r.map { String(format: "%02x", $0) }.joined(separator: " ")
                reply["auto_delete_after_transfer"] = r[3] != 0
            }
            if let b = batteryInfo {
                reply["battery"] = [
                    "percent": b.percent,
                    "power_connected": b.powerType == 1,
                    "charging": b.powerType == 1 && b.percent < 100,
                ]
            }
        } else if finishedMode == .settingsSet {
            reply["group"] = setGroup?.rawValue ?? ""
            reply["field"] = setField ?? ""
            reply["before"] = beforeSemantic ?? NSNull()
            reply["after"] = afterSemantic ?? NSNull()
            reply["before_hex"] = baselineGroupBytes?.map { String(format: "%02x", $0) }.joined(separator: " ") ?? ""
            reply["after_hex"] = proposedGroupBytes?.map { String(format: "%02x", $0) }.joined(separator: " ") ?? ""
            reply["verified"] = error == nil
        }
        let id = requestID
        requestID = nil
        let cb = asyncCompletion
        asyncCompletion = nil
        if let error = error {
            probe?.log("Port 10 direct session finished (\(finishedMode)) error=\(error)")
        }
        if let id = id {
            probe?.agentReply(id, reply)
        }
        if let probe = probe {
            probe.refreshBatteryDisplay()
            cb?(reply)
            onCompleted?(finishedMode, reply)
            if error == nil, let inv = wallpaperInventory {
                probe.scheduleAutoSyncWallpaperIfNeeded(inventory: inv)
            }
            Task { @MainActor in
                probe.studioStore.syncFromProbe()
            }
        } else {
            cb?(reply)
            onCompleted?(finishedMode, reply)
        }
    }
}
