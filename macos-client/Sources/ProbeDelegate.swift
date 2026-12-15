import AppKit
import CoreBluetooth
import IOBluetooth

let projectRoot = DeviceConfig.dataDirectory.path
let serviceID = CBUUID(string: "e49a25f8-f69a-11e8-8eb2-f2801f1b9fd1")
let writeID = CBUUID(string: "e49a25e0-f69a-11e8-8eb2-f2801f1b9fd1")
let batteryServiceID = CBUUID(string: "180F")
let batteryLevelID = CBUUID(string: "2A19")
let notifyID = CBUUID(string: "e49a28e1-f69a-11e8-8eb2-f2801f1b9fd1")

class Probe: NSObject, NSApplicationDelegate, CBCentralManagerDelegate, CBPeripheralDelegate, NSMenuDelegate, IOBluetoothRFCOMMChannelDelegate {
    var central: CBCentralManager!
    var discoveryObserver: DiscoveryObserver?
    var peripheral: CBPeripheral?
    var writer: CBCharacteristic?
    var receiver: CBCharacteristic?
    var batteryCharacteristic: CBCharacteristic?
    var batteryLevel: Int?
    var batteryPowerReading: BatteryPowerReading?
    var batteryIsCached = false
    var helperBatteryLevel: Int?
    var helperBatteryAt = Date.distantPast
    var batteryReadStarted = Date.distantPast
    var batteryReadPending = false
    var lastBatteryLevel: Int? = UserDefaults.standard.object(forKey: "lastBatteryLevel") as? Int
    var pulseWorkflow: PulseWorkflow?
    var lastControlMutationAt = Date.distantPast
    var lastRecordingTransferEndedAt = Date.distantPast
    var lastPowerSampleAt = Date.distantPast
    var recordingReader: InteractiveSerialTest?
    var lastTelemetryAttempt = Date.distantPast
    var telemetryError: String?
    var consecutiveTelemetryTimeouts = 0
    var userCommandLaneBusy = false
    let commandLane = DeviceCommandLane()
    @MainActor lazy var studioStore = MicProStore(probe: self)
    @MainActor var studioWindowVisible = false
    @MainActor var settingsWindowVisible = false
    @MainActor var menuBarExtraVisible = false
    private var signalSources: [DispatchSourceSignal] = []
    var latestCommon: Data?
    var latestMore: Data?
    var firmwareVersion: String?
    var autoDeleteAfterTransfer: Bool?
    var wallpaperAutoSyncInFlight = false
    var lastAutoSyncAttemptAt = Date.distantPast
    var powerWindow: PowerDashboard?
    var powerMenuLabels = [String: NSMenuItem]()
    var powerHistory = [PowerObservation]()
    var powerHistoryLoaded = false
    var lastPowerUIAt = Date.distantPast
    var lastInternalRecording: Bool?
    var lastInternalRecordingAt: Date?
    var bleBatteryLevel: Int?
    var batterySource: String?
    var systemBatteryTimer: Timer?
    var parallelBridging: Bool?
    var parallelTimer: Timer?
    var serialProbeChannel: IOBluetoothRFCOMMChannel?
    var serialReadProbe = false
    var serialStream = SerialPacketStream()
    var serialPulse: SerialPulse?
    var interactiveTest: InteractiveSerialTest?
    var bleTransferSession: BLETransferSession?
    var lc3Session: LC3AudioSession?
    var virtualMic: CoreAudioVirtualMic?
    var port10Session: Port10DirectSession?
    var usbRecordingTransfer: USBRecordingTransfer?
    var usbInventoryBusy = false
    var usbVolumeCheckedAt = Date.distantPast
    var cachedUSBVolumes = [USBRecordingStore]()
    var recordingFilesWindow: RecordingFilesWindow?
    var panelShortcut: PanelShortcut?
    var edgeDock: EdgeDock?
    var meetingModeSession: PortableMeetingModeSession?
    let codexQuota=CodexQuotaReader()
    var lastActionSummary: String?
    var screenUI: ScreenUIWorkflow?
    var handoffState = DeviceHandoffState(suppressed:UserDefaults.standard.bool(forKey:"handoffSuppressConnections"))
    var returnMacRequestID: String?
    var controlWanted = false
    var reconnectAttempts = 0
    var connectionToken = UUID()
    var switchingToControl = false
    var bluetoothOperation = false
    var bluetoothResult: String?
    var dockConnectRequested=false
    var batteryTimer: Timer?
    var stream = FrameStream()
    var window: NSWindow!
    var textView: NSTextView!
    var seen = Set<UUID>()
    var scanTimer: Timer?
    var queryButton: NSButton!
    var summaryLabel: NSTextField!
    var commandTimer: Timer?
    var agentDirectoryModification:Date?
    var identity: Data?
    var authorized = false
    var readGroup: UInt32 = 0x1000
    enum SettingsPhase { case preflight, guardRead, verifyChange, restoreGuard, verifyRestore }
    var settingsPhase: SettingsPhase?
    var originalMore: Data?
    var proposedMore: Data?
    var moreSettings: Data?
    var roundtripSettings = false
    var desiredEnabled: Bool?
    var activeField: MoreToggleField = .vibration
    var noiseTest = false
    var activeOffset: Int { noiseTest ? 3 : activeField.rawValue }
    var settingName: String {
        if noiseTest { return "Noise Reduction Vibration Test" }
        switch activeField { case .childLock: return "Child Lock"; case .vibration: return "Vibration Feedback"; case .led: return "Status LEDs" }
    }
    var writeAcknowledged = false
    var messageID: UInt16 = 0
    var pending: [UInt16: UInt16] = [:]
    let logURL = URL(fileURLWithPath: projectRoot + "/logs/probe.log")

    func log(_ value: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + value + "\n"
        textView?.textStorage?.append(NSAttributedString(string: line))
        textView?.scrollToEndOfDocument(nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }; _ = try? handle.seekToEnd(); try? handle.write(contentsOf: Data(line.utf8))
        } else { try? Data(line.utf8).write(to: logURL) }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        installCleanExitSignalHandlers()
        for name in ["logs","backups","recordings"] {try? FileManager.default.createDirectory(at:DeviceConfig.dataDirectory.appendingPathComponent(name),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        codexQuota.didUpdate = { [weak self] in guard let self=self else{return};Task { @MainActor in self.studioStore.syncFromProbe() } };codexQuota.refresh()
        panelShortcut=PanelShortcut();panelShortcut?.onToggle = { [weak self] in self?.toggleControlPanel() }
        if let error=panelShortcut?.error { log(error) }
        DispatchQueue.main.async { [weak self] in guard let self=self else{return};self.edgeDock=EdgeDock(probe:self) }
        if SidebarPresentation.restore(pinned:UserDefaults.standard.bool(forKey:"sidebarPinned"),wasVisible:UserDefaults.standard.bool(forKey:"sidebarWasVisible")) { DispatchQueue.main.async { [weak self] in self?.showControlPanel() } }
        refreshBatteryDisplay()
        systemBatteryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshBatteryDisplay() }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 540), styleMask: [.titled,.closable,.resizable,.miniaturizable], backing: .buffered, defer: false)
        window.title = "Mic Pro · Audio & Bluetooth Diagnostics"
        window.isReleasedWhenClosed = false
        let root = window.contentView!
        let label = NSTextField(labelWithString: "Bluetooth Diagnostics: Triple-press power to enter pairing mode, then single-press to confirm.")
        label.frame = NSRect(x: 20, y: 492, width: 610, height: 24); root.addSubview(label)
        let audioButton = NSButton(title: "Select Audio I/O", target: self, action: #selector(showAudioMenu(_:)))
        audioButton.frame = NSRect(x: 640, y: 488, width: 180, height: 32); root.addSubview(audioButton)
        let scan = NSButton(title: "Rescan", target: self, action: #selector(rescan))
        scan.frame = NSRect(x: 20, y: 450, width: 120, height: 32); root.addSubview(scan)
        queryButton = NSButton(title: "Refresh Device & Settings", target: self, action: #selector(query))
        queryButton.frame = NSRect(x: 154, y: 450, width: 220, height: 32); queryButton.isEnabled = false; root.addSubview(queryButton)
        summaryLabel = NSTextField(labelWithString: "Bluetooth control pending · Connect to toggle vibration")
        summaryLabel.frame = NSRect(x: 386, y: 452, width: 440, height: 26)
        root.addSubview(summaryLabel)
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 800, height: 414))
        scroll.hasVerticalScroller = true; scroll.autoresizingMask = [.width,.height]
        textView = NSTextView(frame: scroll.bounds); textView.isEditable = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        scroll.documentView = textView; root.addSubview(scroll)
        window.center()
        log("App launched (stable signature); connecting only to devices containing \(DeviceConfig.serialSuffix). Settings writes and readbacks will be logged.")
        central = CBCentralManager(delegate: self, queue: .main)
        if DeviceConfig.target == nil {lastActionSummary="Device not configured. See README to configure your Mic Pro.";DispatchQueue.main.async {[weak self] in self?.showControlPanel()}}
        commandTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.tickAgentBridge()
            guard DeviceConfig.experimentalFeaturesEnabled else { return }
            let url = URL(fileURLWithPath: projectRoot + "/logs/action.txt")
            guard let action = try? String(contentsOf: url, encoding: .utf8) else { return }
            try? FileManager.default.removeItem(at: url)
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "observe-discovery" { self.startDiscoveryObservation() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "stop-discovery-observation" { self.stopDiscoveryObservation() }
            if ["app-control-query-now", "app-control-pulse-now"].contains(action.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.showInteractiveTest(); self.interactiveTest?.portSelector.selectItem(at: 2)
                self.interactiveTest?.pulseRequested = action.trimmingCharacters(in: .whitespacesAndNewlines) == "app-control-pulse-now"
                self.interactiveTest?.holdMode.state = .off; self.interactiveTest?.previewMode()
                self.interactiveTest?.start()
            }
            if ["interactive-candidate-ack", "candidate-ack-now"].contains(action.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.showInteractiveTest(); self.interactiveTest?.portSelector.selectItem(at: 1)
                self.interactiveTest?.holdMode.state = .off; self.interactiveTest?.previewMode()
                self.interactiveTest?.acknowledgementProbe = true
                self.interactiveTest?.detail.stringValue = "Port 11: Tencent protocol ACK test — sends type2 packet only, without changing settings or pairing. Enable voice input first to verify audio continuity."
                if action.trimmingCharacters(in: .whitespacesAndNewlines) == "candidate-ack-now" { self.interactiveTest?.start() }
            }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "interactive-candidate" {
                self.showInteractiveTest(); self.interactiveTest?.portSelector.selectItem(at: 1)
                self.interactiveTest?.acknowledgementProbe = false
                self.interactiveTest?.holdMode.state = .off; self.interactiveTest?.previewMode()
                self.interactiveTest?.detail.stringValue = "Candidate port 11: connect and listen only; no settings commands sent. Re-enable voice input before clicking Start."
            }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "show-menu-popover" { Task { @MainActor in self.openMenuBarExtraProgrammatically() } }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "show-control-panel" { self.showControlPanel() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "show-wallpaper-library" { self.chooseWallpaperImage() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "interactive-test" { self.showInteractiveTest() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "query" { self.query() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "probe-serial-read" { self.startSerialProbe(asynchronous: true, readOnly:true) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "probe-serial-async" { self.startSerialProbe(asynchronous: true) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "probe-serial" { self.startSerialProbe() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "probe-parallel" { self.startParallelProbe(bridging: false) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "probe-parallel-bridge" { self.startParallelProbe(bridging: true) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "scan" { self.rescan() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "test-vibration" { self.beginVibrationTest() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "test-noise-feedback" { self.beginNoiseFeedbackTest() }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "test-child-lock" { self.beginSettingsChange(field: .childLock, enabled: nil, roundtrip: true) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "test-led" { self.beginSettingsChange(field: .led, enabled: nil, roundtrip: true) }
            if action.trimmingCharacters(in: .whitespacesAndNewlines) == "read-more" { self.readGroup = 0x1012; self.readAttributes() }
        }
        if let timer = commandTimer { timer.tolerance=0.05;RunLoop.main.add(timer, forMode: .common) }
        if let timer = systemBatteryTimer { timer.tolerance=0.25;RunLoop.main.add(timer, forMode: .common) }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        log("CoreBluetooth state=\(central.state.rawValue), authorization=\(CBCentralManager.authorization.rawValue)")
        if central.state == .poweredOn { log("Bluetooth control ready; click Rescan for diagnostics. Use the menu bar Mic icon to switch audio input and output independently.") }
        if central.state == .unauthorized { log("Allow Mic Pro Probe in System Settings → Privacy & Security → Bluetooth.") }
    }
    @objc func rescan() {
        guard DeviceConfig.target != nil else {lastActionSummary="Run scripts/configure-device.py to configure your Mic Pro, then relaunch.";return}
        guard !handoffSuppressed else { lastActionSummary="Click Return to Mac first"; return }
        guard central.state == .poweredOn else { log("Bluetooth is not ready yet"); return }
        if peripheral?.state == .connected { log("Target is already connected"); return }
        guard peripheral == nil else { log("Control connection in progress, please wait"); return }
        guard !bluetoothOperation else { log("Switching Bluetooth connection, please wait"); return }
        if let device = SystemBattery.device(), device.isConnected() {
            switchingToControl = true; bluetoothOperation = true; bluetoothResult = nil
            summaryLabel.stringValue = "Releasing audio connection for settings control…"
            log("Disconnecting Mic Pro classic audio before entering settings control.")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = device.closeConnection()
                DispatchQueue.main.async { self?.waitForAudioRelease(result: result) }
            }
            return
        }
        controlWanted = true; reconnectAttempts = 0
        seen.removeAll(); central.stopScan(); scanTimer?.invalidate()
        let known = central.retrieveConnectedPeripherals(withServices: [serviceID])
        for p in known where p.name?.contains(DeviceConfig.serialSuffix) == true { connect(p); return }
        let cached = UserDefaults.standard.string(forKey: "verifiedPeripheralID") ?? ""
        if let id = UUID(uuidString: cached), let p = central.retrievePeripherals(withIdentifiers: [id]).first, p.name?.contains(DeviceConfig.serialSuffix) == true {
            log("Connecting directly to control channel via verified peripheral ID without rescanning.")
            connect(p); return
        }
        log("Scanning BLE advertisements (30s). If not found, triple-press the power button.")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self = self else { return }; self.central.stopScan()
            if self.peripheral == nil { self.log("Scan finished: no BLE advertisements found for \(DeviceConfig.serialSuffix). Audio connection does not imply control advertising; enter pairing mode and rescan.") }
        }
    }
    func waitForAudioRelease(result: IOReturn, attempt: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            if SystemBattery.device()?.isConnected() != true {
                self.switchingToControl = false; self.bluetoothOperation = false
                self.log("Audio connection released; connecting to settings control.")
                self.refreshBatteryDisplay(); self.rescan()
            } else if attempt < 19 {
                self.waitForAudioRelease(result: result, attempt: attempt + 1)
            } else {
                self.switchingToControl = false; self.bluetoothOperation = false
                self.bluetoothResult = "Audio connection did not release; cannot enter settings control"
                self.summaryLabel.stringValue = self.bluetoothResult!
                self.log(String(format: "Audio release timed out, code=%08X", result))
            }
        }
    }
    func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.log(String(format: "SPP open callback=%08X",status))
            if self.serialPulse != nil { self.serialPulseOpened(channel, status: status); return }
            if status == 0, self.serialReadProbe {
                var bytes = Array(serialNoiseRequest())
                let result = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
                self.log(String(format:"SPP read-only noise reduction query write=%08X",result))
            }
        }
    }
    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.log("SPP channel closed callback")
            if self.serialPulse != nil, channel === self.serialProbeChannel { self.finishSerialPulse(error: "Serial connection closed; restore state unconfirmed") }
        }
    }
    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length count: Int) {
        let data = Data(bytes: pointer, count: count)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            for packet in self.serialStream.append(data) {
                self.log("SPP control packet: cmd=\(packet.command), data=" + packet.payload.map { String(format: "%02X", $0) }.joined(separator: " "))
                self.handleSerialPulse(packet)
            }
        }
    }

    func startSerialProbe(asynchronous: Bool = false, readOnly: Bool = false) {
        guard !handoffSuppressed else { return }
        guard pulseWorkflow == nil, !bluetoothOperation, peripheral == nil, let device = SystemBattery.device(), device.isConnected(),
              let services = device.services as? [IOBluetoothSDPServiceRecord], let service = services.first(where: { $0.matchesUUID16(0x1101) }) else { log("SPP experiment preconditions not met"); return }
        var id: BluetoothRFCOMMChannelID = 0
        guard service.getRFCOMMChannelID(&id) == 0 else { log("Unable to read advertised SPP port"); return }
        serialReadProbe = readOnly; bluetoothOperation = true
        log("SPP read-only experiment started: using advertised port \(id), keeping audio connected.")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var channel: IOBluetoothRFCOMMChannel?
            let result = asynchronous ? device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self) : device.openRFCOMMChannelSync(&channel, withChannelID: id, delegate: self)
            // A distinct vendor handshake was observed; do not replay BLE frames into it.
            DispatchQueue.main.async {
                self.log(String(format:"SPP open=%08X, write=%@, audio=%@",result,"not sent",String(device.isConnected())))
                self.serialProbeChannel = channel
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    _ = self.serialProbeChannel?.close(); self.serialProbeChannel = nil; self.serialReadProbe = false; self.bluetoothOperation = false
                    self.log("SPP experiment finished, audio=\(device.isConnected())")
                }
            }
        }
    }
    func startParallelProbe(bridging: Bool) {
        guard !handoffSuppressed else { return }
        guard !bridging else { log("Apple transport bridging option is unavailable in macOS SDK; option not sent."); return }
        guard pulseWorkflow == nil, pending.isEmpty, settingsPhase == nil, peripheral == nil, !bluetoothOperation,
              central.state == .poweredOn, SystemBattery.device()?.isConnected() == true else { log("Parallel experiment requires audio connected, control disconnected, and no active operations"); return }
        let id = UserDefaults.standard.string(forKey: "verifiedPeripheralID") ?? ""
        guard let uuid = UUID(uuidString: id), let p = central.retrievePeripherals(withIdentifiers: [uuid]).first else { log("Parallel experiment unable to retrieve target peripheral"); return }
        parallelBridging = bridging; controlWanted = false; bluetoothOperation = true
        let started = Date(); var previous = ""
        log("Parallel experiment started: keeping audio, bridging=\(bridging), no active audio disconnect sent.")
        parallelTimer?.invalidate()
        parallelTimer = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let audio = SystemBattery.device()?.isConnected() == true
            let available = (try? AudioRouting.devices())?.contains(where: { $0.name.contains(DeviceConfig.serialSuffix) && $0.inputChannels > 0 }) == true
            let state = "audio=\(audio),inputPresent=\(available),control=\(self.peripheral?.state.rawValue ?? -1),authorized=\(self.authorized)"
            if state != previous { self.log("Parallel watch: " + state); previous = state }
            if Date().timeIntervalSince(started) >= 24 {
                timer.invalidate(); self.parallelTimer = nil; self.parallelBridging = nil; self.bluetoothOperation = false
                if let p = self.peripheral { self.central.cancelPeripheralConnection(p) }
                self.log("Parallel experiment finished: " + state)
            }
        }
        if let timer = parallelTimer { RunLoop.main.add(timer, forMode: .common) }
        connect(p)
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        if seen.insert(peripheral.identifier).inserted && name.lowercased().contains("insta") { log("Discovered \(name), RSSI=\(RSSI)") }
        if name.contains(DeviceConfig.serialSuffix) { connect(peripheral) }
    }
    func connect(_ p: CBPeripheral) {
        guard DeviceConfig.target != nil, SystemBattery.device() != nil, p.name?.contains(DeviceConfig.serialSuffix) == true else { log("Target device config/name mismatch; skipping connection"); return }
        guard !handoffSuppressed else { return }
        guard peripheral == nil else { return }
        central.stopScan(); scanTimer?.invalidate(); peripheral = p; p.delegate = self
        connectionToken = UUID(); let token = connectionToken
        log("Connecting to target: \(p.name ?? DeviceConfig.serialSuffix), BLE ID=\(p.identifier)")
        summaryLabel.stringValue = "Connecting settings control…"
        central.connect(p, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, self.connectionToken == token, self.peripheral?.identifier == p.identifier, self.peripheral?.state == .connecting else { return }
            self.log("Connection timed out; verify device is in pairing mode."); self.central.cancelPeripheralConnection(p)
        }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !handoffSuppressed else { central.cancelPeripheralConnection(peripheral); return }
        reconnectAttempts = 0
        log("BLE connected; discovering control services"); peripheral.discoverServices([serviceID, batteryServiceID])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        log("Connection failed: \(String(describing:error))"); reset(); reconnectControlIfNeeded()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        log("BLE disconnected: \(String(describing:error))"); reset(); reconnectControlIfNeeded()
    }
    func reconnectControlIfNeeded() {
        guard !handoffSuppressed else { lastActionSummary="Click Return to Mac first"; return }
        guard controlWanted, central.state == .poweredOn, reconnectAttempts < 2 else {
            if controlWanted { log("Control reconnect failed: device may not be advertising control; triple-press power and retry.") }
            return
        }
        reconnectAttempts += 1
        let id = UserDefaults.standard.string(forKey: "verifiedPeripheralID") ?? ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, !self.handoffSuppressed, self.controlWanted, self.peripheral == nil, self.central.state == .poweredOn,
                  let uuid = UUID(uuidString: id), let p = self.central.retrievePeripherals(withIdentifiers: [uuid]).first else { return }
            self.log("Attempting to restore control connection (without re-sending settings writes).")
            self.connect(p)
        }
    }
    func reset() { batteryTimer?.invalidate(); batteryTimer = nil; batteryCharacteristic = nil; bleBatteryLevel = nil; refreshBatteryDisplay(); summaryLabel.stringValue = "Disconnected · Click Rescan"; peripheral = nil; writer = nil; receiver = nil; pending.removeAll(); stream = FrameStream(); identity = nil; authorized = false; moreSettings = nil; settingsPhase = nil; originalMore = nil; proposedMore = nil; queryButton.isEnabled = false }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error { log("Service discovery failed: \(error)"); return }
        if let battery = peripheral.services?.first(where: { $0.uuid == batteryServiceID }) {
            peripheral.discoverCharacteristics([batteryLevelID], for: battery)
        } else { log("Standard BLE battery service unavailable; checking other battery sources.") }
        guard let service = peripheral.services?.first(where: {$0.uuid == serviceID}) else { log("Expected control service not found"); return }
        log("Confirmed control service: \(service.uuid)"); peripheral.discoverCharacteristics([writeID,notifyID], for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error { log("Characteristic discovery failed: \(error)"); return }
        if service.uuid == batteryServiceID {
            guard let c = service.characteristics?.first(where: { $0.uuid == batteryLevelID }) else { return }
            batteryCharacteristic = c
            if c.properties.contains(.read) { peripheral.readValue(for: c) }
            if c.properties.contains(.notify) { peripheral.setNotifyValue(true, for: c) }
            batteryTimer?.invalidate()
            batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                guard let self = self, let p = self.peripheral, p.state == .connected, let c = self.batteryCharacteristic, c.properties.contains(.read) else { return }
                p.readValue(for: c)
            }
            return
        }
        for c in service.characteristics ?? [] {
            log("Characteristic \(c.uuid), properties=\(c.properties.rawValue)")
            if c.uuid == writeID { writer = c }
            if c.uuid == notifyID { receiver = c }
        }
        guard let rx = receiver, let tx = writer, rx.properties.contains(.notify), tx.properties.contains(.write) || tx.properties.contains(.writeWithoutResponse) else { log("Control characteristic topology mismatch"); return }
        peripheral.setNotifyValue(true, for: rx)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == batteryLevelID { return }
        if let error = error { log("Notification subscription failed: \(error)"); return }
        log("Notifications=\(characteristic.isNotifying); ready for read-only protocol checks")
        queryButton.isEnabled = characteristic.isNotifying
        if characteristic.isNotifying { sendRead(command: 0x1009) }
    }
    @objc func query() {
        guard !handoffSuppressed else { return }
        refreshBatteryDisplay()
        if let p = peripheral, p.state == .connected, let c = batteryCharacteristic, c.properties.contains(.read) { p.readValue(for: c) }
        guard pending.isEmpty, settingsPhase == nil else { log("Waiting for current query or settings operation to finish"); return }
        readGroup = 0x1000
        sendRead(command: 0x1009)
    }
    func sendRead(command: UInt16, body: Data = Data()) {
        guard !handoffSuppressed else { return }
        if command == 0x1015 { lastControlMutationAt = Date() }
        guard let p = peripheral, let tx = writer, receiver?.isNotifying == true else { return }
        messageID &+= 1; let id = messageID
        let payload = Data([UInt8(id & 255),UInt8(id >> 8)]) + body
        let bytes: [UInt8] = [0xFE,0xEF,1,UInt8(command & 255),UInt8(command >> 8),0,0,UInt8(payload.count & 255),UInt8(payload.count >> 8)] + payload
        pending[id] = command
        log(String(format:"%@ command=%04X message=%d", command == 0x1015 ? "Settings write (no auto-retry)" : "Read request",command,id))
        p.writeValue(Data(bytes), for: tx, type: tx.properties.contains(.write) ? .withResponse : .withoutResponse)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.pending.removeValue(forKey:id) != nil {
                self?.log("Request timed out; settings writes do not auto-retry.")
                if command == 0x1015 { self?.readAttributes() }
                else if self?.settingsPhase != nil { self?.log("Settings operation paused: readback failed, original values saved in local log"); self?.settingsPhase = nil }
            }
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error { log("GATT write error: \(error)") }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error { log("Notification error: \(error)"); return }
        guard let value = characteristic.value else { return }
        if characteristic.uuid == batteryLevelID {
            guard value.count == 1, let level = value.first, level <= 100 else { log("Invalid battery response format"); return }
            bleBatteryLevel = Int(level); refreshBatteryDisplay()
            log("Standard BLE battery: \(level)%")
            return
        }
        log("Received notification: \(value.map{String(format:"%02X",$0)}.joined(separator:" "))")
        for frame in stream.append(value) {
            log(String(format:"Frame command=%04X seq=%04X payload=%d",frame.command,frame.sequence,frame.payload.count))
            if frame.command == 0x100E, frame.sequence == 0, frame.payload.count == 38,
               let identity = identity, Data(frame.payload[2..<33]) == identity.prefix(31) {
                log("Received physical confirmation matching device identity: authByte=\(frame.payload[34])")
                sendRead(command: 0x100D, body: identity)
                continue
            }
            guard frame.sequence >> 14 == 0, frame.payload.count >= 3 else { continue }
            let payload = [UInt8](frame.payload)
            let id = UInt16(payload[0]) | UInt16(payload[1]) << 8
            guard pending[id] == frame.command else { continue }
            pending.removeValue(forKey:id)
            handleResponse(command: frame.command, status: payload[2], body: Data(payload.dropFirst(3)))
            log("Matched response message=\(id), status=\(payload[2]), body=\(payload.dropFirst(3).map{String(format:"%02X",$0)}.joined(separator:" "))")
        }
    }
    func readAttributes() {
        guard authorized, let identity = identity else { log("Not authorized yet; pausing attribute read"); return }
        let group = Data([UInt8(readGroup & 255), UInt8((readGroup >> 8) & 255), 0, 0])
        log("Reading verified settings group=\(String(readGroup, radix:16))")
        sendRead(command: 0x1014, body: group + identity)
    }
    func handleResponse(command: UInt16, status: UInt8, body: Data) {
        if command == 0x1009 && status == 0 && body.count >= 34 && body[0] == 1 {
            let raw = Data(body[1..<33])
            let serial = String(decoding: raw.dropFirst(16).prefix(while: {$0 != 0}), as: UTF8.self)
            guard serial.hasSuffix(DeviceConfig.serialSuffix) else { log("Identity mismatch with \(DeviceConfig.serialSuffix); stopping query"); return }
            identity = raw
            log("Device identity verified; checking authorization status")
            sendRead(command: 0x100D, body: raw)
        }
        if command == 0x1014 {
            log("Attribute query response: status=\(status), body bytes=\(body.count)")
            guard status == 0, let identity = identity,
                  let values = try? settingsResponse(body, identity: identity, group: UInt16(readGroup)) else {
                log("Settings response does not match verified format; stopping"); return
            }
            log("Verified full settings: \(values.map{String(format:"%02X",$0)}.joined(separator:" "))")
            if readGroup == 0x1000 { lastInternalRecording = values[0] == 1; lastInternalRecordingAt = Date(); latestCommon = values }
            if readGroup == 0x1012 { moreSettings = values }
            if settingsPhase != nil { handleSettingsRead(values); return }
            if readGroup == 0x1000 {
                log("Common: recording=\(values[0]), mute=\(values[1]), gain=\(Int8(bitPattern:values[2])) dB, noiseReduction=\(values[3])")
                readGroup = 0x1012; readAttributes()
            } else {
                refreshMoreSummary(values)
                log("More: vibration=\(values[9] == 1 ? "On" : "Off"), 32-bit float=\(values[0]), lowCut=\(values[4])")
            }
        }
        if command == 0x1015 {
            writeAcknowledged = status == 0 && body.isEmpty
            log("Settings write ACK=\(writeAcknowledged); reading full group back")
            readAttributes()
        }
        if command == 0x100D {
            log("Authorization reply: status=\(status), body bytes=\(body.count)")
            if status == 0, body.count == 33, let identity = identity, body.prefix(32) == identity, body[32] == 0 {
                authorized = true
                if let p = peripheral { UserDefaults.standard.set(p.identifier.uuidString, forKey: "verifiedPeripheralID") }
                log("Device authorization confirmed; reading Common settings")
                readAttributes()
            } else {
                log("Waiting for physical confirmation on device; no settings writes sent")
                summaryLabel.stringValue = "Press power button once to confirm"
            }
        }
    }
    @objc func beginVibrationTest() { beginSettingsChange(field: .vibration, enabled: nil, roundtrip: true) }
    @objc func toggleVibration() {
        guard let values = moreSettings else { return }
        beginSettingsChange(field: .vibration, enabled: values[9] == 0, roundtrip: false)
    }
    @objc func toggleLeds() {
        guard let values = moreSettings else { return }
        beginSettingsChange(field: .led, enabled: values[10] == 0, roundtrip: false)
    }
    func beginSettingsChange(field: MoreToggleField, enabled: Bool?, roundtrip: Bool) {
        guard !handoffSuppressed else { return }
        guard authorized, peripheral?.state == .connected, identity != nil, pending.isEmpty, settingsPhase == nil else {
            log("Connect and read mic settings first, and wait for current operation to finish"); return
        }
        noiseTest = false; activeField = field; desiredEnabled = enabled; roundtripSettings = roundtrip
        originalMore = nil; proposedMore = nil; settingsPhase = .preflight
        readGroup = 0x1012; readAttributes()
    }
    @objc func beginNoiseFeedbackTest() {
        guard !handoffSuppressed else { return }
        guard authorized, peripheral?.state == .connected, identity != nil, pending.isEmpty, settingsPhase == nil, moreSettings?[9] == 1 else {
            log("Noise reduction vibration test requires authorized control connection and vibration enabled"); return
        }
        noiseTest = true; roundtripSettings = true
        originalMore = nil; proposedMore = nil; settingsPhase = .preflight
        readGroup = 0x1000; readAttributes()
    }
    func refreshMoreSummary(_ values: Data) {
        guard values.count == 12 else { return }
        summaryLabel.stringValue = "Vibration: \(values[9] == 1 ? "On" : "Off") · LED: \(values[10] == 1 ? "On" : "Off")"
    }
    func writeMore(_ values: Data) {
        guard authorized, let identity = identity, let body = try? (noiseTest ? commonSettingsWriteBody(identity: identity, values: values) : moreSettingsWriteBody(identity: identity, values: values)) else {
            log("Pre-write settings validation failed"); settingsPhase = nil; return
        }
        writeAcknowledged = false
        sendRead(command: 0x1015, body: body)
    }
    func handleSettingsRead(_ values: Data) {
        switch settingsPhase {
        case .preflight:
            if !noiseTest && activeField == .childLock && values[9] != 1 {
                log("Child lock vibration test cancelled: vibration feedback is off."); settingsPhase = nil; return
            }
            originalMore = values
            let desired = desiredEnabled ?? (values[activeOffset] == 0)
            guard let target = try? (noiseTest ? noiseFeedbackSnapshot(values) : moreToggleSnapshot(values, field: activeField, enabled: desired)) else { settingsPhase = nil; return }
            guard values != target else { log("\(settingName) is already in the target state"); settingsPhase = nil; return }
            proposedMore = target
            log("\(settingName): \(values[activeOffset]) → \(target[activeOffset]); remaining \(values.count - 1) setting bytes unchanged. roundtrip=\(roundtripSettings)")
            settingsPhase = .guardRead; readAttributes()
        case .guardRead:
            guard values == originalMore, let target = proposedMore else { log("Settings changed after preflight; write cancelled"); settingsPhase = nil; return }
            settingsPhase = .verifyChange; writeMore(target)
        case .verifyChange:
            guard values == proposedMore else { log("Write readback did not match expected full group; stopping. original=\(originalMore?.map{String(format:"%02X",$0)}.joined() ?? "unknown")"); settingsPhase = nil; return }
            log("\(settingName) change confirmed by full-group readback, ACK=\(writeAcknowledged)")
            if roundtripSettings {
                settingsPhase = .restoreGuard
                if noiseTest {
                    log("Noise reduction change confirmed; reading and restoring original immediately without extra delay.")
                    readAttributes()
                } else if activeField == .childLock {
                    log("\(settingName): holding 5s for haptic observation before reading and restoring; readback alone does not confirm vibration.")
                    Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                        guard let self = self, self.settingsPhase == .restoreGuard else { return }
                        guard self.authorized, self.peripheral?.state == .connected else {
                            self.log("\(self.settingName) restore interrupted: disconnected, state must be re-read."); self.settingsPhase = nil; return
                        }
                        self.readAttributes()
                    }
                } else { readAttributes() }
            }
            else { settingsPhase = nil; refreshMoreSummary(values) }
        case .restoreGuard:
            guard values == proposedMore, let original = originalMore else { log("Settings changed; pausing restore"); settingsPhase = nil; return }
            settingsPhase = .verifyRestore; writeMore(original)
        case .verifyRestore:
            guard values == originalMore else { log("Original restore readback mismatch; check logs"); settingsPhase = nil; return }
            log("PASS: \(settingName) change and restore verified by full-group readback; other \(values.count - 1) bytes intact, restore ACK=\(writeAcknowledged)")
            refreshMoreSummary(values)
            if noiseTest { pulseWorkflow?.restored = true }
            settingsPhase = nil
        case nil: break
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    @MainActor
    func studioWindowDidAppear() {
        studioWindowVisible = true
        UserDefaults.standard.set(true, forKey: "sidebarWasVisible")
        studioStore.syncFromProbe()
    }
    @MainActor
    func studioWindowDidDisappear() {
        studioWindowVisible = false
        UserDefaults.standard.set(false, forKey: "sidebarWasVisible")
        restoreAccessoryPolicyIfNoNormalWindows()
    }
    @MainActor
    func settingsWindowDidAppear() {
        settingsWindowVisible = true
    }
    @MainActor
    func settingsWindowDidDisappear() {
        settingsWindowVisible = false
        restoreAccessoryPolicyIfNoNormalWindows()
    }
    @MainActor
    func restoreAccessoryPolicyIfNoNormalWindows() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            let hasVisibleNormal = NSApp.windows.contains { win in
                win.isVisible && win.level == .normal && win.canBecomeKey
            }
            if !hasVisibleNormal && !studioWindowVisible && !settingsWindowVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
    @MainActor
    private static func findStatusBarButton(in view: NSView) -> NSStatusBarButton? {
        if let btn = view as? NSStatusBarButton { return btn }
        for sub in view.subviews {
            if let found = findStatusBarButton(in: sub) { return found }
        }
        return nil
    }
    @MainActor
    func openMenuBarExtraProgrammatically() {
        for win in NSApp.windows {
            if let root = win.contentView, let btn = Self.findStatusBarButton(in: root) {
                NSApp.activate()
                if let action = btn.action {
                    btn.sendAction(action, to: btn.target)
                } else {
                    btn.performClick(nil)
                }
                return
            }
        }
        let desc = NSApp.windows.map { "\(type(of: $0))(lvl=\($0.level.rawValue),vis=\($0.isVisible))" }.joined(separator: ", ")
        log("openMenuBarExtraProgrammatically: no NSStatusBarButton found in windows: \(desc)")
        studioStore.requestOpenStudio(section: nil)
    }
    func requestFreshBattery() {
        guard !batteryReadPending, Date().timeIntervalSince(batteryReadStarted) > 4 else { return }
        batteryReadPending = true; batteryReadStarted = Date()
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/MicProBatteryReader")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let process = Process(); process.executableURL = path
            let pipe = Pipe(); process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
            var level: Int?
            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if process.terminationStatus == 0, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   let value = object["percent"] as? Int, (1...100).contains(value) { level = value }
            } catch {}
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.batteryReadPending = false
                if let value = level {
                    self.helperBatteryLevel = value; self.helperBatteryAt = Date()
                    self.lastBatteryLevel = value; UserDefaults.standard.set(value, forKey: "lastBatteryLevel")
                }
                self.refreshBatteryDisplay()
            }
        }
    }
    func refreshBatteryDisplay() {
        let previous = batteryLevel
        batteryIsCached = false
        if SystemBattery.device()?.isConnected() != true || handoffSuppressed { batteryPowerReading = nil }
        if SystemBattery.device()?.isConnected() == true, currentBatteryPower == nil { requestFreshBattery() }
        if let reading = currentBatteryPower {
            batteryLevel = reading.info.percent; lastBatteryLevel = reading.info.percent; batterySource = "Device Battery Read-Only"
        } else if SystemBattery.device()?.isConnected() == true, Date().timeIntervalSince(helperBatteryAt) < 12, let level = helperBatteryLevel {
            batteryLevel = level; lastBatteryLevel = level; batterySource = "macOS Helper"
        } else if let level = SystemBattery.micProLevel() {
            batteryLevel = level; batterySource = "macOS Bluetooth"; lastBatteryLevel = level
            UserDefaults.standard.set(level, forKey: "lastBatteryLevel")
        } else if SystemBattery.device()?.isConnected() == true, let last = lastBatteryLevel {
            batteryLevel = last; batteryIsCached = true; batterySource = "macOS Cached"
        }
        else if peripheral?.state == .connected, let level = bleBatteryLevel { batteryLevel = level; batterySource = "BLE" }
        else { batteryLevel = nil; batterySource = nil }
        updateStatusTitle()
        if batteryLevel != previous, let level = batteryLevel { log("Battery updated: \(level)%, source=\(batterySource ?? "Unknown")") }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        buildCompactMenu(menu)
    }
    @objc func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
    }
    @objc func toggleControlConnection() {
        guard !handoffSuppressed else { lastActionSummary="Click Return to Mac first"; return }
        guard settingsPhase == nil, pending.isEmpty, !bluetoothOperation else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { controlWanted = false; central.cancelPeripheralConnection(p) }
        else { rescan() }
    }
    @objc func toggleBluetooth() {
        guard !handoffSuppressed else { lastActionSummary="Click Return to Mac first"; return }
        lc3Session?.stop()
        port10Session?.closeWarmChannel()
        guard !bluetoothOperation, settingsPhase == nil, pending.isEmpty, let device = SystemBattery.device() else { return }
        let disconnect = device.isConnected()
        bluetoothOperation = true; bluetoothResult = nil
        controlWanted = false
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        log(disconnect ? "Disconnecting Mic Pro classic Bluetooth audio…" : "Connecting Mic Pro classic Bluetooth audio; releasing settings control first…")
        performClassicConnection(device, disconnect: disconnect, source: "audio-menu")
    }
    func performClassicConnection(_ device: IOBluetoothDevice, disconnect: Bool, source: String, attempt: Int = 0) {
        guard disconnect || !handoffSuppressed else {
            log("Blocked audio reconnect during handoff: source=\(source)")
            replyMacReturn(success:false); return
        }
        if attempt == 0 { log("Classic Bluetooth request: source=\(source), disconnect=\(disconnect), suppressed=\(handoffSuppressed)") }
        if peripheral != nil {
            guard attempt < 25 else {
                dockConnectRequested=false; bluetoothOperation = false; bluetoothResult = "Control channel not yet disconnected; try connecting audio again shortly"; replyMacReturn(success:false); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.performClassicConnection(device, disconnect: disconnect, source: source, attempt: attempt + 1)
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = disconnect ? device.closeConnection() : device.openConnection()
            DispatchQueue.main.async {
                self?.verifyBluetoothOperation(disconnect: disconnect, result: result)
            }
        }
    }

    func verifyBluetoothOperation(disconnect: Bool, result: IOReturn, attempt: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self else { return }
            let connected = SystemBattery.device()?.isConnected() == true
            if connected == !disconnect {
                self.lastActionSummary = disconnect ? "Mac Bluetooth disconnected" : "Mac Bluetooth connected · Select mic input"
                if !disconnect { UserDefaults.standard.removeObject(forKey:"meetingModeRequested");self.replyMacReturn(success:true) }
                self.dockConnectRequested=false; self.bluetoothOperation = false; self.bluetoothResult = nil
                self.log(disconnect ? "Mic Pro Bluetooth disconnected" : "Mic Pro Bluetooth connected; select microphone in Input menu")
                if !disconnect { self.consecutiveTelemetryTimeouts = 0 }
                self.refreshBatteryDisplay()
            } else if attempt < 9 {
                self.verifyBluetoothOperation(disconnect: disconnect, result: result, attempt: attempt + 1)
            } else {
                self.dockConnectRequested=false; self.bluetoothOperation = false
                self.replyMacReturn(success:false)
                self.bluetoothResult = "Connection incomplete: ensure mic is powered on and disconnected from phone; enter pairing mode if needed"
                self.lastActionSummary=self.bluetoothResult
                self.log(String(format: "Bluetooth state did not reach expected target, code=%08X", result))
                self.refreshBatteryDisplay()
            }
        }
    }
    @objc func selectAudio(_ item: NSMenuItem) {
        guard let uid = item.representedObject as? String else { return }
        do {
            try AudioRouting.select(uid: uid, direction: item.tag == 0 ? .input : .output)
            if item.tag == 0 { pulseWorkflow?.inputUID = uid }
            log("Switched \(item.tag == 0 ? "input" : "output") to: \(item.title)")
        } catch {
            log(error.localizedDescription)
            let alert = NSAlert(); alert.messageText = "Audio Switch Failed"; alert.informativeText = error.localizedDescription; alert.runModal()
        }
    }
    @objc func showAudioMenu(_ sender: NSButton) {
        let menu=NSMenu();addAudioChoices(to:menu);menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height),in:sender)
    }
    @objc func showDiagnostic() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    func teardownAllChannels() {
        lc3Session?.stop()
        virtualMic?.stop()
        port10Session?.cancel()
        port10Session?.closeWarmChannel()
        interactiveTest?.close()
        bleTransferSession?.cancel()
        recordingReader?.close()
        meetingModeSession?.cancel()
    }
    private func installCleanExitSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.teardownAllChannels()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
    }
    func resetBluetoothLink() {
        teardownAllChannels()
        guard let device = SystemBattery.device(), !bluetoothOperation else { return }
        consecutiveTelemetryTimeouts = 0
        if !device.isConnected() {
            bluetoothOperation = true
            performClassicConnection(device, disconnect: false, source: "reset-link")
            return
        }
        bluetoothOperation = true
        log("Resetting Bluetooth audio link to clear unresponsive channel…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = device.closeConnection()
            Thread.sleep(forTimeInterval: 1.4)
            DispatchQueue.main.async {
                self?.performClassicConnection(device, disconnect: false, source: "reset-link")
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { teardownAllChannels();panelShortcut=nil;edgeDock=nil }
    @objc func quitApp() { NSApp.terminate(nil) }

}
