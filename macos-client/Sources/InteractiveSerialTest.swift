import AppKit
import IOBluetooth

/// User-driven transport experiment; optional guarded pulse, no routing or recording changes.
final class InteractiveSerialTest: NSObject, NSWindowDelegate, IOBluetoothRFCOMMChannelDelegate {
    weak var probe: Probe?
    let window: NSWindow
    let phase = NSTextField(labelWithString: "Ready to Test")
    let countdown = NSTextField(labelWithString: "3 → Open → 5s → Close")
    let detail = NSTextField(wrappingLabelWithString: "Re-enable voice input and keep speaking. Click Start and observe which stage drops audio.")
    let timeline = NSTextField(wrappingLabelWithString: "Click “Audio Dropped” or “Audio Restored” to log when you hear the change.")
    var startButton: NSButton!
    var holdMode: NSButton!
    var portSelector: NSPopUpButton!
    var selectedPort: BluetoothRFCOMMChannelID = 12
    var closeButton: NSButton!
    var keepOpen = false
    var acknowledgementProbe = false
    var tencentStream = TencentStream()
    var appStream = FrameStream()
    var recordingCancelled = false
    var recordingDownloadFragment: UInt16?
    var recordingDownloadStarted: Date?
    var recordingDownloadMaxBytes = 512*1024*1024
    var recordingDownloadID: UInt32?
    var recordingDownloadPlan: RecordingDownloadPlan?
    var recordingDownloadURL: URL?
    var recordingBLEHandoff: (id: String, fileID: UInt32, fragment: UInt16?, metadata: Data, identity: Data, maxBytes: Int)?
    var recordingActivity = Date()
    var recordingsRequested = false
    var recordingListPlan: RecordingListPlan?
    var readPlan: AppControlReadPlan?
    var pulseRequested = false
    var requestedKind: AppControlPulsePlan.Kind = .noise
    var requestedLEDHold: TimeInterval = 0.18
    var requestedLEDCycles = 1
    var appPulseError: String?
    var agentRequestID: String?
    var wallpaperRequested = false
    var uploadAction: String?
    var uploadImagePath: String?
    var uploadBackupPath: String?
    var uploadAssets: PreparedWallpaperUpload?
    var wallpaperUploadPlan: WallpaperUploadPlan?
    var uploadWaitUntil: Date?
    var wallpaperReadPlan: WallpaperReadPlan?
    var wallpaperLastActivity = Date()
    var wallpaperBackupURL: URL?
    var wallpaperError: String?
    var telemetryCompletion: ((AppControlReadPlan?) -> Void)?
    var inputWasRunning = false
    var appPulsePlan: AppControlPulsePlan?
    var requestStarted: Date?
    var confirmationButton: NSButton!
    var observations: [NSButton] = []
    var channel: IOBluetoothRFCOMMChannel?
    var timer: Timer?
    var stream = SerialPacketStream()
    var testID: UUID?
    var started: Date?
    var opened: Date?
    var transitionStarted: Date?
    var stage = "Ready"
    var events: [String] = []
    var busy = false

    init(probe: Probe) {
        self.probe = probe
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled,.closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Mic Pro · Interactive Audio Test"
        window.isReleasedWhenClosed = false; window.delegate = self
        let root = window.contentView!
        phase.font = .systemFont(ofSize: 26, weight: .semibold)
        phase.frame = NSRect(x: 28, y: 338, width: 544, height: 36); root.addSubview(phase)
        countdown.font = .monospacedDigitSystemFont(ofSize: 32, weight: .medium)
        countdown.frame = NSRect(x: 28, y: 284, width: 544, height: 44); root.addSubview(countdown)
        detail.frame = NSRect(x: 28, y: 230, width: 544, height: 48); root.addSubview(detail)
        holdMode = NSButton(checkboxWithTitle: "Keep Serial Open (Manual Close)", target: self, action: #selector(previewMode))
        holdMode.frame = NSRect(x: 28, y: 202, width: 260, height: 26); root.addSubview(holdMode)
        portSelector = NSPopUpButton(frame: NSRect(x: 300, y: 202, width: 118, height: 26), pullsDown: false)
        portSelector.addItems(withTitles: ["Audio 12", "Tencent 11", "Settings 10"])
        portSelector.item(at: 0)?.tag = 12; portSelector.item(at: 1)?.tag = 11; portSelector.item(at: 2)?.tag = 10
        root.addSubview(portSelector)
        closeButton = NSButton(title: "Close Serial", target: self, action: #selector(manualClose))
        closeButton.frame = NSRect(x: 424, y: 201, width: 146, height: 28)
        closeButton.isEnabled = false; root.addSubview(closeButton)
        startButton = NSButton(title: "Start Read-Only Test", target: self, action: #selector(start))
        startButton.bezelStyle = .rounded; startButton.frame = NSRect(x: 24, y: 170, width: 174, height: 34); root.addSubview(startButton)
        for (index, title) in ["Audio Dropped", "Audio Restored"].enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(observe(_:)))
            button.tag = index; button.isEnabled = false; button.bezelStyle = .rounded
            button.frame = NSRect(x: 210 + index * 184, y: 170, width: 174, height: 34)
            observations.append(button); root.addSubview(button)
        }
        timeline.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        timeline.frame = NSRect(x: 28, y: 22, width: 544, height: 105); root.addSubview(timeline)
        confirmationButton = NSButton(title: "Power Key Pressed, Continue", target: self, action: #selector(confirmAuthorization))
        confirmationButton.frame = NSRect(x: 28, y: 134, width: 260, height: 28)
        confirmationButton.isEnabled = false; root.addSubview(confirmationButton)
        window.center()
    }
    @objc func previewMode() {
        guard !busy else { return }
        countdown.stringValue = holdMode.state == .on ? "3 → Open → Manual Close" : "3 → Open → 5s → Close"
    }
    func show() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    func note(_ message: String) {
        let elapsed = started.map { Date().timeIntervalSince($0) } ?? 0
        let line = String(format: "+%.2fs [%@] %@", elapsed, stage, message)
        events.append(line); timeline.stringValue = events.suffix(8).joined(separator: "\n")
        probe?.log("Interactive test \(testID?.uuidString ?? "-") " + line)
    }
    func startTelemetry(completion: @escaping (AppControlReadPlan?) -> Void) {
        guard !busy else { completion(nil); return }
        telemetryCompletion = completion; pulseRequested = false
        portSelector.selectItem(at: 2); holdMode.state = .off
        start()
        guard busy else { telemetryCompletion = nil; completion(nil); return }
        open()
    }
    func startRecordings(id: String, fileID: UInt32? = nil, fragment: UInt16? = nil, maxBytes: Int = 512*1024*1024) {
        recordingDownloadMaxBytes=maxBytes
        guard !busy else { probe?.agentReply(id,["ok":false,"error":"busy"]); return }
        recordingCancelled=false;recordingDownloadFragment = fragment; recordingDownloadStarted = nil
        recordingDownloadID = fileID; recordingDownloadURL = nil; recordingDownloadPlan = nil; recordingBLEHandoff = nil
        agentRequestID = id; recordingsRequested = true; pulseRequested = false
        portSelector.selectItem(at:2); holdMode.state = .on; start()
        guard busy else { recordingsRequested = false; agentRequestID = nil; probe?.agentReply(id,["ok":false,"error":"control unavailable"]); return }
        open()
    }
    func advanceRecordings() {
        guard let plan = recordingListPlan, busy, stage == "Open" else { return }
        if let id = agentRequestID {
            let found = plan.state == .list ? plan.total : (plan.selectedDetailsOnly ? 1 : plan.total)
            let details = plan.metadata.count
            let scanning = plan.state == .list
            probe?.recordingFilesWindow?.updateProgress(id: id, found: found, details: details, scanning: scanning)
            Task { @MainActor [weak self] in
                self?.probe?.studioStore.updateRecordingScanProgress(id: id, found: found, details: details, scanning: scanning)
            }
        }
        if plan.state == .failed { requestStarted = nil; close(); return }
        if plan.state == .ready {
            requestStarted = nil
            if let fid = recordingDownloadID {
                guard let metadata = plan.selectedMetadata,
                      let identity = readPlan?.identity,
                      readPlan?.common?[0] == 0 else {
                    note("Only completed listed recordings can be downloaded; stop onboard recording first")
                    close()
                    return
                }
                if plan.selectedIsTranscode, let id = agentRequestID {
                    // FW 2.2.0.4 live WAV→OGG transcoding requires OPUS mode (rec_mode=1), which disconnects Classic BR/EDR.
                    // Hand off cleanly to CoreBluetooth BLE GATT, which remains connected throughout transcode & restores WAV mode.
                    recordingBLEHandoff = (id: id, fileID: fid, fragment: recordingDownloadFragment, metadata: metadata, identity: identity, maxBytes: recordingDownloadMaxBytes)
                    note("WAV→OGG transcode requires BLE GATT on FW 2.2.0.4+; closing Port 10 and handing off to BLETransferSession")
                    close()
                    return
                }
                guard let download = try? RecordingDownloadPlan(metadata: metadata, identity: identity, isTranscode: false, maxBytes: recordingDownloadMaxBytes) else {
                    note("Could not initialize recording download plan")
                    close()
                    return
                }
                download.onUpdate = { [weak self] in self?.advanceRecordingDownload() }
                recordingDownloadPlan = download; recordingDownloadStarted = Date(); recordingActivity = Date(); advanceRecordingDownload()
            } else { close() }
            return
        }
        if let data = plan.nextRequest(), let channel = channel {
            var bytes = Array(data); requestStarted = Date()
            let code = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress,length:UInt16($0.count)) }
            note("Recording read-only request sent, status=\(code)")
            if code != 0 { plan.timeout(); close() }
        }
    }
    func advanceRecordingDownload() {
        guard busy, stage == "Open", let plan = recordingDownloadPlan else { return }
        if plan.state == .failed { note(plan.error ?? "Download failed"); close(); return }
        if plan.state == .ready {
            do {
                guard plan.fileURL != nil, let id = agentRequestID else { throw ProtocolError.invalidSettings }
                let folder = URL(fileURLWithPath:projectRoot + "/recordings/" + id)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let name = String(decoding:plan.identifier.prefix(64).prefix(while:{$0 != 0}),as:UTF8.self)
                guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains(".."), name.hasSuffix(".ogg") else { throw ProtocolError.invalidSettings }
                let url = folder.appendingPathComponent(name)
                try plan.publish(to:url); try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
                recordingDownloadURL = url; note("Recording download complete; saved \(plan.size) bytes")
            } catch { note("Failed to save recording") }
            close(); return
        }
        if let data = plan.nextRequest(), let channel = channel {
            var bytes = Array(data); recordingActivity = Date()
            let code = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress,length:UInt16($0.count)) }
            note("Recording transfer request sent, status=\(code)")
            if code != 0 { plan.timeout(); close() }
        }
    }
    func startWallpaperUpload(id: String, action: String, image: String?, backup: String) {
        guard !busy else { probe?.agentReply(id,["ok":false,"error":"busy"]); return }
        agentRequestID = id; uploadAction = action; uploadImagePath = image; uploadBackupPath = backup
        wallpaperRequested = false; pulseRequested = false
        portSelector.selectItem(at:2); holdMode.state = .on; start()
        guard busy else { agentRequestID = nil; uploadAction = nil; probe?.agentReply(id,["ok":false,"error":"control unavailable"]); return }
        open()
    }
    func startWallpaperBackup(id: String) {
        guard !busy else { probe?.agentReply(id,["ok":false,"error":"busy"]); return }
        agentRequestID = id; wallpaperRequested = true; pulseRequested = false
        portSelector.selectItem(at:2); holdMode.state = .on
        start()
        guard busy else { agentRequestID = nil; wallpaperRequested = false; probe?.agentReply(id,["ok":false,"error":"control unavailable"]); return }
        open()
    }
    func startAgent(id: String, kind: AppControlPulsePlan.Kind = .noise, ledHold: TimeInterval = 0.18, cycles: Int = 1) {
        guard !busy else { probe?.agentReply(id, ["ok": false, "error": "busy"]); return }
        agentRequestID = id; pulseRequested = true; requestedKind = kind; requestedLEDHold = ledHold; requestedLEDCycles = cycles; appPulseError = nil; portSelector.selectItem(at: 2); holdMode.state = .off
        start()
        guard busy else { agentRequestID = nil; pulseRequested = false; probe?.agentReply(id, ["ok": false, "error": "primary_control_unavailable"]); return }
        open() // User-requested production pulse has no experimental countdown or popup.
    }
    @objc func start() {
        guard let probe = probe, !probe.handoffSuppressed, !busy, !probe.bluetoothOperation,
              probe.bleTransferSession?.active != true, probe.port10Session?.active != true, probe.lc3Session?.active != true,
              probe.pulseWorkflow == nil, probe.serialPulse == nil,
              probe.peripheral == nil, (portSelector.selectedItem?.tag == 10 ? probe.primaryControlAvailable : probe.serialHapticAvailable) else { detail.stringValue = "Keep Mic Pro connected via audio Bluetooth and wait for other operations to finish."; return }
        guard PowerMonitor.usage()["mic_input_running"] as? Bool == true || ((acknowledgementProbe && portSelector.selectedItem?.tag == 11) || portSelector.selectedItem?.tag == 10) else {
            detail.stringValue = "Mic Pro input stream is not running. Re-enable voice input first, then click Start."; return
        }
        inputWasRunning = PowerMonitor.usage()["mic_input_running"] as? Bool == true
        busy = true; probe.bluetoothOperation = true; startButton.isEnabled = false
        keepOpen = holdMode.state == .on; holdMode.isEnabled = false
        selectedPort = BluetoothRFCOMMChannelID(portSelector.selectedItem?.tag ?? 12); portSelector.isEnabled = false
        pulseRequested = pulseRequested && selectedPort == 10
        observations.forEach { $0.isEnabled = true }
        testID = UUID(); started = Date(); opened = nil; transitionStarted = nil; stream = SerialPacketStream(); tencentStream = TencentStream(); appStream = FrameStream(); events = []
        recordingListPlan = nil; recordingDownloadPlan = nil; recordingDownloadURL = nil; wallpaperReadPlan = nil; wallpaperBackupURL = nil; wallpaperError = nil; wallpaperUploadPlan = nil; uploadAssets = nil; uploadWaitUntil = nil
        readPlan = selectedPort == 10 ? AppControlReadPlan(includeBattery:telemetryCompletion != nil) : nil; requestStarted = nil; appPulsePlan = nil
        confirmationButton.isEnabled = false
        stage = "Countdown"; phase.stringValue = "Preparing to Open Serial"; phase.textColor = .systemOrange
        detail.stringValue = selectedPort == 11 ? "Standalone port protocol acknowledgement test; no settings or haptics modified. Keep speaking." : "Reading noise reduction only; no settings or haptics modified. Keep speaking."; note("Testing port=\(selectedPort); 3s countdown")
        timer?.invalidate()
        let testTimer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        timer = testTimer; RunLoop.main.add(testTimer, forMode: .common); tick()
    }
    func tick() {
        guard let started = started, busy else { return }
        let elapsed = Date().timeIntervalSince(started)
        if stage == "Countdown" {
            let remaining = max(0, 3 - elapsed)
            countdown.stringValue = "\(Int(ceil(remaining)))"
            if remaining == 0 { open() }
        } else if stage == "Open", let opened = opened {
            let remaining = max(0, 5 - Date().timeIntervalSince(opened))
            countdown.stringValue = String(format: "Open for %.1fs", remaining)
            if keepOpen {
                countdown.stringValue = String(format: "Serial Open %.1fs", Date().timeIntervalSince(opened))
            } else if remaining == 0, (readPlan == nil || readPlan?.state == .ready), (!pulseRequested || appPulsePlan?.state == .ready) { close() }
            if let requestStarted = requestStarted, Date().timeIntervalSince(requestStarted) > 3 {
                if recordingListPlan != nil { recordingListPlan?.timeout(); advanceRecordings() }
                else if appPulsePlan != nil { appPulsePlan?.timeout(); self.requestStarted = nil; advanceAppPulse() }
                else { readPlan?.timeout(); advanceReadPlan() }
            }
            if let pulse = appPulsePlan, requestStarted == nil, let resumeAt = pulse.resumeAt, Date() >= resumeAt { advanceAppPulse() }
            if readPlan?.state == .awaitingConfirmation { countdown.stringValue = "Press Power to Confirm" }
            if let until = uploadWaitUntil, Date() >= until {
                uploadWaitUntil = nil; wallpaperUploadPlan = nil; wallpaperRequested = true; readPlan = AppControlReadPlan(); requestStarted = nil; advanceReadPlan()
            }
            if let start = recordingDownloadStarted, Date().timeIntervalSince(start) > (recordingDownloadPlan?.deadlineSeconds ?? 180) { recordingDownloadPlan?.timeout(); advanceRecordingDownload() }
            if let download = recordingDownloadPlan, download.advanceSettleIfReady() { advanceRecordingDownload() }
            if let download = recordingDownloadPlan, download.state != .verifying, Date().timeIntervalSince(recordingActivity) > 20 { recordingDownloadPlan?.timeout(); advanceRecordingDownload() }
            if wallpaperUploadPlan != nil, uploadWaitUntil == nil, Date().timeIntervalSince(wallpaperLastActivity) > 10 { wallpaperUploadPlan?.timeout(); advanceUpload() }
            if wallpaperReadPlan != nil, Date().timeIntervalSince(wallpaperLastActivity) > 10 { wallpaperReadPlan?.timeout(); advanceWallpaper() }
            if selectedPort == 10, Date().timeIntervalSince(opened) > (recordingsRequested ? 22680 : uploadAction != nil ? 180 : 60) { note("Authorization wait timed out; releasing channel"); close() }
        }
        if let transitionStarted = transitionStarted, Date().timeIntervalSince(transitionStarted) > 5,
           stage == "Opening" || stage == "Closing" { end("Serial open or close timed out; close unconfirmed") }
    }
    func open() {
        let closedWarm = probe?.port10Session?.closeWarmChannel() == true
        guard let device = SystemBattery.device(), let services = device.services as? [IOBluetoothSDPServiceRecord] else { end("Serial service unavailable"); return }
        let published = services.contains { record in
            var id: BluetoothRFCOMMChannelID = 0
            return record.getRFCOMMChannelID(&id) == 0 && id == selectedPort
        }
        guard published else { end("Selected port not published; not connected"); return }
        let port = selectedPort
        transitionStarted = Date(); stage = "Opening"; phase.stringValue = "Opening Serial Port"; countdown.stringValue = "Listen to Audio Now"; note("Open request sent")
        let id = testID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if closedWarm {
                Thread.sleep(forTimeInterval: 0.28)
            }
            var openedChannel: IOBluetoothRFCOMMChannel?
            let result = device.openRFCOMMChannelAsync(&openedChannel, withChannelID: port, delegate: self)
            DispatchQueue.main.async {
                guard self.busy, self.testID == id else { _ = openedChannel?.close(); return }
                self.channel = openedChannel
                if result != 0 { self.end("Open failed: \(result)") }
            }
        }
    }
    func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.busy, self.stage == "Opening" else { _ = channel?.close(); return }
            guard status == 0 else { self.end("Serial open failed: \(status)"); return }
            self.channel = channel; self.opened = Date(); self.transitionStarted = nil; self.stage = "Open"
            self.phase.stringValue = "Serial Port Open"; self.phase.textColor = .systemBlue
            self.closeButton.isEnabled = true
            self.note(self.keepOpen ? "Device confirmed open; holding until manual close" : "Device confirmed open; holding for 5s")
            if self.keepOpen { self.detail.stringValue = "While serial is open, re-enable voice input; if audio works, click “Audio Restored”. Leave serial open for now." }
            if self.selectedPort == 10 {
                self.advanceReadPlan()
            } else if self.selectedPort == 12 {
                var bytes = Array(serialNoiseRequest())
                let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
                self.note("Read-only query status=\(result)")
            } else {
                if self.acknowledgementProbe {
                    var bytes = Array(tencentAcknowledgementProbe())
                    let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
                    self.note("Tencent type2 ack probe write=\(result); skipping type1 device info/binding")
                } else { self.note("Candidate port listen-only; no protocol data sent") }
            }
        }
    }
    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length count: Int) {
        let bytes = Data(bytes: pointer, count: count)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.busy else { return }
            if self.selectedPort == 11 {
                self.note("Candidate received \(bytes.count) bytes; header=" + bytes.prefix(4).map { String(format: "%02X", $0) }.joined(separator: " "))
            }
            if self.selectedPort == 11 {
                for frame in self.tencentStream.append(bytes) {
                    self.note(String(format: "Tencent control reply: type=%02X cmd=%02X seq=%02X len=%d", frame.type, frame.command, frame.sequence, frame.payload.count))
                    if frame.type == 4, frame.command == 0x40, frame.sequence == 0x31, frame.payload.isEmpty {
                        self.note("PASS: Standalone control channel ack confirmed; settings unchanged")
                    }
                }
            }
            if self.selectedPort == 10 {
                for frame in self.appStream.append(bytes) {
                    if frame.command != 0x43 { self.note(String(format: "Standard settings reply: cmd=%04X seq=%04X len=%d",frame.command,frame.sequence,frame.payload.count)) }
                    if let download = self.recordingDownloadPlan {
                        if frame.command == 0x43 || frame.command == 0x35 || frame.command == 0x38 || frame.command == 0x39 || frame.command == 0x1014 || frame.command == 0x1015 || frame.command == 0x1034 { self.recordingActivity = Date() }
                        let previous = download.state
                        download.consume(frame)
                        if previous == .start, download.state == .receiving {
                            self.note("Recording transfer deadline sec=\(Int(download.deadlineSeconds))")
                        }
                        self.advanceRecordingDownload()
                    } else if let recordings = self.recordingListPlan {
                        let previous = recordings.responses; recordings.consume(frame)
                        if recordings.responses != previous { self.requestStarted = nil; self.advanceRecordings() }
                    } else if let uploader = self.wallpaperUploadPlan {
                        self.wallpaperLastActivity = Date(); uploader.consume(frame); self.advanceUpload()
                    } else if let wallpaper = self.wallpaperReadPlan {
                        self.wallpaperLastActivity = Date()
                        if let ack = wallpaper.consume(frame) { self.writeWallpaper(ack) }
                        self.advanceWallpaper()
                    } else if let pulse = self.appPulsePlan {
                        let previous = pulse.state; pulse.consume(frame)
                        if pulse.state != previous { self.requestStarted = nil; self.advanceAppPulse() }
                    } else {
                        let previous = self.readPlan?.state; self.readPlan?.consume(frame)
                        if self.readPlan?.state != previous { self.requestStarted = nil; self.advanceReadPlan() }
                    }
                }
            }
            for packet in self.stream.append(bytes) {
                if let value = serialNoiseValue(packet) { self.note("Readback noise reduction=\(value); unchanged") }
            }
        }
    }
    func advanceReadPlan() {
        guard busy, let plan = readPlan else { return }
        if plan.state == .failed { note(plan.error ?? "Read failed"); close(); return }
        if plan.state == .awaitingConfirmation {
            if agentRequestID != nil || telemetryCompletion != nil { note("Physical confirmation required; run the interactive read-only test first"); close(); return }
            confirmationButton.isEnabled = true
            detail.stringValue = "Device requests authorization: single-press Mic Pro's power button, then click “Power Key Pressed, Continue”. Observe whether audio stays continuous."
            note("Waiting for physical confirmation; settings unchanged")
            return
        }
        if plan.state == .ready {
            note("PASS: Identity, auth, Common, and More verified; noise_reduction=\(plan.common?[3] ?? 255), haptic=\(plan.more?[9] ?? 255); settings unchanged")
            if recordingsRequested {
                recordingListPlan = RecordingListPlan(preferredFileID:recordingDownloadID,preferredFragment:recordingDownloadFragment,selectedDetailsOnly:recordingDownloadID != nil); advanceRecordings()
            } else if uploadAction != nil, uploadAssets == nil {
                do {
                    guard let path = uploadBackupPath else { throw ProtocolError.invalidSettings }
                    let assets = try uploadAction == "wallpaper-restore" ? prepareWallpaperRestore(backup:path,readPlan:plan) : prepareWallpaperUpload(image:uploadImagePath ?? "",backup:path,readPlan:plan)
                    guard let identity = plan.identity else { throw ProtocolError.invalidSettings }
                    uploadAssets = assets; wallpaperUploadPlan = try WallpaperUploadPlan(identity:identity,panel:assets.panel,png:assets.png)
                    wallpaperLastActivity = Date(); advanceUpload()
                } catch { wallpaperError = "Pre-upload backup, identity, wallpaper manifest, or image check failed; BEGIN not sent"; close() }
            } else if wallpaperRequested {
                guard let identity = plan.identity else { close(); return }
                wallpaperReadPlan = WallpaperReadPlan(identity:identity); wallpaperLastActivity = Date(); advanceWallpaper()
            } else if pulseRequested {
                if requestedKind == .noise {
                    if plan.more?[9] != 1 {
                        appPulseError = "Haptic Vibration Feedback is turned OFF in TX Settings."
                        note(appPulseError!); close(); return
                    }
                    if plan.more?[6] == 3 {
                        appPulseError = "Firmware locks AI Noise Reduction while Sound Pickup Direction is 'Super Pointing', so the NR-based vibration cue cannot fire. Switch pickup off Super Pointing or use Rapid LED Strobe."
                        note(appPulseError!); close(); return
                    }
                }
                guard let identity = plan.identity, let original = (requestedKind == .led ? plan.more : plan.common),
                      let pulse = try? AppControlPulsePlan(identity: identity, original: original, kind: requestedKind, ledHold: requestedLEDHold, cycles: requestedLEDCycles) else {
                    appPulseError = "Cue preflight failed"
                    note(appPulseError!); close(); return
                }
                note("Original cue snapshot=" + original.map { String(format: "%02X", $0) }.joined())
                appPulsePlan = pulse; advanceAppPulse()
            } else if telemetryCompletion != nil { close() }
            return
        }
        guard let data = plan.nextRequest(), let channel = channel else { return }
        var bytes = Array(data)
        requestStarted = Date()
        let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
        note("Standard settings request \(plan.state), write status=\(result)")
        if result != 0 { note("Failed to send request"); close() }
    }
    func advanceUpload() {
        guard busy, stage == "Open", let plan = wallpaperUploadPlan else { return }
        if plan.state == .failed { wallpaperError = plan.error; note(plan.error ?? "Transfer failed; original wallpaper backup kept"); close(); return }
        if plan.state == .ready {
            if uploadWaitUntil == nil { uploadWaitUntil = Date().addingTimeInterval(28); note("Two-phase transfer ACK complete; waiting for e-ink refresh before readback verification") }
            return
        }
        let requests = plan.requests()
        if !requests.isEmpty { note("Wallpaper upload phase: \(plan.state), frames=\(requests.count), erase_started=\(plan.destructiveStarted)") }
        for data in requests { writeWallpaper(data); if stage != "Open" { return } }
    }
    func writeWallpaper(_ data: Data) {
        guard let channel = channel else { return }
        if data.count >= 5, [UInt16(0x20),0x21,0x22,0x100A].contains(little16(data,3)) { probe?.lastControlMutationAt = Date() }
        var bytes = Array(data)
        let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress,length:UInt16($0.count)) }
        if result != 0 { wallpaperError = "Failed to send read-only file request"; close() }
    }
    func advanceWallpaper() {
        guard busy, stage == "Open", let plan = wallpaperReadPlan else { return }
        if plan.state == .failed { wallpaperError = plan.error; note(plan.error ?? "Wallpaper read failed"); close(); return }
        if plan.state == .ready {
            do {
                if let assets = uploadAssets, plan.file != assets.png { throw ProtocolError.invalidSettings }
                if let read = readPlan, let id = agentRequestID {
                    wallpaperBackupURL = try saveWallpaperBackup(plan:plan,readPlan:read,id:id)
                    if let path = wallpaperBackupURL?.appendingPathComponent("original.png").path {
                        UserDefaults.standard.set(path, forKey: "lastVerifiedWallpaperPNG")
                        if let inv = read.wallpaperInventory, inv.count == 50 {
                            let md5Hex = inv.suffix(16).map { String(format: "%02x", $0) }.joined()
                            UserDefaults.standard.set(md5Hex, forKey: "lastVerifiedWallpaperMD5")
                        }
                    }
                }
                if uploadAction == "wallpaper-restore", let directory = uploadAssets?.backupDirectory {
                    let url = directory.appendingPathComponent("manifest.json")
                    if let data = try? Data(contentsOf:url), var info = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                        info["upload_restore_verified"] = true; info["restore_readback_at"] = ISO8601DateFormatter().string(from:Date())
                        try JSONSerialization.data(withJSONObject:info,options:[.sortedKeys,.prettyPrinted]).write(to:url,options:.atomic)
                    }
                }
            } catch {
                wallpaperError = "File received, but PNG/palette/wallpaper MD5 check failed; cannot save as restorable backup"
                if let data = plan.file, let id = agentRequestID { try? data.write(to:URL(fileURLWithPath:projectRoot + "/logs/wallpaper-unverified-" + id + ".bin"),options:.atomic) }
            }
            note(wallpaperBackupURL == nil ? (wallpaperError ?? "Backup verification failed") : "PASS: Full PNG validation and current wallpaper MD5 matched; backup saved")
            close(); return
        }
        if let request = plan.nextRequest() { note("Read-only wallpaper stage: \(plan.state)"); writeWallpaper(request) }
    }
    func advanceAppPulse() {
        guard busy, let plan = appPulsePlan else { return }
        if plan.state == .failed { note("Cue test stopped: \(plan.error ?? "unknown"); restored=\(plan.restored)"); close(); return }
        if plan.state == .ready { note("PASS: Channel 10 cue toggle and restore readback verified; confirm physical light/haptic manually"); close(); return }
        guard let data = plan.nextRequest(), let channel = channel else { return }
        if plan.state == .change || plan.state == .restore { probe?.lastControlMutationAt = Date() }
        var bytes = Array(data); requestStarted = Date()
        let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
        let offset = plan.kind == .led ? 10 : 3
        note("Port 10 prompt phase \(plan.state), kind=\(plan.kind), status=\(result); \(plan.original[offset])→\(plan.proposed[offset])→\(plan.original[offset])")
        if result != 0 { plan.timeout(); requestStarted = nil; advanceAppPulse() }
    }
    @objc func confirmAuthorization() {
        guard busy, readPlan?.state == .awaitingConfirmation else { return }
        confirmationButton.isEnabled = false
        readPlan?.confirmationProvided(); advanceReadPlan()
    }
    @objc func manualClose() { if busy, stage == "Open" { close() } }
    func close() {
        closeButton.isEnabled = false
        transitionStarted = Date(); stage = "Closing"; phase.stringValue = "Closing Serial Port"; phase.textColor = .systemOrange
        countdown.stringValue = "Listen to Audio Now"; note("Close request sent")
        let result = channel?.close() ?? -1
        if result != 0 { end("Close status=\(result)") }
    }
    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [weak self] in self?.end("Serial closed; observe whether audio recovers", closedConfirmed: true) }
    }
    func end(_ message: String, closedConfirmed: Bool = false) {
        guard busy else { return }
        if recordingDownloadStarted != nil { probe?.lastRecordingTransferEndedAt = Date() }
        busy = false; timer?.invalidate(); timer = nil
        confirmationButton.isEnabled = false; requestStarted = nil
        transitionStarted = nil; stage = closedConfirmed ? "Closed" : "Ended (Close Unconfirmed)"
        phase.stringValue = message; phase.textColor = closedConfirmed ? .systemGreen : .systemOrange
        countdown.stringValue = "Test Complete · Log Feedback"
        note(message); channel?.setDelegate(nil); _ = channel?.close(); channel = nil
        probe?.bluetoothOperation = false; startButton.isEnabled = true; holdMode.isEnabled = true; portSelector.isEnabled = true; closeButton.isEnabled = false
        detail.stringValue = "If audio dropped, click “Audio Dropped”; when it returns, click “Audio Restored”. Note if voice input needed restarting."
        let bleHandoff = recordingCancelled ? nil : recordingBLEHandoff
        recordingBLEHandoff = nil
        if let handoff = bleHandoff, recordingsRequested {
            agentRequestID = nil
            recordingsRequested = false; recordingDownloadFragment = nil; recordingDownloadStarted = nil; recordingDownloadID = nil; recordingDownloadPlan = nil
            probe?.startBLETransfer(
                id: handoff.id,
                fileID: handoff.fileID,
                fragment: handoff.fragment,
                metadata: handoff.metadata,
                identity: handoff.identity,
                isTranscode: true,
                maxBytes: handoff.maxBytes
            )
            return
        }
        if let id = agentRequestID, recordingsRequested {
            let planPageSize = recordingListPlan?.pageSize ?? 20
            let success = !recordingCancelled && recordingListPlan?.state == .ready && closedConfirmed && (recordingDownloadID == nil || recordingDownloadURL != nil)
            probe?.agentReply(id,["ok":success,"action":recordingDownloadID == nil ? "recordings-list" : "recordings-download", "file":recordingDownloadURL?.path as Any? ?? NSNull(), "bytes":recordingDownloadURL == nil ? NSNull() : (recordingDownloadPlan?.size ?? 0) as Any,"cancelled":recordingCancelled, "transport":"bluetooth", "integrity":recordingDownloadURL == nil ? NSNull() : "packet_crc16+ogg_page_crc32+eos+manifest_size", "device_crc_matches":recordingDownloadPlan?.deviceCRCMatches as Any? ?? NSNull(),"measurements":recordingDownloadPlan?.measurements as Any? ?? NSNull(),"total":recordingListPlan?.result.count ?? 0,"index_total":recordingListPlan?.total ?? 0,"items":recordingListPlan?.result ?? [],"page_size":planPageSize,"index_complete":recordingListPlan?.listingComplete ?? false,"reported_total":recordingListPlan?.reportedTotal ?? 0,"metadata_complete":recordingListPlan?.metadataComplete ?? false,"scope":recordingDownloadID == nil ? "meeting_ogg_index" : "selected_meeting_ogg_metadata","device_storage_complete":false,"read_only":true,"audio_connected":SystemBattery.device()?.isConnected() == true,"audio_connection_changed":false,"audio_data_continuity_verified":false,"elapsed_seconds":started.map{Date().timeIntervalSince($0)} ?? 0,"error":success ? NSNull() : (recordingCancelled ? "Cancelled; original recording kept." : recordingDownloadPlan?.error ?? recordingListPlan?.error ?? readPlan?.error ?? message) as Any])
            agentRequestID = nil
        }
        recordingsRequested = false; recordingDownloadFragment = nil; recordingDownloadStarted = nil; recordingDownloadID = nil; recordingDownloadPlan = nil
        if let id = agentRequestID, wallpaperRequested || uploadAction != nil {
            probe?.wallpaperAutoSyncInFlight = false
            probe?.agentReply(id,["ok": wallpaperBackupURL != nil && closedConfirmed, "action":uploadAction ?? "wallpaper-backup", "backup_directory": wallpaperBackupURL?.path as Any? ?? NSNull(), "error": (wallpaperError ?? readPlan?.error ?? wallpaperUploadPlan?.error) as Any? ?? (wallpaperBackupURL != nil && closedConfirmed ? NSNull() : message) as Any, "hardware_readback_verified":wallpaperBackupURL != nil, "requires_verified_backup":true, "restoration_backup":uploadAssets?.backupDirectory.path as Any? ?? NSNull()])
            probe?.summaryLabel.stringValue = wallpaperBackupURL != nil ? "Display Operation Verified · File Saved" : "Display Operation Unconfirmed · Check Log"
            agentRequestID = nil
        }
        wallpaperRequested = false; uploadAction = nil; uploadAssets = nil; wallpaperUploadPlan = nil; uploadWaitUntil = nil
        if let id = agentRequestID {
            let audioConnected = SystemBattery.device()?.isConnected() == true
            let success = appPulsePlan?.state == .ready && closedConfirmed && audioConnected
            probe?.agentReply(id, ["ok": success, "action": requestedKind == .led ? "blink" : "vibrate", "transport": "rfcomm10", "settings_restored": appPulsePlan?.restored ?? false,
                                  "audio_connected": audioConnected, "audio_connection_changed": false,
                                  "input_was_running": inputWasRunning, "input_running_after": PowerMonitor.usage()["mic_input_running"] ?? false,
                                  "audio_data_continuity_verified": false,
                                  "transport_validation": "Channel 10 control verified; this call does not verify physical light/haptic or capture audio",
                                  "elapsed_seconds": started.map { Date().timeIntervalSince($0) } ?? 0,
                                  "error": success ? NSNull() : (appPulseError ?? appPulsePlan?.error ?? message) as Any])
            probe?.summaryLabel.stringValue = success ? "Cue Complete · Settings Restored · Audio Connected" : "Cue Unconfirmed · Check Log"
            agentRequestID = nil
        }
        if let completion = telemetryCompletion {
            telemetryCompletion = nil
            completion(readPlan?.state == .ready ? readPlan : nil)
        }
        pulseRequested = false; requestedKind = .noise; requestedLEDCycles = 1; appPulseError = nil
    }
    @objc func observe(_ sender: NSButton) { note(sender.tag == 0 ? "User: Audio Dropped" : "User: Audio Restored") }
    func windowWillClose(_ notification: Notification) { if busy { end("User closed test window; serial release requested") } }
}

extension Probe {
    @objc func showInteractiveTest() {
        if interactiveTest == nil { interactiveTest = InteractiveSerialTest(probe: self) }
        interactiveTest?.show()
    }
}
