import AppKit

final class PowerDashboard {
    let window: NSWindow
    let battery = NSTextField(labelWithString: "")
    let activity = NSTextField(wrappingLabelWithString: "")
    let recording = NSTextField(labelWithString: "")
    let analysis = NSTextField(wrappingLabelWithString: "")
    let advice = NSTextField(wrappingLabelWithString: "")
    init(probe: Probe) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560), styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
        window.title = "Mic Pro · Battery & Power"; window.isReleasedWhenClosed = false
        let root = window.contentView!
        battery.font = .systemFont(ofSize: 32, weight: .semibold)
        activity.font = .systemFont(ofSize: 16, weight: .medium)
        recording.font = .systemFont(ofSize: 16)
        analysis.font = .systemFont(ofSize: 14)
        advice.font = .systemFont(ofSize: 13); advice.textColor = .secondaryLabelColor
        for (view, frame) in [(battery,NSRect(x: 28,y: 482,width: 624,height: 48)),
                              (activity,NSRect(x: 28,y: 416,width: 624,height: 62)),
                              (recording,NSRect(x: 28,y: 378,width: 624,height: 30)),
                              (analysis,NSRect(x: 28,y: 170,width: 624,height: 198)),
                              (advice,NSRect(x: 28,y: 56,width: 624,height: 106))] {
            view.frame = frame; root.addSubview(view)
        }
        let refresh = NSButton(title: "Refresh Status", target: probe, action: #selector(Probe.refreshPowerStatus))
        refresh.frame = NSRect(x: 26,y: 18,width: 166,height: 30); root.addSubview(refresh)
        let history = NSButton(title: "View Power Log", target: probe, action: #selector(Probe.openPowerHistory))
        history.frame = NSRect(x: 202,y: 18,width: 166,height: 30); root.addSubview(history)
        window.center()
    }
    func show() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
}

extension Probe {
    var currentRecording: Bool? {
        guard SystemBattery.device()?.isConnected() == true, let at = lastInternalRecordingAt, Date().timeIntervalSince(at) <= 90 else { return nil }
        return lastInternalRecording
    }
    func loadPowerHistory() {
        guard !powerHistoryLoaded else { return }; powerHistoryLoaded = true
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let contents = try? String(contentsOfFile: projectRoot + "/logs/power-v2.jsonl", encoding: .utf8) else { return }
        powerHistory = contents.split(separator: "\n").suffix(5000).compactMap { try? decoder.decode(PowerObservation.self, from: Data($0.utf8)) }
        if let log = try? String(contentsOfFile:projectRoot + "/logs/probe.log",encoding:.utf8) {
            powerHistory = PowerInsights.excludingTransfers(PowerInsights.excludingMutations(powerHistory,dates:PowerInsights.mutationDates(log:log)),intervals:PowerInsights.transferIntervals(log:log))
        }
    }
    func pollRecordingIfNeeded(force: Bool = false) {
        guard !handoffSuppressed, !deviceTransactionBusy,
              Date().timeIntervalSince(lastTelemetryAttempt) >= (force ? 5 : 30), primaryControlAvailable,
              !bluetoothOperation, pulseWorkflow == nil, serialPulse == nil, settingsPhase == nil, pending.isEmpty,
              peripheral == nil, central?.isScanning != true else { return }
        lastTelemetryAttempt = Date()
        if recordingReader == nil { recordingReader = InteractiveSerialTest(probe: self) }
        recordingReader?.startTelemetry { [weak self] plan in
            guard let self = self else { return }
            if let common = plan?.common, let more = plan?.more {
                self.consecutiveTelemetryTimeouts = 0
                let needsFullMetadata = !self.authorized || self.firmwareVersion == nil || self.autoDeleteAfterTransfer == nil
                self.authorized = true
                if let id = plan?.identity { self.identity = id }
                self.latestCommon = common; self.latestMore = more; self.moreSettings = more
                self.lastInternalRecording = common[0] == 1; self.lastInternalRecordingAt = Date(); self.telemetryError = nil
                self.batteryPowerReading = plan?.batteryInfo.map { BatteryPowerReading(info:$0,at:plan?.batteryReadAt ?? Date()) }
                if let reading = self.batteryPowerReading {
                    self.log("Battery read-only: level=\(reading.info.percent), power_type=\(reading.info.powerType)")
                }
                self.refreshBatteryDisplay()
                if needsFullMetadata {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self = self, !self.deviceTransactionBusy, !self.handoffSuppressed, self.primaryControlAvailable, self.peripheral == nil else { return }
                        if self.port10Session == nil { self.port10Session = Port10DirectSession(probe: self) }
                        self.port10Session?.startSettingsGet(id: nil)
                    }
                } else if let inv = plan?.wallpaperInventory {
                    self.scheduleAutoSyncWallpaperIfNeeded(inventory: inv)
                }
            } else {
                if SystemBattery.device()?.isConnected() == true && plan?.state == .failed {
                    self.consecutiveTelemetryTimeouts += 1
                }
                self.batteryPowerReading = nil
                self.telemetryError = "Device status query incomplete"
            }
            self.lastPowerUIAt = .distantPast; self.updatePowerUI()
        }
    }
    var currentBatteryPower: BatteryPowerReading? {
        guard !handoffSuppressed, let reading = batteryPowerReading,
              reading.fresh(connected:SystemBattery.device()?.isConnected() == true) else { return nil }
        return reading
    }
    var chargingLabel: String { currentBatteryPower?.label(connected:true) ?? "Charging status unknown" }
    var currentCharging: Bool? {
        guard let reading = currentBatteryPower else { return nil }
        if reading.info.powerType == 0 { return false }
        return reading.info.percent < 100 ? true : nil
    }
    var batteryReadAt: Date? {
        currentBatteryPower?.at ?? (helperBatteryAt == .distantPast ? nil : helperBatteryAt)
    }
    var chargingTooltip: String {
        "Charging and power status are reported by the device roughly every 30s; at 100% on power, it shows \"Power connected\" without inferring full charge."
    }
    func powerStrings() -> (battery: String, read: String, activity: String, recording: String, advice: String) {
        let usage = PowerMonitor.usage(maxAge:0.8)
        let connected = SystemBattery.device()?.isConnected() == true
        let names = usage["active_input_client_names"] as? [String]
        let running = usage["mic_input_running"] as? Bool
        let activity: String
        if !connected { activity = "Mac Input: Device not connected" }
        else if let names = names, !names.isEmpty { activity = "Mic in use by: " + names.joined(separator: ", ") }
        else if running == true { activity = "Mac capturing audio · Unrecognized app" }
        else if running == false { activity = "Mac Input: No active capture detected" }
        else { activity = "Mac Input: Status unavailable" }
        let battery = "Mic Pro: " + (batteryLevel.map { "\($0)%" + (batteryIsCached ? " (cached)" : "") } ?? "Unknown") + " · " + chargingLabel
        let read = batteryReadAt.map { "Battery read: \(max(0, Int(Date().timeIntervalSince($0))))s ago · \(batterySource ?? "Unknown source")" } ?? "Waiting for battery update"
        let recording = "On-device Recording: " + PowerInsights.recordingLabel(lastInternalRecording, at: lastInternalRecordingAt, connected: connected)
        var advice = ""
        if running == true { advice += "Quit or stop mic monitoring in active apps when idle to save battery.\n" }
        if currentRecording == true { advice += "On-device recording is active; stop it manually if no local backup is needed.\n" }
        advice += "Battery, charging, and recording are polled read-only every ~30s, then the control link closes; macOS fallback battery refreshes every ~5s. At 100% on power, status shows \"Power connected\".\nBattery precision depends on firmware and macOS; unchanged readings do not mean zero drain, and observed averages do not predict exact battery life."
        return (battery,read,activity,recording,advice)
    }
    func addPowerMenu(to menu: NSMenu) {
        for key in ["read", "activity", "recording"] {
            let item = NSMenuItem(title: "Updating…", action: nil, keyEquivalent: ""); item.isEnabled = false
            powerMenuLabels[key] = item; menu.addItem(item)
        }
        let details = menu.addItem(withTitle: "Battery & Power Details…", action: #selector(showPowerDashboard), keyEquivalent: ""); details.target = self
        lastPowerUIAt = .distantPast; updatePowerUI(force:true)
    }
    func updatePowerUI(force:Bool=false) {
        guard Date().timeIntervalSince(lastPowerUIAt) >= 1 else { return }; lastPowerUIAt = Date()
        updateStatusTitle()
        recordingFilesWindow?.tick()
        let studioOrPopoverVisible = MainActor.assumeIsolated { controlPanel?.window.isVisible == true || menuPopover?.popover.isShown == true }
        guard force || studioOrPopoverVisible || powerWindow?.window.isVisible == true else{return}
        let text = powerStrings()
        powerMenuLabels["battery"]?.title = text.battery
        powerMenuLabels["read"]?.title = text.read
        powerMenuLabels["activity"]?.title = text.activity
        powerMenuLabels["recording"]?.title = text.recording
        Task { @MainActor in
            controlPanel?.update(probe:self)
            menuPopover?.update(probe:self)
        }
        guard let dashboard = powerWindow, dashboard.window.isVisible else { return }
        loadPowerHistory()
        dashboard.battery.stringValue = text.battery
        dashboard.activity.stringValue = text.activity + "\n" + text.read
        dashboard.recording.stringValue = text.recording
        dashboard.analysis.stringValue = PowerInsights.summary(powerHistory)
        dashboard.advice.stringValue = text.advice + (telemetryError.map { "\n" + $0 + "; will retry shortly." } ?? "")
    }
    @objc func showPowerDashboard() {
        if powerWindow == nil { powerWindow = PowerDashboard(probe: self) }
        powerWindow?.show(); lastPowerUIAt = .distantPast; updatePowerUI(); refreshPowerStatus()
    }
    @objc func refreshPowerStatus() { requestFreshBattery(); pollRecordingIfNeeded(force: true) }
    @objc func openPowerHistory() { NSWorkspace.shared.selectFile(projectRoot + "/logs/power-v2.jsonl", inFileViewerRootedAtPath: projectRoot + "/logs") }
}
