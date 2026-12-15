import AppKit

extension Probe {
    func updateStatusTitle() {
        Task { @MainActor in
            self.studioStore.syncFromProbe()
        }
    }
    func connectedUSBVolumes() -> [USBRecordingStore] {
        if Date().timeIntervalSince(usbVolumeCheckedAt) >= 2 {usbVolumeCheckedAt=Date();cachedUSBVolumes=USBRecordingStore.mounted()}
        return cachedUSBVolumes
    }

    func recordingTransferSnapshot() -> [String:Any]? {
        if let transfer = usbRecordingTransfer,transfer.isRunning { return transfer.snapshot }
        if let ble = bleTransferSession, ble.active { return ble.snapshot }
        guard let controller = interactiveTest,controller.busy,controller.recordingsRequested,let id = controller.agentRequestID else { return nil }
        if let plan = controller.recordingDownloadPlan {
            return plan.progress.json().merging(["request_id":id,"transport":"bluetooth","can_cancel":controller.stage == "Open"]){a,_ in a}
        }
        return ["request_id":id,"transport":"bluetooth","can_cancel":controller.stage == "Open","phase":"Reading File Index","received_bytes":0,"total_bytes":0,"progress_fraction":0]
    }
    func cancelRecordingTransfer(_ target: String) -> Bool {
        if let transfer = usbRecordingTransfer,transfer.id == target,transfer.isRunning { transfer.cancel();return true }
        if let ble = bleTransferSession, ble.id == target, ble.active { ble.cancel(); return true }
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
        guard !bluetoothOperation, bleTransferSession?.active != true, port10Session?.active != true, lc3Session?.active != true, pulseWorkflow == nil, serialPulse == nil, pending.isEmpty, settingsPhase == nil, peripheral == nil else {
            agentReply(id,["ok":false,"error":"Mic Pro is finishing another Bluetooth task. Please try again in a moment."]);return
        }
        if primaryControlAvailable {
            if interactiveTest == nil { interactiveTest=InteractiveSerialTest(probe:self) }
            interactiveTest?.startRecordings(id:id,fileID:fileID,fragment:fragment,maxBytes:maxBytes)
            return
        }
        // When Classic BT is disconnected (e.g. Mic Pro is already in OPUS / BLE mode), allow BLE direct download & WAV restore.
        if let fid = fileID {
            startBLETransfer(id: id, fileID: fid, fragment: fragment, metadata: nil, identity: nil, isTranscode: true, maxBytes: maxBytes)
            return
        }
        agentReply(id,["ok":false,"error":"Mic Pro is not connected over Bluetooth. Connect Mic Pro and try again."])
    }

    func startBLETransfer(id: String, fileID: UInt32, fragment: UInt16?, metadata: Data?, identity: Data?, isTranscode: Bool, maxBytes: Int) {
        let session = BLETransferSession(
            probe: self,
            id: id,
            fileID: fileID,
            fragment: fragment,
            metadata: metadata,
            identity: identity,
            isTranscode: isTranscode,
            maxBytes: maxBytes
        )
        bleTransferSession = session
        session.start()
    }
}
