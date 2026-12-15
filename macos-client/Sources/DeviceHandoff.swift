import AppKit
import IOBluetooth

extension Probe {
    var handoffSuppressed: Bool { handoffState.suppressAppConnections }
    var deviceTransactionBusy: Bool {
        meetingModeSession != nil || bluetoothOperation || pulseWorkflow != nil || serialPulse != nil || !pending.isEmpty || settingsPhase != nil ||
        interactiveTest?.busy == true || bleTransferSession?.active == true || recordingReader?.busy == true || usbRecordingTransfer != nil ||
        lc3Session?.active == true || port10Session?.active == true ||
        usbInventoryBusy || screenUI != nil || parallelTimer != nil || serialReadProbe
    }
    var handoffDescription: String {
        switch handoffState.phase {
        case .mac: return "In Use by Mac"
        case .releasing: return "Releasing Mac Connection…"
        case .released: return SystemBattery.device()?.isConnected() == true ? "Mac Connection Reappeared · App Still Paused" : "Mac Disconnected · Phone Connection Unconfirmed"
        case .unconfirmed: return "App Connections Paused · Mac Release Unconfirmed"
        }
    }
    func persistHandoffIntent() { UserDefaults.standard.set(handoffSuppressed,forKey:"handoffSuppressConnections") }
    @objc func handoffToPhone() { startDeviceHandoff(id:nil) }
    @objc func connectBackToMac() { returnDeviceToMac(id:nil) }
    @objc func toggleDeviceOwnership() { if handoffSuppressed { connectBackToMac() } else { handoffToPhone() } }
    func startDeviceHandoff(id: String?) {
        guard handoffState.beginRelease(busy:deviceTransactionBusy) else {
            lastActionSummary="Operation in progress; handoff will wait until it finishes. Transfers or recordings will not be cancelled."
            if let id=id { agentReply(id,["ok":false,"error":"busy"]) };return
        }
        persistHandoffIntent(); bluetoothOperation=true; controlWanted=false; reconnectAttempts=0; switchingToControl=false
        startHandoffObservation()
        connectionToken=UUID();central.stopScan();scanTimer?.invalidate();scanTimer=nil;batteryTimer?.invalidate();batteryTimer=nil
        if let p=peripheral { central.cancelPeripheralConnection(p) }
        if let channel=serialProbeChannel { _=channel.close();serialProbeChannel=nil }
        lastActionSummary=handoffDescription;log("Hand off to phone: pausing app connections and releasing BLE/Classic links without unpairing.")
        waitForHandoffControl(id:id,attempt:0)
    }
    func waitForHandoffControl(id: String?,attempt: Int) {
        if peripheral != nil {
            guard attempt<25 else { completeDeviceHandoff(id:id,timedOut:true);return }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self] in self?.waitForHandoffControl(id:id,attempt:attempt+1) };return
        }
        guard let device=SystemBattery.device(),device.isConnected() else { completeDeviceHandoff(id:id,timedOut:false);return }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=device.closeConnection()
            DispatchQueue.main.async { self?.verifyDeviceHandoff(id:id,result:result,attempt:0) }
        }
    }
    func verifyDeviceHandoff(id: String?,result: IOReturn,attempt: Int) {
        if SystemBattery.device()?.isConnected() != true && peripheral == nil { completeDeviceHandoff(id:id,timedOut:false);return }
        guard attempt<20 else { log(String(format:"Handoff release unconfirmed, code=%08X",result));completeDeviceHandoff(id:id,timedOut:true);return }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in self?.verifyDeviceHandoff(id:id,result:result,attempt:attempt+1) }
    }
    func completeDeviceHandoff(id: String?,timedOut: Bool) {
        _=handoffState.observeRelease(classicConnected:SystemBattery.device()?.isConnected() == true,controlConnected:peripheral != nil || serialProbeChannel != nil,timedOut:timedOut)
        bluetoothOperation=false;lastActionSummary=handoffState.phase == .released ? "Mac disconnected; phone takeover unverified — device may still be undiscoverable after triple-press." : handoffDescription;bluetoothResult=handoffState.phase == .released ? nil : handoffDescription
        log(handoffDescription);refreshBatteryDisplay()
        if let id=id { agentReply(id,["ok":handoffState.phase == .released,"mac_released":handoffState.phase == .released,"app_connections_suppressed":true,"phone_connected":NSNull(),"phone_connection_verified":false,"phone_discovery_status":"unverified","pairing_removed":false,"error":handoffState.phase == .released ? NSNull() : "release_unconfirmed" as Any]) }
    }
    func returnDeviceToMac(id: String?) {
        guard !deviceTransactionBusy else { if let id=id { agentReply(id,["ok":false,"error":"busy"]) };lastActionSummary="Wait for the current operation to finish before reconnecting to Mac";return }
        guard let device=SystemBattery.device() else { lastActionSummary="Paired Mic Pro not found; open System Settings > Bluetooth";if let id=id { agentReply(id,["ok":false,"error":"not_paired"]) };return }
        log("Received return-to-Mac request: source=\(id == nil ? "ui" : "agent"), request=\(id ?? "none"), previously suppressed=\(handoffSuppressed)")
        stopHandoffObservation(source: id == nil ? "ui" : "agent")
        _=handoffState.returnToMac(busy:false);persistHandoffIntent();lastActionSummary="Reconnecting to Mac · If still connected to phone, disconnect there first"
        if device.isConnected() { UserDefaults.standard.removeObject(forKey:"meetingModeRequested");refreshBatteryDisplay();if let id=id { agentReply(id,["ok":true,"audio_connected":true]) };return }
        returnMacRequestID=id;bluetoothOperation=true;bluetoothResult=nil;controlWanted=false
        if let p=peripheral { central.cancelPeripheralConnection(p) }
        performClassicConnection(device,disconnect:false,source:id == nil ? "handoff-ui" : "handoff-agent")
    }
    func replyMacReturn(success: Bool) {
        guard let id=returnMacRequestID else{return};returnMacRequestID=nil
        agentReply(id,["ok":success,"audio_connected":success,"app_connections_suppressed":false,"phone_connected":NSNull(),"error":success ? NSNull() : "mac_connection_unconfirmed" as Any])
    }
}
