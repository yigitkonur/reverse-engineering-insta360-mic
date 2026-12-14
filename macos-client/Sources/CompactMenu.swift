import AppKit

extension Probe {
    func buildCompactMenu(_ menu: NSMenu) {
        refreshBatteryDisplay(); menu.removeAllItems()
        let header = NSMenuItem(title:"Mic Pro · " + (connectedUSBVolumes().first != nil ? "USB Connected" : primaryControlAvailable ? "Control Ready" : SystemBattery.device()?.isConnected() == true ? "Connected" : "Disconnected"),action:nil,keyEquivalent:"")
        header.isEnabled = false;menu.addItem(header)
        powerMenuLabels = [:];menu.addItem(.separator())
        let idle = !deviceTransactionBusy
        func action(_ title: String,_ selector: Selector,_ symbol: String,_ enabled: Bool = true) {
            let row = menu.addItem(withTitle:title,action:selector,keyEquivalent:"");row.target = self;row.isEnabled = enabled
            row.image = NSImage(systemSymbolName:symbol,accessibilityDescription:title)
        }
        action("Open Control Panel…",#selector(showControlPanel),"slider.horizontal.3")
        menu.addItem(.separator());addAudioChoices(to:menu)
        let connected = SystemBattery.device()?.isConnected() == true
        action(handoffSuppressed ? "Return to Mac" : "Send to Phone",#selector(toggleDeviceOwnership),"iphone",idle && SystemBattery.device() != nil)
        action(connected ? "Disconnect Mic" : "Connect Mic",#selector(toggleBluetooth),connected ? "link" : "link.badge.plus",idle && !handoffSuppressed && SystemBattery.device() != nil)
        menu.addItem(.separator())
        action("Recordings…",#selector(showRecordingFiles),"folder")
        action("Battery & Power…",#selector(showPowerDashboard),"battery.100")
        action("Back Up Current Wallpaper",#selector(backupWallpaper),"square.and.arrow.down",idle && primaryControlAvailable)
        let advanced = NSMenuItem(title:"Advanced",action:nil,keyEquivalent:"");let submenu = NSMenu(title:"Advanced");submenu.autoenablesItems = false
        for (title,selector) in [("Bluetooth Diagnostics…",#selector(showDiagnostic)),("Interactive Audio Test…",#selector(showInteractiveTest)),("Observe Phone Discovery (60s)",#selector(observeDiscoveryBroadcasts)),("System Bluetooth Settings…",#selector(openBluetoothSettings))] {
            if !DeviceConfig.experimentalFeaturesEnabled && [#selector(showInteractiveTest),#selector(observeDiscoveryBroadcasts)].contains(selector) { continue }
            let row = submenu.addItem(withTitle:title,action:selector,keyEquivalent:"");row.target = self
        }
        let legacy = submenu.addItem(withTitle:"Legacy Control Connect (Drops Audio)",action:#selector(toggleControlConnection),keyEquivalent:"");legacy.target = self;legacy.isEnabled = idle && !handoffSuppressed
        for (title,selector) in [("Toggle Vibration Feedback",#selector(toggleVibration)),("Toggle Status LEDs",#selector(toggleLeds))] {
            let row = submenu.addItem(withTitle:title,action:selector,keyEquivalent:"");row.target = self;row.isEnabled = idle && authorized && moreSettings != nil
        }
        let tips=NSMenuItem(title:"Device Alerts",action:nil,keyEquivalent:"");let tipMenu=NSMenu();tipMenu.autoenablesItems=false
        for (title,selector) in [("Vibrate Once",#selector(vibrateAndReconnect)),("Flash LEDs",#selector(blinkLights))] {let item=tipMenu.addItem(withTitle:title,action:selector,keyEquivalent:"");item.target=self;item.isEnabled=idle && primaryControlAvailable && peripheral == nil}
        tips.submenu=tipMenu;submenu.addItem(tips)
        advanced.submenu = submenu;menu.addItem(advanced);menu.addItem(.separator())
        let version = NSMenuItem(title:"Mic Pro "+AppVersion.version,action:nil,keyEquivalent:"");version.isEnabled = false;menu.addItem(version)
        let quit = menu.addItem(withTitle:"Quit Mic Pro",action:#selector(quitApp),keyEquivalent:"q");quit.target = self
    }
    func addAudioChoices(to menu: NSMenu) {
        guard let devices = try? AudioRouting.devices() else { return }
        for (direction,title,tag) in [(AudioDirection.input,"Input",0),(.output,"Output",1)] {
            let current = try? AudioRouting.current(direction)
            let selected = devices.first { $0.id == current }?.name ?? "Unknown"
            let parent = NSMenuItem(title:title + ": " + selected,action:nil,keyEquivalent:"")
            let choices = NSMenu(title:title)
            for device in devices where direction == .input ? device.inputChannels > 0 : device.outputChannels > 0 {
                let row = choices.addItem(withTitle:device.name,action:#selector(selectAudio(_:)),keyEquivalent:"");row.target = self;row.tag = tag;row.representedObject = device.uid;row.state = current == device.id ? .on : .off
            }
            parent.submenu = choices;menu.addItem(parent)
        }
    }
}
