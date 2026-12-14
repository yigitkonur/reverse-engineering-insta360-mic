import AppKit

extension Probe {
    func updateStatusTitle() {
        let liveBatt = currentBatteryPower?.info.percent ?? batteryLevel
        let isMuted = (latestCommon.flatMap { TXCommonState(data: $0)?.mute }) == true
        let isLC3 = lc3Session?.active == true
        let isCharging = currentBatteryPower?.info.powerType == 1
        let hasUSB = !connectedUSBVolumes().isEmpty

        let symbolName: String
        if hasUSB {
            symbolName = "externaldrive.fill"
        } else if isMuted && SystemBattery.device()?.isConnected() == true {
            symbolName = "mic.slash.fill"
        } else if isLC3 {
            symbolName = "waveform"
        } else if SystemBattery.device()?.isConnected() == true {
            symbolName = "mic.fill"
        } else {
            symbolName = "mic"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Mic Pro")

        if hasUSB {
            statusItem.button?.title = " USB"
        } else if let batt = liveBatt, SystemBattery.device()?.isConnected() == true {
            statusItem.button?.title = isCharging ? " ⚡\(batt)%" : " \(batt)%"
        } else {
            statusItem.button?.title = ""
        }

        if let usb = connectedUSBVolumes().first {
            statusItem.button?.toolTip = "Mic Pro · USB Storage (\(usb.root.lastPathComponent))"
        } else if SystemBattery.device()?.isConnected() == true {
            statusItem.button?.toolTip = isMuted ? "Mic Pro · Muted" : (isCharging ? "Mic Pro · Charging" : "Mic Pro · Connected")
        } else {
            statusItem.button?.toolTip = "Mic Pro · Disconnected"
        }
    }
    func connectedUSBVolumes() -> [USBRecordingStore] {
        if Date().timeIntervalSince(usbVolumeCheckedAt) >= 2 {usbVolumeCheckedAt=Date();cachedUSBVolumes=USBRecordingStore.mounted()}
        return cachedUSBVolumes
    }

    func recordingTransferSnapshot() -> [String:Any]? {
        if let transfer = usbRecordingTransfer,transfer.isRunning { return transfer.snapshot }
        guard let controller = interactiveTest,controller.busy,controller.recordingsRequested,let id = controller.agentRequestID else { return nil }
        if let plan = controller.recordingDownloadPlan {
            return plan.progress.json().merging(["request_id":id,"transport":"bluetooth","can_cancel":controller.stage == "Open"]){a,_ in a}
        }
        return ["request_id":id,"transport":"bluetooth","can_cancel":controller.stage == "Open","phase":"Reading File Index","received_bytes":0,"total_bytes":0,"progress_fraction":0]
    }
    func cancelRecordingTransfer(_ target: String) -> Bool {
        if let transfer = usbRecordingTransfer,transfer.id == target,transfer.isRunning { transfer.cancel();return true }
        if let controller = interactiveTest,controller.agentRequestID == target,controller.busy,controller.recordingsRequested,controller.stage == "Open" {
            controller.recordingCancelled=true;controller.recordingDownloadPlan?.cancel();controller.note("User cancelled recording download; closing control channel only without sending END or delete");controller.close();return true
        }
        return false
    }
    func startRecordingRequest(id: String,fileID: UInt32? = nil,fragment: UInt16? = nil,transport: String = "auto",usbRoot: String? = nil,relative: String? = nil,maxBytes: Int = 512*1024*1024) {
        guard ["auto","bluetooth","usb"].contains(transport),UUID(uuidString:id) != nil else { agentReply(id,["ok":false,"error":"invalid_transport_or_id"]);return }
        guard !(transport == "bluetooth" && relative != nil), !(transport == "usb" && fileID != nil && relative == nil) else {
            agentReply(id,["ok":false,"error":"Bluetooth download requires file_id; USB download requires relative_path."]);return
        }
        let explicitRoot = usbRoot ?? UserDefaults.standard.string(forKey:"recordingUSBRoot")
        let store: USBRecordingStore?
        if let usbRoot=usbRoot { store=try? USBRecordingStore(root:URL(fileURLWithPath:usbRoot)) }
        else {store=explicitRoot.flatMap{try? USBRecordingStore(root:URL(fileURLWithPath:$0))} ?? connectedUSBVolumes().first}
        let useUSB = transport == "usb" || (transport == "auto" && store != nil && (fileID == nil || relative != nil))
        if useUSB {
            guard let store = store else { agentReply(id,["ok":false,"error":TransferError.invalidRoot.localizedDescription]);return }
            guard usbRecordingTransfer == nil,!usbInventoryBusy else { agentReply(id,["ok":false,"error":"File operation in progress; please try again later."]);return }
            if let relative = relative {
                let worker = USBRecordingTransfer(id:id,store:store,relative:relative,destination:URL(fileURLWithPath:projectRoot+"/recordings"))
                usbRecordingTransfer=worker
                DispatchQueue.global(qos:.utility).async { [weak self] in
                    let result=worker.run()
                    DispatchQueue.main.async {
                        guard let self=self else{return};self.lastRecordingTransferEndedAt=Date();self.usbRecordingTransfer=nil
                        self.agentReply(id,result)
                    }
                }
            } else {
                usbInventoryBusy=true
                DispatchQueue.global(qos:.utility).async { [weak self] in
                    let result: [String:Any]
                    do { let items=try store.inventory();result=["ok":true,"action":"recordings-list","transport":"usb","usb_root":store.root.path,"items":items,"total":items.count,"index_complete":true,"scope":"usb_recording_files","read_only":true] }
                    catch { result=["ok":false,"action":"recordings-list","error":error.localizedDescription] }
                    DispatchQueue.main.async { self?.usbInventoryBusy=false;self?.agentReply(id,result) }
                }
            }
            return
        }
        guard !bluetoothOperation,pulseWorkflow == nil,serialPulse == nil,pending.isEmpty,settingsPhase == nil,primaryControlAvailable,peripheral == nil else { agentReply(id,["ok":false,"error":"Connect Mic Pro via Bluetooth audio or select a connected USB recording drive."]);return }
        if interactiveTest == nil { interactiveTest=InteractiveSerialTest(probe:self) }
        interactiveTest?.startRecordings(id:id,fileID:fileID,fragment:fragment,maxBytes:maxBytes)
    }
}
