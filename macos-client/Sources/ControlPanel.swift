import AppKit
import UniformTypeIdentifiers

final class MicDeviceView: NSView {
    var connected = false
    var recording = false
    var preview: NSImage?
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSGraphicsContext.saveGraphicsState();defer{NSGraphicsContext.restoreGraphicsState()}
        let scale=min(bounds.width/248,bounds.height/254);let transform=NSAffineTransform();transform.scale(by:scale);transform.concat()
        let shell=NSBezierPath(ovalIn:NSRect(x:22,y:32,width:204,height:204))
        let shadow=NSShadow();shadow.shadowBlurRadius=10;shadow.shadowOffset=NSSize(width:0,height:-3);shadow.shadowColor=NSColor.black.withAlphaComponent(0.16)
        NSGraphicsContext.saveGraphicsState();shadow.set();NSColor(calibratedWhite:0.32,alpha:1).setFill();shell.fill();NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:NSColor(calibratedWhite:0.48,alpha:1),ending:NSColor(calibratedWhite:0.24,alpha:1))?.draw(in:shell,angle:280)
        NSColor(calibratedWhite:0.10,alpha:1).setFill();NSBezierPath(ovalIn:NSRect(x:34,y:44,width:180,height:180)).fill()
        let screen=NSBezierPath(ovalIn:NSRect(x:39,y:49,width:170,height:170))
        NSGraphicsContext.saveGraphicsState();screen.addClip()
        NSColor(calibratedWhite:0.65,alpha:1).setFill();screen.fill()
        preview?.draw(in:NSRect(x:39,y:71.67,width:170,height:147.33),from:NSRect(x:0,y:32,width:240,height:208),operation:.sourceOver,fraction:1)
        // Bottom physical-label area is separate from the e-ink image.
        let band=NSBezierPath();band.move(to:NSPoint(x:45,y:91));band.curve(to:NSPoint(x:87,y:85),controlPoint1:NSPoint(x:61,y:72),controlPoint2:NSPoint(x:72,y:98));band.curve(to:NSPoint(x:163,y:85),controlPoint1:NSPoint(x:112,y:72),controlPoint2:NSPoint(x:143,y:72));band.curve(to:NSPoint(x:205,y:91),controlPoint1:NSPoint(x:178,y:98),controlPoint2:NSPoint(x:190,y:72));band.line(to:NSPoint(x:220,y:40));band.line(to:NSPoint(x:28,y:40));band.close();NSColor(calibratedWhite:0.07,alpha:1).setFill();band.fill()
        NSColor(calibratedWhite:0.62,alpha:1).setStroke()
        let power=NSBezierPath();power.appendArc(withCenter:NSPoint(x:90,y:68),radius:7,startAngle:125,endAngle:415,clockwise:false);power.lineWidth=2;power.stroke()
        let stem=NSBezierPath();stem.move(to:NSPoint(x:90,y:68));stem.line(to:NSPoint(x:90,y:79));stem.lineWidth=2;stem.stroke()
        for radius in [CGFloat(7),CGFloat(4.5)] {let rec=NSBezierPath(ovalIn:NSRect(x:158-radius,y:68-radius,width:radius*2,height:radius*2));rec.lineWidth=1.5;rec.stroke()}
        NSGraphicsContext.restoreGraphicsState()

    }
}

final class SidebarCanvas: MicSurface { override var isFlipped: Bool {true} }
final class MicSidePanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool {true}
    override var canBecomeMain: Bool {false}
    override func cancelOperation(_ sender: Any?) {onEscape?()}
}
final class ControlPanel: NSObject, NSWindowDelegate {
    let window: MicSidePanel
    weak var probe: Probe?
    let root=SidebarCanvas(), body=SidebarCanvas(), controls=SidebarCanvas(), files=SidebarCanvas(), screenPage=SidebarCanvas(), overview=SidebarCanvas(), quotaPage=SidebarCanvas()
    let scroll=NSScrollView()
    let device=MicDeviceView()
    let screenDevice=MicDeviceView()
    var hardwareTitle: NSTextField!
    let overviewDevice=MicDeviceView()
    let overviewStatus=NSTextField(wrappingLabelWithString:"")
    let overviewQuota=CodexIconButton()
    let quotaDetail=NSTextField(wrappingLabelWithString:"")
    let connection=NSTextField(wrappingLabelWithString:"")
    let battery=NSTextField(labelWithString:"")
    let charging=NSTextField(labelWithString:"")
    let batteryNote=NSTextField(labelWithString:"")
    let activity=NSTextField(wrappingLabelWithString:"")
    let recording=NSTextField(labelWithString:"")
    let feedback=NSTextField(wrappingLabelWithString:"")
    let libraryStatus=NSTextField(wrappingLabelWithString:"")
    let progress=NSProgressIndicator()
    let input=NSPopUpButton(), output=NSPopUpButton()
    let tabs=NSSegmentedControl(labels:["Overview","Device","Recordings","Codex"],trackingMode:.selectOne,target:nil,action:nil)
    let pin=NSButton(checkboxWithTitle:"Pin",target:nil,action:nil)
    var actions=[NSButton](), connectionButton: NSButton!, handoffButton: NSButton!
    var wallpaperEditor: WallpaperEditor?
    var wallpaperLibrary: WallpaperLibraryWindow?
    var previewPath: String?
    var shortcutStatus=NSTextField(wrappingLabelWithString:"")
    var noise=NSTextField(labelWithString:"")
    var vibration=NSButton(checkboxWithTitle:"Vibration Feedback",target:nil,action:nil)
    var leds=NSButton(checkboxWithTitle:"Status LEDs",target:nil,action:nil)
    var settingsNote=NSTextField(wrappingLabelWithString:"")
    var selectedTab=0, screenID: NSNumber?, repositioning=false
    var observers=[NSObjectProtocol](), outsideMonitor: Any?
    var pinned: Bool {UserDefaults.standard.bool(forKey:"sidebarPinned")}
    init(probe: Probe?) {
        self.probe=probe
        window=MicSidePanel(contentRect:NSRect(x:0,y:0,width:400,height:820),styleMask:[.titled,.fullSizeContentView,.nonactivatingPanel],backing:.buffered,defer:false)
        super.init()
        window.title="Mic Pro · Control Panel";window.isReleasedWhenClosed=false;window.delegate=self
        window.titleVisibility = .hidden;window.titlebarAppearsTransparent=true
        for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {window.standardWindowButton(button)?.isHidden=true}
        window.isMovable=false;window.level = .floating
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        window.becomesKeyOnlyIfNeeded=false;window.isFloatingPanel=true;window.hidesOnDeactivate = !pinned
        window.appearance=nil;window.backgroundColor=MicStyle.paper
        root.wantsLayer=true;root.layer?.backgroundColor=MicStyle.paper.cgColor;root.layer?.cornerRadius=14
        root.autoresizingMask=[.width,.height];window.contentView=root
        MicStyle.label("Mic Pro",in:root,frame:NSRect(x:22,y:18,width:190,height:24),size:14,weight:.semibold)
        pin.frame=NSRect(x:270,y:17,width:70,height:26);pin.target=self;pin.action=#selector(togglePin);root.addSubview(pin)
        let close=MicStyle.button("",in:root,frame:NSRect(x:349,y:16,width:30,height:28),target:self,action:#selector(hide),symbol:"xmark");close.setAccessibilityLabel("Close Panel")
        device.frame=NSRect(x:22,y:62,width:135,height:139);device.setAccessibilityLabel("Last verified screen wallpaper (local cache)");root.addSubview(device)
        hardwareTitle=MicStyle.label("Your Mic Pro",in:root,frame:NSRect(x:174,y:75,width:200,height:28),size:23,weight:.semibold)
        connection.frame=NSRect(x:175,y:109,width:201,height:34);connection.font = .systemFont(ofSize:11);root.addSubview(connection)
        battery.frame=NSRect(x:173,y:146,width:135,height:40);battery.font = .monospacedDigitSystemFont(ofSize:31,weight:.medium);battery.textColor=MicStyle.ink;root.addSubview(battery)
        charging.font = .systemFont(ofSize:11,weight:.medium);root.addSubview(charging)
        batteryNote.frame=NSRect(x:175,y:190,width:205,height:16);batteryNote.font = .systemFont(ofSize:10);batteryNote.textColor=MicStyle.muted;root.addSubview(batteryNote)
        recording.frame=NSRect(x:24,y:212,width:353,height:22);recording.font = .systemFont(ofSize:11);recording.textColor=MicStyle.muted;root.addSubview(recording)
        tabs.frame=NSRect(x:22,y:244,width:356,height:30);tabs.target=self;tabs.action=#selector(tabChanged);tabs.selectedSegment=0;root.addSubview(tabs)
        scroll.hasVerticalScroller=true;scroll.drawsBackground=false;scroll.documentView=body;root.addSubview(scroll)
        for page in [overview,controls,files,screenPage,quotaPage] {body.addSubview(page)}
        buildControls();buildFiles();buildScreen();buildOverview();buildQuota()
        for view in controls.subviews {view.frame.origin.y += 175}
        for view in [device,hardwareTitle!,connection,battery,charging,batteryNote,recording] {view.removeFromSuperview();controls.addSubview(view)}
        device.frame=NSRect(x:0,y:0,width:125,height:129);hardwareTitle.frame=NSRect(x:141,y:10,width:209,height:28)
        connection.frame=NSRect(x:142,y:44,width:207,height:30);battery.frame=NSRect(x:140,y:79,width:108,height:38)
        charging.frame=NSRect(x:252,y:90,width:98,height:18)
        batteryNote.frame=NSRect(x:142,y:119,width:207,height:18);recording.frame=NSRect(x:2,y:147,width:347,height:22)
        tabs.frame=NSRect(x:22,y:60,width:356,height:30)
        progress.style = .spinning;progress.isDisplayedWhenStopped=false;root.addSubview(progress)
        feedback.font = .systemFont(ofSize:11);feedback.textColor=MicStyle.muted;root.addSubview(feedback)
        handoffButton=MicStyle.button("Send to Phone",in:root,frame:.zero,target:probe,action:#selector(Probe.toggleDeviceOwnership),symbol:"iphone")
        let more=MicStyle.button("Settings",in:root,frame:.zero,target:self,action:#selector(showSettings),symbol:"ellipsis")
        more.identifier=NSUserInterfaceItemIdentifier("sidebarMore")
        window.onEscape={[weak self] in self?.hide()}
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in self?.position(followMouse:false)})
        outsideMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]){[weak self] _ in guard let self=self,!self.pinned else{return};self.hide()}
        layout();selectTab(0);updatePin()
    }
    deinit {observers.forEach{NotificationCenter.default.removeObserver($0)};if let monitor=outsideMonitor {NSEvent.removeMonitor(monitor)}}
    func buildControls() {
        MicStyle.label("Audio Routing",in:controls,frame:NSRect(x:0,y:5,width:320,height:24),size:14,weight:.semibold)
        for (popup,y,tag,title,symbol) in [(input,42.0,0,"Input Device","mic"),(output,106.0,1,"Output Device","speaker.wave.2")] {
            MicStyle.label(title,in:controls,frame:NSRect(x:6,y:y,width:300,height:18),size:10,muted:true)
            popup.frame=NSRect(x:0,y:y+19,width:352,height:30);popup.font = .systemFont(ofSize:12);popup.target=probe;popup.action=#selector(Probe.selectPanelAudio(_:));popup.tag=tag;controls.addSubview(popup)
            popup.setAccessibilityLabel(title)
            popup.toolTip=symbol == "mic" ? "Select Mac audio input independently without changing output" : "Select audio output independently without changing microphone"
        }
        activity.frame=NSRect(x:4,y:173,width:344,height:43);activity.font = .systemFont(ofSize:11);activity.textColor=MicStyle.muted;controls.addSubview(activity)
        MicStyle.label("Quick Alerts",in:controls,frame:NSRect(x:0,y:224,width:320,height:25),size:14,weight:.semibold)
        actions.append(MicStyle.button("Vibrate Once",in:controls,frame:NSRect(x:0,y:260,width:170,height:47),target:probe,action:#selector(Probe.vibrateAndReconnect),symbol:"waveform"))
        actions.append(MicStyle.button("Flash LEDs",in:controls,frame:NSRect(x:181,y:260,width:171,height:47),target:probe,action:#selector(Probe.blinkLights),symbol:"lightbulb"))
        MicStyle.label("Original settings are restored after the alert",in:controls,frame:NSRect(x:3,y:316,width:344,height:20),size:10,muted:true)
        noise.frame=NSRect(x:3,y:352,width:344,height:22);noise.font = .systemFont(ofSize:12);controls.addSubview(noise)
        for (button,y,action) in [(vibration,386.0,#selector(Probe.toggleVibration)),(leds,420.0,#selector(Probe.toggleLeds))] {
            button.frame=NSRect(x:2,y:y,width:347,height:25);button.target=probe;button.action=action;button.font = .systemFont(ofSize:12);controls.addSubview(button)
        }
        settingsNote.frame=NSRect(x:3,y:452,width:344,height:40);settingsNote.font = .systemFont(ofSize:10);settingsNote.textColor=MicStyle.muted;controls.addSubview(settingsNote)
        connectionButton=MicStyle.button("Connect Mic",in:controls,frame:NSRect(x:0,y:501,width:171,height:32),target:probe,action:#selector(Probe.toggleBluetooth),symbol:"link")
        MicStyle.button("Battery & Power…",in:controls,frame:NSRect(x:181,y:501,width:171,height:32),target:probe,action:#selector(Probe.showPowerDashboard),symbol:"battery.100")
    }
    func buildFiles() {
        MicStyle.label("Device Recordings",in:files,frame:NSRect(x:0,y:5,width:352,height:24),size:14,weight:.semibold)
        libraryStatus.frame=NSRect(x:1,y:37,width:350,height:42);libraryStatus.font = .systemFont(ofSize:11);libraryStatus.textColor=MicStyle.muted;files.addSubview(libraryStatus)
        MicStyle.label("Refresh and select a clip to export; original files remain intact.",in:files,frame:NSRect(x:1,y:84,width:350,height:20),size:10,muted:true)
    }
    func buildScreen() {
        MicStyle.label("E-Ink Wallpaper",in:screenPage,frame:NSRect(x:0,y:5,width:352,height:24),size:14,weight:.semibold)
        screenDevice.frame=NSRect(x:82,y:37,width:190,height:194);screenPage.addSubview(screenDevice)
        MicStyle.label("Last Verified Wallpaper · Local Cache",in:screenPage,frame:NSRect(x:1,y:241,width:352,height:24),size:11,muted:true)
        MicStyle.label("Automatically backed up before writing; can be restored anytime.",in:screenPage,frame:NSRect(x:1,y:276,width:352,height:24),size:11,muted:true)
        for (title,y,selector,symbol) in [("Wallpaper Library…",317.0,#selector(Probe.chooseWallpaperImage),"photo"),("Back Up Current Wallpaper",363.0,#selector(Probe.backupWallpaper),"square.and.arrow.down"),("Restore Wallpaper…",409.0,#selector(Probe.chooseWallpaperRestore),"arrow.uturn.backward")] {
            actions.append(MicStyle.button(title,in:screenPage,frame:NSRect(x:0,y:y,width:352,height:34),target:probe,action:selector,symbol:symbol))
        }
    }
    func buildOverview(){
        MicStyle.label("Current Status",in:overview,frame:NSRect(x:0,y:4,width:352,height:32),size:23,weight:.semibold)
        overviewDevice.frame=NSRect(x:0,y:49,width:80,height:84);overview.addSubview(overviewDevice)
        overviewStatus.frame=NSRect(x:92,y:50,width:259,height:100);overviewStatus.font = .systemFont(ofSize:11);overviewStatus.textColor=MicStyle.muted;overview.addSubview(overviewStatus)
        MicStyle.button("Device Details",in:overview,frame:NSRect(x:0,y:151,width:352,height:32),target:self,action:#selector(openDevice),symbol:"mic")
        overviewQuota.frame=NSRect(x:0,y:205,width:352,height:44);overviewQuota.bezelStyle = .rounded;overviewQuota.target=self;overviewQuota.action=#selector(openQuota);overview.addSubview(overviewQuota)
        MicStyle.label("Recent Actions",in:overview,frame:NSRect(x:2,y:278,width:350,height:22),size:11,muted:true)
        MicStyle.button("Device Recordings · Bluetooth / USB",in:overview,frame:NSRect(x:0,y:315,width:352,height:34),target:probe,action:#selector(Probe.showRecordingFiles),symbol:"folder")
        MicStyle.button("E-Ink Wallpaper",in:overview,frame:NSRect(x:0,y:365,width:352,height:34),target:self,action:#selector(openScreen),symbol:"photo")
    }
    func buildQuota(){
        MicStyle.label("Codex Quota",in:quotaPage,frame:NSRect(x:0,y:4,width:352,height:32),size:23,weight:.semibold)
        quotaDetail.frame=NSRect(x:2,y:58,width:348,height:262);quotaDetail.font = .systemFont(ofSize:14);quotaDetail.textColor=MicStyle.ink;quotaPage.addSubview(quotaDetail)
        MicStyle.button("Refresh Quota",in:quotaPage,frame:NSRect(x:0,y:332,width:352,height:34),target:self,action:#selector(refreshQuota),symbol:"arrow.clockwise")
        MicStyle.label("Shared account quota is separate from this project's token usage.",in:quotaPage,frame:NSRect(x:2,y:384,width:348,height:26),size:11,muted:true)
    }
    @objc func openDevice(){selectTab(1)}
    @objc func openQuota(){selectTab(3)}
    @objc func openScreen(){selectTab(4)}
    @objc func refreshQuota(){probe?.codexQuota.refresh(force:true)}
    func layout() {
        let height=root.bounds.height
        scroll.frame=NSRect(x:24,y:107,width:352,height:max(40,height-207))
        let contentHeight: CGFloat=selectedTab == 1 ? 725 : selectedTab == 2 ? 610 : selectedTab == 4 ? 472 : 470
        body.frame=NSRect(x:0,y:0,width:352,height:contentHeight)
        for page in [overview,controls,files,screenPage,quotaPage] {page.frame=body.bounds}
        progress.frame=NSRect(x:23,y:height-89,width:16,height:16)
        feedback.frame=NSRect(x:46,y:height-94,width:331,height:40)
        handoffButton.frame=NSRect(x:18,y:height-43,width:163,height:30)
        root.subviews.first(where:{$0.identifier?.rawValue == "sidebarMore"})?.frame=NSRect(x:248,y:height-43,width:134,height:30)
    }
    func position(followMouse: Bool) {
        let screens=NSScreen.screens
        let matching = followMouse ? screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) : screens.first(where:{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber) == screenID})
        guard let screen=matching ?? NSScreen.main ?? screens.first else{return}
        screenID=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        repositioning=true;window.setFrame(SidebarPresentation.frame(in:screen.visibleFrame),display:true);repositioning=false;layout()
    }
    func show() {position(followMouse:true);NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil);UserDefaults.standard.set(true,forKey:"sidebarWasVisible");updatePin()}
    @objc func hide() {window.orderOut(nil);UserDefaults.standard.set(false,forKey:"sidebarWasVisible")}
    func toggle(){if window.isVisible {hide()} else {show();if let probe=probe {update(probe:probe)}}}
    func windowDidResignKey(_ notification: Notification) {if !pinned,window.attachedSheet == nil {hide()}}
    func windowDidResize(_ notification: Notification) {layout()}
    func windowShouldClose(_ sender: NSWindow) -> Bool {hide();return false}
    @objc func togglePin(){UserDefaults.standard.set(pin.state == .on,forKey:"sidebarPinned");updatePin()}
    func updatePin(){pin.state=pinned ? .on : .off;window.hidesOnDeactivate = !pinned;pin.toolTip=pinned ? "Pinned: stays visible across app switches; hide with Esc or shortcut" : "Unpinned: closes when clicking outside"}
    @objc func tabChanged(){selectTab(tabs.selectedSegment)}
    func selectTab(_ value: Int) {
        selectedTab=value;tabs.selectedSegment=value<4 ? value : -1
        overview.isHidden=value != 0;controls.isHidden=value != 1;files.isHidden=value != 2;quotaPage.isHidden=value != 3;screenPage.isHidden=value != 4
        if value == 2,let probe=probe {
            if probe.recordingFilesWindow == nil {probe.recordingFilesWindow=RecordingFilesWindow(probe:probe)}
            if let recorder=probe.recordingFilesWindow,recorder.embeddedView == nil {
                let content=recorder.embeddedContent();content.frame=NSRect(x:0,y:113,width:352,height:487);files.addSubview(content)
            }
        }
        layout();scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)
    }
    @objc func showSettings(_ sender: NSButton) {
        let menu=NSMenu();menu.autoenablesItems=false
        let shortcut=NSMenuItem(title:"Panel Shortcut",action:nil,keyEquivalent:"");let choices=NSMenu()
        for (index,label) in PanelShortcut.labels.enumerated() {
            let item=choices.addItem(withTitle:label,action:#selector(selectShortcut(_:)),keyEquivalent:"");item.tag=index;item.target=self;item.state=probe?.panelShortcut?.selection == index ? .on : .off
        }
        shortcut.submenu=choices;menu.addItem(shortcut)
        if let error=probe?.panelShortcut?.error {let item=NSMenuItem(title:error,action:nil,keyEquivalent:"");item.isEnabled=false;menu.addItem(item)}
        menu.addItem(.separator())
        if let dock=probe?.edgeDock {
            let enabled=menu.addItem(withTitle:"Edge Dock",action:#selector(EdgeDock.toggleEnabled),keyEquivalent:"");enabled.target=dock;enabled.state=dock.enabled ? .on : .off
            let compact=menu.addItem(withTitle:"Compact Edge Dock",action:#selector(EdgeDock.toggleCompact),keyEquivalent:"");compact.target=dock;compact.state=dock.compact ? .on : .off;compact.isEnabled=dock.enabled
            let always=menu.addItem(withTitle:"Keep Edge Dock Expanded",action:#selector(EdgeDock.toggleAlways),keyEquivalent:"");always.target=dock;always.state=dock.always ? .on : .off;always.isEnabled=dock.enabled
        }
        let diagnostic=menu.addItem(withTitle:"Bluetooth Diagnostics…",action:#selector(Probe.showDiagnostic),keyEquivalent:"");diagnostic.target=probe
        let advanced=menu.addItem(withTitle:"All Settings…",action:#selector(showAdvanced(_:)),keyEquivalent:"");advanced.target=self
        let version=NSMenuItem(title:"Mic Pro "+AppVersion.version,action:nil,keyEquivalent:"");version.isEnabled=false;menu.addItem(version)
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height),in:sender)
    }
    @objc func showAdvanced(_ sender: NSMenuItem){probe?.showMoreMenu(handoffButton)}
    @objc func selectShortcut(_ sender: NSMenuItem){probe?.panelShortcut?.select(sender.tag);if let probe=probe {update(probe:probe)}}
    func update(probe: Probe) {
        guard window.isVisible else{return}
        let connected=SystemBattery.device()?.isConnected() == true,busy=probe.deviceTransactionBusy,usb=probe.connectedUSBVolumes().first
        let text=probe.powerStrings()
        connection.stringValue=probe.handoffSuppressed ? probe.handoffDescription : usb.map{"USB · "+$0.root.lastPathComponent+(connected ? " · Audio Connected" : " · Audio Disconnected")} ?? (connected ? "Bluetooth Connected · \(DeviceConfig.serialSuffix)" : "Disconnected · \(DeviceConfig.serialSuffix)")
        connection.textColor=connected || usb != nil ? MicStyle.green : MicStyle.muted
        battery.stringValue=probe.batteryLevel.map{"\($0)%"} ?? "—"
        charging.stringValue=probe.chargingLabel;charging.textColor=probe.currentBatteryPower?.info.powerType == 1 ? MicStyle.green : MicStyle.muted;charging.toolTip=probe.chargingTooltip
        batteryNote.stringValue=probe.batteryIsCached ? "Cached · Waiting for update" : probe.batteryLevel == nil ? "Battery unavailable" : "Reported by macOS / device"
        activity.stringValue=text.activity.replacingOccurrences(of:"Mac Input: No active capture detected",with:"No app currently capturing audio")
        recording.stringValue=text.recording
        libraryStatus.stringValue=usb == nil ? "Bluetooth recordings · Connect USB to browse WAV" : "USB volume connected · OGG / WAV"
        let path=UserDefaults.standard.string(forKey:"lastVerifiedWallpaperPNG")
        if previewPath != path {previewPath=path;let image=path.flatMap{NSImage(contentsOfFile:$0)};device.preview=image;screenDevice.preview=image}
        overviewDevice.preview=device.preview
        overviewStatus.stringValue=(probe.batteryLevel.map{"Battery \($0)%"} ?? "Battery unavailable")+" · "+probe.chargingLabel+" · "+connection.stringValue+"\n"+text.activity+"\n"+text.recording
        overviewQuota.title="Codex · "+(probe.codexQuota.snapshot?.windows.first?.label ?? "Account")+" · "+probe.codexQuota.summary+" left"
        quotaDetail.stringValue=probe.codexQuota.detail
        for view in [device,screenDevice,overviewDevice] {view.connected=connected;view.recording=probe.currentRecording == true;view.needsDisplay=true}
        for button in actions {button.isEnabled = !busy && (button.action == #selector(Probe.chooseWallpaperImage) || (probe.primaryControlAvailable && probe.peripheral == nil))}
        connectionButton.title=connected ? "Disconnect Mic" : "Connect Mic";connectionButton.isEnabled = !busy && !probe.handoffSuppressed && SystemBattery.device() != nil
        handoffButton.title=probe.handoffSuppressed ? "Return to Mac" : "Send to Phone";handoffButton.isEnabled = !busy && SystemBattery.device() != nil
        let fresh=probe.currentRecording != nil
        let more=probe.authorized ? probe.moreSettings : (fresh ? probe.latestMore : nil)
        for (button,offset) in [(vibration,9),(leds,10)] {button.state=more.flatMap{$0.count>offset ? ($0[offset]==1 ? NSControl.StateValue.on : .off) : nil} ?? .mixed;button.isEnabled = !busy && !probe.handoffSuppressed && probe.authorized && probe.peripheral?.state == .connected && probe.moreSettings != nil}
        settingsNote.stringValue=vibration.isEnabled ? "Authorized settings channel is writable" : "Settings toggles unavailable; vibration and LED alerts still work."
        if fresh,let common=probe.latestCommon,common.count>3 {noise.stringValue="Noise Reduction: "+([0:"Off",1:"Low",2:"Strong"][Int(common[3])] ?? "Value \(common[3])")+" · Latest"} else {noise.stringValue="Noise Reduction: Waiting for device state"}
        if busy {progress.startAnimation(nil)} else {progress.stopAnimation(nil)}
        feedback.stringValue=probe.panelShortcut?.error ?? probe.recordingTransferSnapshot()?["phase"] as? String ?? (busy ? "Device operation in progress, please wait…" : probe.lastActionSummary ?? "\(probe.panelShortcut?.label ?? "⌃⌥M") to open · Esc to hide")
        MicStyle.configureRoutes([input,output]);input.isEnabled = !busy;output.isEnabled = !busy
    }
}
extension Probe {
    @objc func toggleControlPanel() {
        if controlPanel == nil {controlPanel=ControlPanel(probe:self)}
        menuPopover?.close();controlPanel?.toggle()
    }
    @objc func showControlPanel() {
        if controlPanel == nil { controlPanel = ControlPanel(probe:self) }
        menuPopover?.close();controlPanel?.show();controlPanel?.update(probe:self)
    }
    @objc func selectPanelAudio(_ popup: NSPopUpButton) {
        guard let uid = popup.selectedItem?.representedObject as? String else { return }
        do { try AudioRouting.select(uid:uid,direction:popup.tag == 0 ? .input : .output);lastActionSummary = "Switched " + (popup.tag == 0 ? "input" : "output") + " to " + (popup.titleOfSelectedItem ?? "") }
        catch { lastActionSummary = "Audio selection failed: " + error.localizedDescription }
        controlPanel?.update(probe:self);menuPopover?.update(probe:self);edgeDock?.refresh()
    }
    @objc func chooseWallpaperImage() {
        if controlPanel == nil { controlPanel=ControlPanel(probe:self) }
        if controlPanel?.wallpaperLibrary == nil { controlPanel?.wallpaperLibrary=WallpaperLibraryWindow(probe:self) }
        controlPanel?.wallpaperLibrary?.show()
    }
    @objc func chooseWallpaperRestore() {
        let picker = NSOpenPanel();picker.canChooseDirectories = true;picker.canChooseFiles = false;picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath:projectRoot+"/backups");picker.message = "Choose a wallpaper backup folder to restore."
        guard picker.runModal() == .OK,let url = picker.url else { return }
        startWallpaperUpload(id:UUID().uuidString,action:"wallpaper-restore",image:nil,backup:url.path)
    }
}

extension Probe {
    func handleUIResult(id: String,payload: [String:Any]) {
        let ok = payload["ok"] as? Bool == true
        if let action = payload["action"] as? String {
            let names = ["vibrate":"Vibration alert","blink":"LED alert","wallpaper-backup":"Wallpaper backup","wallpaper-upload":"Wallpaper upload","wallpaper-restore":"Wallpaper restore"]
            if let name = names[action] { lastActionSummary = ok ? name + " complete · Verified by device" : name + " failed: " + (payload["error"] as? String ?? "See diagnostic log") }
        } else if let error = payload["error"] as? String { lastActionSummary = "Operation incomplete: " + error }
        guard let workflow = screenUI,workflow.id == id else { return }
        if let backup = workflow.acceptBackup(payload) {
            DispatchQueue.main.async { [weak self] in self?.startWallpaperUpload(id:workflow.id,action:"wallpaper-upload",image:workflow.image,backup:backup) }
        } else { screenUI = nil }
    }
}
