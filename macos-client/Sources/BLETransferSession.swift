import AppKit
import CoreBluetooth
import IOBluetooth

/// Dedicated CoreBluetooth BLE GATT session for wireless WAV→OGG recording transfers on FW 2.2.0.4+.
///
/// Firmware architecture (verified against FW 2.2.0.4):
/// - On-device live WAV→OGG transcoding (`leaudio_transcode_start`) requires OPUS mode (`rec_mode = 1`).
/// - Entering OPUS mode (`cg_set_record_work_mode(1)`) disables Classic BR/EDR (Port 10 / HFP / LC3),
///   whereas BLE GATT (`serviceID` / `writeID` / `notifyID`) stays connected throughout transcoding.
/// - On completion, cancellation, or error, this session restores `rec_mode = 0` (Classic WAV mode)
///   over BLE GATT before disconnecting, then automatically reconnects Classic Bluetooth for Mac audio.
final class BLETransferSession: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Stage: String {
        case releasingClassic
        case waitingBluetooth
        case connectingBLE
        case waitingPairingPrompt
        case discovering
        case authorizing
        case waitingPhysicalAuth
        case indexing
        case transferring
        case restoringBeforeClose
        case reconnectingClassic
        case finished
    }

    weak var probe: Probe?
    let id: String
    let fileID: UInt32
    let fragment: UInt16?
    let isTranscode: Bool
    let maxBytes: Int
    let started = Date()

    private var preloadedMetadata: Data?
    private var preloadedIdentity: Data?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var seenPeripherals = Set<UUID>()
    private var writer: CBCharacteristic?
    private var receiver: CBCharacteristic?
    private var stream = FrameStream()

    private var readPlan: AppControlReadPlan?
    private var listPlan: RecordingListPlan?
    private var downloadPlan: RecordingDownloadPlan?

    private var timer: Timer?
    private var stage: Stage = .releasingClassic
    private var stageStarted = Date()
    private var lastActivity = Date()
    private var requestStarted: Date?
    private var classicDisconnectSent = false
    private var lastClassicRecloseAt = Date.distantPast
    private var classicReconnectSent = false

    private var cancelled = false
    private var savedURL: URL?
    private var finalError: String?
    private var finished = false
    private var restoreFrameSent = false
    private var restorePendingMsgID: UInt16?

    init(
        probe: Probe,
        id: String,
        fileID: UInt32,
        fragment: UInt16?,
        metadata: Data?,
        identity: Data?,
        isTranscode: Bool,
        maxBytes: Int
    ) {
        self.probe = probe
        self.id = id
        self.fileID = fileID
        self.fragment = fragment
        self.preloadedMetadata = metadata
        self.preloadedIdentity = identity
        self.isTranscode = isTranscode
        self.maxBytes = maxBytes
        super.init()
    }

    var active: Bool { !finished }

    var snapshot: [String: Any] {
        if let plan = downloadPlan {
            var dict = plan.progress.json()
            dict["request_id"] = id
            dict["transport"] = "bluetooth"
            dict["can_cancel"] = !finished && stage != .restoringBeforeClose && stage != .reconnectingClassic
            return dict
        }
        let phaseText: String
        switch stage {
        case .releasingClassic:
            phaseText = "Switching Bluetooth link to wireless transfer mode…"
        case .waitingBluetooth, .connectingBLE:
            phaseText = "Connecting Mic Pro over Bluetooth LE…"
        case .waitingPairingPrompt:
            phaseText = "Triple-press Power on Mic Pro to start wireless transfer"
        case .discovering, .authorizing:
            phaseText = "Authenticating wireless transfer channel…"
        case .waitingPhysicalAuth:
            phaseText = "Single-press Power on Mic Pro to authorize"
        case .indexing:
            phaseText = "Locating recording on Mic Pro…"
        case .transferring:
            phaseText = "Transcoding & Downloading over Bluetooth"
        case .restoringBeforeClose:
            phaseText = "Restoring Mic Pro audio mode…"
        case .reconnectingClassic:
            phaseText = "Reconnecting Mic Pro audio to Mac…"
        case .finished:
            phaseText = savedURL != nil ? "Complete" : (finalError ?? "Incomplete")
        }
        return [
            "request_id": id,
            "transport": "bluetooth",
            "can_cancel": !finished && stage != .restoringBeforeClose && stage != .reconnectingClassic,
            "phase": phaseText,
            "received_bytes": 0,
            "total_bytes": 0,
            "progress_fraction": 0.0,
            "needs_pairing_prompt": stage == .waitingPairingPrompt,
        ]
    }

    private func log(_ msg: String) {
        probe?.log("BLETransfer[\(id.prefix(8))] [\(stage.rawValue)] \(msg)")
    }

    func start() {
        guard let probe = probe, !finished else { return }
        probe.bluetoothOperation = true
        probe.port10Session?.closeWarmChannel()
        if let existing = probe.peripheral {
            probe.controlWanted = false
            probe.central.cancelPeripheralConnection(existing)
        }
        stage = .releasingClassic
        stageStarted = Date()
        lastActivity = Date()
        log("Starting BLE wireless transfer for file_id=\(fileID) transcode=\(isTranscode)")

        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        timer = t
        RunLoop.main.add(t, forMode: .common)

        if let device = SystemBattery.device(), device.isConnected() {
            classicDisconnectSent = true
            log("Closing Classic Bluetooth link before opening BLE GATT")
            DispatchQueue.global(qos: .userInitiated).async {
                _ = device.closeConnection()
            }
        } else {
            beginBLE()
        }
    }

    func cancel() {
        guard !finished else { return }
        cancelled = true
        finalError = "Cancelled; original recording kept."
        log("User cancelled BLE transfer")
        downloadPlan?.cancel()
        beginRestoreAndClose()
    }

    private func beginBLE() {
        guard !finished else { return }
        stage = .waitingBluetooth
        stageStarted = Date()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func startScanningOrConnecting() {
        guard !finished, let central = central, central.state == .poweredOn else { return }
        stage = .connectingBLE
        stageStarted = Date()

        // 1. Check already-connected BLE peripherals advertising the Insta360 control service.
        let connected = central.retrieveConnectedPeripherals(withServices: [serviceID])
        if let match = connected.first(where: { ($0.name ?? "").contains(DeviceConfig.serialSuffix) }) {
            log("Found already-connected BLE peripheral: \(match.name ?? "")")
            connect(match)
            return
        }

        // 2. Try cached verified peripheral ID if present (while also scanning in case MAC rotated).
        let cached = UserDefaults.standard.string(forKey: "verifiedPeripheralID") ?? ""
        if let uuid = UUID(uuidString: cached),
           let known = central.retrievePeripherals(withIdentifiers: [uuid]).first,
           (known.name ?? "").contains(DeviceConfig.serialSuffix) {
            log("Attempting direct BLE connect to cached peripheral \(uuid) + scanning simultaneously")
            connect(known)
        }

        log("Scanning BLE advertisements for \(DeviceConfig.serialSuffix)…")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func connect(_ p: CBPeripheral) {
        guard !finished else { return }
        if let existing = peripheral, existing.identifier == p.identifier, existing.state == .connected || existing.state == .connecting {
            return
        }
        peripheral = p
        p.delegate = self
        log("Connecting BLE peripheral \(p.name ?? DeviceConfig.serialSuffix) (\(p.identifier))")
        central?.connect(p, options: nil)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !finished else { return }
        log("BLE central state=\(central.state.rawValue)")
        if central.state == .poweredOn {
            startScanningOrConnecting()
        } else if central.state == .unauthorized || central.state == .unsupported || central.state == .poweredOff {
            fail("Bluetooth LE is unavailable (state=\(central.state.rawValue)).")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard !finished, stage == .connectingBLE || stage == .waitingPairingPrompt else { return }
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let mfg = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)?.map { String(format: "%02x", $0) }.joined() ?? ""
        if seenPeripherals.insert(peripheral.identifier).inserted && !mfg.hasPrefix("4c00") {
            log("BLE seen id=\(peripheral.identifier) rssi=\(RSSI) name=\"\(localName)\" svcs=\(services.map(\.uuidString)) mfg=\(mfg)")
        }
        let lower = localName.lowercased()
        let matchesName = localName.contains(DeviceConfig.serialSuffix) || (lower.contains("insta360") && lower.contains("mic"))
        let matchesService = services.contains(serviceID) && (localName.isEmpty || lower.contains("insta") || localName.contains(DeviceConfig.serialSuffix))
        if matchesName || matchesService {
            log("Discovered Mic Pro BLE: name=\"\(localName)\" rssi=\(RSSI) id=\(peripheral.identifier)")
            central.stopScan()
            connect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !finished else { central.cancelPeripheralConnection(peripheral); return }
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: "verifiedPeripheralID")
        stage = .discovering
        stageStarted = Date()
        lastActivity = Date()
        log("BLE connected; discovering Insta360 control service")
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard !finished else { return }
        log("BLE connect failed: \(error?.localizedDescription ?? "unknown")")
        if stage == .connectingBLE || stage == .waitingPairingPrompt {
            self.peripheral = nil
            // Keep scanning for pairing advertisement
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else {
            fail("Could not connect to Mic Pro over Bluetooth LE.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard !finished else { return }
        log("BLE disconnected (stage=\(stage.rawValue), error=\(error?.localizedDescription ?? "none"))")
        writer = nil
        receiver = nil
        self.peripheral = nil
        if stage == .restoringBeforeClose || stage == .reconnectingClassic {
            beginClassicReconnect()
        } else if savedURL != nil {
            beginClassicReconnect()
        } else {
            fail("Bluetooth LE link disconnected during transfer.")
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !finished else { return }
        if let error = error {
            fail("BLE service discovery failed: \(error.localizedDescription)")
            return
        }
        guard let svc = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            fail("Mic Pro BLE control service not found.")
            return
        }
        peripheral.discoverCharacteristics([writeID, notifyID], for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !finished else { return }
        if let error = error {
            fail("BLE characteristic discovery failed: \(error.localizedDescription)")
            return
        }
        for c in service.characteristics ?? [] {
            if c.uuid == writeID { writer = c }
            if c.uuid == notifyID { receiver = c }
        }
        guard let rx = receiver, writer != nil, rx.properties.contains(.notify) else {
            fail("Mic Pro BLE control characteristics missing.")
            return
        }
        let maxW = peripheral.maximumWriteValueLength(for: writeType)
        log("BLE characteristics ready (maxWrite=\(maxW)B); subscribing to notifyID")
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !finished, characteristic.uuid == notifyID else { return }
        if let error = error {
            fail("BLE notification subscribe failed: \(error.localizedDescription)")
            return
        }
        guard characteristic.isNotifying else {
            fail("BLE notifications did not activate.")
            return
        }
        stage = .authorizing
        stageStarted = Date()
        lastActivity = Date()
        stream = FrameStream()
        readPlan = AppControlReadPlan(includeBattery: false)
        log("BLE notify active; running identity & authorization")
        advanceReadPlan()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !finished, characteristic.uuid == notifyID, let value = characteristic.value else { return }
        for frame in stream.append(value) {
            handleFrame(frame)
        }
    }

    // MARK: - Protocol State Machine over BLE GATT

    private var writeType: CBCharacteristicWriteType {
        guard let tx = writer else { return .withResponse }
        return tx.properties.contains(.write) ? .withResponse : .withoutResponse
    }

    private func sendFrame(_ data: Data) {
        guard !finished, let p = peripheral, let tx = writer, p.state == .connected else {
            fail("BLE channel closed before write completed.")
            return
        }
        let type = writeType
        let maxLen = max(20, p.maximumWriteValueLength(for: type))
        var offset = 0
        while offset < data.count {
            let end = min(data.count, offset + maxLen)
            let chunk = Data(data[offset..<end])
            p.writeValue(chunk, for: tx, type: type)
            offset = end
        }
        lastActivity = Date()
    }

    private func handleFrame(_ frame: Frame) {
        if frame.command != 0x43 {
            log(String(format: "RX cmd=%04X seq=%04X len=%d", frame.command, frame.sequence, frame.payload.count))
        }
        lastActivity = Date()

        if stage == .restoringBeforeClose {
            if frame.command == 0x1015, frame.payload.count >= 3,
               let expected = restorePendingMsgID, little16(frame.payload, 0) == expected {
                log("WAV mode restore ACK status=\(frame.payload[2])")
                restorePendingMsgID = nil
                beginClassicReconnect()
            }
            return
        }

        if let plan = downloadPlan {
            let previous = plan.state
            plan.consume(frame)
            if previous == .start, plan.state == .receiving {
                log("WAV→OGG transcode streaming started: size≈\(plan.size)B, block=\(plan.measurements["payload_bytes_per_packet"] ?? 0)B")
            }
            advanceDownload()
            return
        }

        if let list = listPlan {
            let prev = list.responses
            list.consume(frame)
            if list.responses != prev {
                requestStarted = nil
                advanceList()
            }
            return
        }

        if let read = readPlan {
            // Handle physical power-button confirmation event (0x100E)
            if frame.command == 0x100E, frame.sequence == 0, frame.payload.count >= 35,
               let idBytes = read.identity, Data(frame.payload[2..<33]) == idBytes.prefix(31),
               read.state == .awaitingConfirmation {
                log("Physical power-button authorization received over BLE")
                read.confirmationProvided()
                stage = .authorizing
                advanceReadPlan()
                return
            }
            let prev = read.state
            read.consume(frame)
            if read.state != prev {
                requestStarted = nil
                advanceReadPlan()
            }
        }
    }

    private func advanceReadPlan() {
        guard !finished, let plan = readPlan else { return }
        if plan.state == .failed {
            fail(plan.error ?? "BLE authorization failed.")
            return
        }
        if plan.state == .awaitingConfirmation {
            stage = .waitingPhysicalAuth
            stageStarted = Date()
            log("Waiting for single power-button press on Mic Pro to authorize BLE")
            return
        }
        if plan.state == .ready {
            guard let idBytes = plan.identity else {
                fail("Mic Pro identity missing after BLE auth.")
                return
            }
            if plan.common?[0] == 1 {
                fail("Stop onboard recording on Mic Pro before transferring files over Bluetooth.")
                return
            }
            preloadedIdentity = idBytes
            if let meta = preloadedMetadata {
                startDownload(metadata: meta, identity: idBytes, isTranscode: isTranscode)
            } else {
                stage = .indexing
                stageStarted = Date()
                listPlan = RecordingListPlan(preferredFileID: fileID, preferredFragment: fragment, selectedDetailsOnly: true)
                advanceList()
            }
            return
        }
        if let req = plan.nextRequest() {
            requestStarted = Date()
            sendFrame(req)
        }
    }

    private func advanceList() {
        guard !finished, let list = listPlan else { return }
        if list.state == .failed {
            fail(list.error ?? "Failed to locate recording over BLE.")
            return
        }
        if list.state == .ready {
            guard let meta = list.selectedMetadata, let idBytes = preloadedIdentity else {
                fail("Recording file_id=\(fileID) not found on Mic Pro.")
                return
            }
            let transcode = list.selectedIsTranscode || isTranscode
            listPlan = nil
            startDownload(metadata: meta, identity: idBytes, isTranscode: transcode)
            return
        }
        if let req = list.nextRequest() {
            requestStarted = Date()
            sendFrame(req)
        }
    }

    private func startDownload(metadata: Data, identity: Data, isTranscode: Bool) {
        do {
            let plan = try RecordingDownloadPlan(
                metadata: metadata,
                identity: identity,
                isTranscode: isTranscode,
                alwaysRestoreWavMode: true,
                maxBytes: maxBytes
            )
            plan.onUpdate = { [weak self] in self?.advanceDownload() }
            downloadPlan = plan
            stage = .transferring
            stageStarted = Date()
            lastActivity = Date()
            log("Starting RecordingDownloadPlan over BLE (isTranscode=\(isTranscode))")
            advanceDownload()
        } catch {
            fail("Could not prepare Bluetooth download buffer.")
        }
    }

    private func advanceDownload() {
        guard !finished, let plan = downloadPlan else { return }
        if plan.state == .failed {
            fail(plan.error ?? "Bluetooth transfer failed.")
            return
        }
        if plan.state == .ready {
            do {
                guard plan.fileURL != nil else { throw ProtocolError.invalidSettings }
                let folder = URL(fileURLWithPath: projectRoot + "/recordings/" + id)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let name = String(decoding: plan.identifier.prefix(64).prefix(while: { $0 != 0 }), as: UTF8.self)
                guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains(".."), name.hasSuffix(".ogg") else {
                    throw ProtocolError.invalidSettings
                }
                let url = folder.appendingPathComponent(name)
                try plan.publish(to: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                savedURL = url
                log("BLE WAV→OGG transfer verified and saved: \(url.path) (\(plan.size) bytes)")
                beginClassicReconnect()
            } catch {
                fail("Verified audio could not be written to disk.")
            }
            return
        }
        if let req = plan.nextRequest() {
            sendFrame(req)
        }
    }

    // MARK: - Timers & Teardown

    private func tick() {
        guard !finished else { return }
        let now = Date()
        switch stage {
        case .releasingClassic:
            if SystemBattery.device()?.isConnected() != true {
                log("Classic Bluetooth released cleanly")
                beginBLE()
            } else if now.timeIntervalSince(stageStarted) > 5.0 {
                log("Classic release timed out; proceeding with BLE connect attempt")
                beginBLE()
            }
        case .waitingBluetooth:
            if now.timeIntervalSince(stageStarted) > 6.0 {
                fail("Bluetooth LE did not power on.")
            }
        case .connectingBLE:
            keepClassicDisconnectedForBLE(now: now)
            if now.timeIntervalSince(stageStarted) >= 3.5 {
                stage = .waitingPairingPrompt
                log("Mic Pro not advertising BLE yet; prompting user to triple-press Power")
            }
        case .waitingPairingPrompt:
            keepClassicDisconnectedForBLE(now: now)
            if now.timeIntervalSince(stageStarted) > 60.0 {
                fail("Mic Pro did not enter Bluetooth LE transfer mode. Triple-press Power on Mic Pro and retry.")
            }
        case .discovering:
            if now.timeIntervalSince(stageStarted) > 10.0 {
                fail("Bluetooth LE service discovery timed out.")
            }
        case .authorizing:
            if let reqAt = requestStarted, now.timeIntervalSince(reqAt) > 5.0 {
                requestStarted = nil
                readPlan?.timeout()
                advanceReadPlan()
            }
        case .waitingPhysicalAuth:
            if now.timeIntervalSince(stageStarted) > 45.0 {
                fail("Timed out waiting for single power-button confirmation on Mic Pro.")
            }
        case .indexing:
            if let reqAt = requestStarted, now.timeIntervalSince(reqAt) > 5.0 {
                requestStarted = nil
                listPlan?.timeout()
                advanceList()
            }
        case .transferring:
            if let plan = downloadPlan {
                if plan.advanceSettleIfReady(now: now) {
                    advanceDownload()
                    return
                }
                if now.timeIntervalSince(stageStarted) > plan.deadlineSeconds {
                    plan.timeout()
                    advanceDownload()
                    return
                }
                if plan.state != .verifying, now.timeIntervalSince(lastActivity) > 25.0 {
                    plan.timeout()
                    advanceDownload()
                    return
                }
            }
        case .restoringBeforeClose:
            if now.timeIntervalSince(stageStarted) > 2.2 {
                log("Restore wait finished; proceeding to reconnect Classic BT")
                beginClassicReconnect()
            }
        case .reconnectingClassic:
            if SystemBattery.device()?.isConnected() == true {
                log("Classic Bluetooth audio restored automatically!")
                complete()
            } else if now.timeIntervalSince(stageStarted) > 7.5 {
                log("Classic Bluetooth reconnect window elapsed; finishing reply")
                complete()
            }
        case .finished:
            break
        }
    }

    private func keepClassicDisconnectedForBLE(now: Date) {
        // FW 2.2.0.4 turns off BLE advertising whenever Classic BT reconnects (conn=1); keep Classic released while waiting for BLE.
        guard now.timeIntervalSince(lastClassicRecloseAt) >= 2.0,
              let device = SystemBattery.device(), device.isConnected() else { return }
        lastClassicRecloseAt = now
        log("Classic BT reconnected while waiting for BLE; releasing Classic link so BLE advertising stays active")
        DispatchQueue.global(qos: .userInitiated).async {
            _ = device.closeConnection()
        }
    }

    private func fail(_ message: String) {
        guard !finished else { return }
        if finalError == nil { finalError = message }
        log("Fail: \(message)")
        beginRestoreAndClose()
    }

    private func beginRestoreAndClose() {
        guard !finished, stage != .restoringBeforeClose, stage != .reconnectingClassic else { return }
        if !restoreFrameSent,
           let p = peripheral, p.state == .connected, writer != nil,
           let restoreFrame = downloadPlan?.requestModeRestoreFrame() {
            restoreFrameSent = true
            stage = .restoringBeforeClose
            stageStarted = Date()
            if restoreFrame.count >= 11 {
                restorePendingMsgID = little16(restoreFrame, 9)
            }
            log("Sending 0x1015 (rec_mode=0) to restore Classic WAV mode before closing BLE")
            sendFrame(restoreFrame)
            return
        }
        beginClassicReconnect()
    }

    private func beginClassicReconnect() {
        guard !finished, stage != .reconnectingClassic else { return }
        stage = .reconnectingClassic
        stageStarted = Date()
        central?.stopScan()
        if let p = peripheral {
            central?.cancelPeripheralConnection(p)
        }
        peripheral = nil
        writer = nil
        receiver = nil

        guard let device = SystemBattery.device(), probe?.handoffSuppressed != true else {
            complete()
            return
        }
        if device.isConnected() {
            complete()
            return
        }
        guard !classicReconnectSent else { return }
        classicReconnectSent = true
        log("Reconnecting Classic Bluetooth after BLE transfer…")
        DispatchQueue.global(qos: .userInitiated).async {
            // Brief settle for Mic Pro radio to switch back from BLE OPUS to Classic BR/EDR connectable.
            Thread.sleep(forTimeInterval: 0.9)
            _ = device.openConnection()
        }
    }

    private func complete() {
        guard !finished else { return }
        finished = true
        stage = .finished
        timer?.invalidate()
        timer = nil
        central?.stopScan()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        central = nil

        guard let probe = probe else { return }
        probe.lastRecordingTransferEndedAt = Date()
        probe.bluetoothOperation = false
        if probe.bleTransferSession === self {
            probe.bleTransferSession = nil
        }
        probe.refreshBatteryDisplay()

        let success = !cancelled && savedURL != nil
        let audioConnected = SystemBattery.device()?.isConnected() == true
        let payload: [String: Any] = [
            "ok": success,
            "action": "recordings-download",
            "file": savedURL?.path as Any? ?? NSNull(),
            "bytes": savedURL == nil ? NSNull() : (downloadPlan?.size ?? 0) as Any,
            "cancelled": cancelled,
            "transport": "bluetooth",
            "ble_transcode": true,
            "integrity": savedURL == nil ? NSNull() : "packet_crc16+ogg_page_crc32+eos+manifest_size",
            "device_crc_matches": downloadPlan?.deviceCRCMatches as Any? ?? NSNull(),
            "measurements": downloadPlan?.measurements as Any? ?? NSNull(),
            "audio_connected": audioConnected,
            "audio_connection_changed": true,
            "elapsed_seconds": Date().timeIntervalSince(started),
            "error": success ? NSNull() : (finalError ?? "Bluetooth transfer did not complete.") as Any,
        ]
        probe.agentReply(id, payload)
    }
}
