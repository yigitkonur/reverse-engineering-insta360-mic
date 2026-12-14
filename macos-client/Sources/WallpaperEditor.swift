import AppKit
import UniformTypeIdentifiers

final class WallpaperPreview: NSView {
    var image: NSImage?
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite:0.63,alpha:1).setFill();bounds.fill()
        image?.draw(in:bounds,from:NSRect(x:0,y:32,width:240,height:208),operation:.sourceOver,fraction:1)
    }
}
final class WallpaperEditor: NSObject {
    let window: NSWindow
    weak var probe: Probe?
    let preview=WallpaperPreview(frame:NSRect(x:35,y:234,width:270,height:234))
    let fit=NSPopUpButton();let background=NSPopUpButton();let preset=NSPopUpButton()
    let dither=NSButton(checkboxWithTitle:"Dither: Preserve gradient detail",target:nil,action:nil)
    let saturation=NSSlider(value:1,minValue:0,maxValue:2,target:nil,action:nil)
    let x=NSSlider(value:0,minValue:-1,maxValue:1,target:nil,action:nil)
    let y=NSSlider(value:0,minValue:-1,maxValue:1,target:nil,action:nil)
    let status=NSTextField(wrappingLabelWithString:"")
    var source: NSImage?
    var rendered: Data?
    var sourceName=""
    init(probe: Probe) {
        self.probe=probe;window=NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:520),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        super.init();window.title="Mic Pro · Wallpaper Preview";window.isReleasedWhenClosed=false;window.appearance=nil;window.backgroundColor=MicStyle.paper
        let root=window.contentView!;root.addSubview(preview)
        MicStyle.label("Screen Artwork",in:root,frame:NSRect(x:30,y:472,width:240,height:28),size:20,weight:.semibold)
        MicStyle.label("Renders at 240×208 · Matches upload",in:root,frame:NSRect(x:30,y:187,width:310,height:22),size:11,muted:true)
        MicStyle.button("Choose PNG / JPEG…",in:root,frame:NSRect(x:340,y:450,width:300,height:34),target:self,action:#selector(choose))
        preset.frame=NSRect(x:343,y:409,width:293,height:28);preset.addItems(withTitles:["Choose Preset…","Focus","Break","Done"]);preset.target=self;preset.action=#selector(choosePreset);root.addSubview(preset)
        fit.frame=NSRect(x:415,y:365,width:220,height:27);fit.addItems(withTitles:["Fit (Keep Edges)","Fill (Crop Edges)"])
        background.frame=NSRect(x:415,y:324,width:220,height:27);background.addItems(withTitles:["Black","Gray","Yellow","Red","Blue","Green"]);background.selectItem(at:1)
        for (title,v,frame) in [("Fit",fit,NSRect(x:342,y:369,width:65,height:20)),("Backdrop",background,NSRect(x:342,y:328,width:65,height:20))] {MicStyle.label(title,in:root,frame:frame,size:12,muted:true);v.target=self;v.action=#selector(updatePreview);root.addSubview(v)}
        dither.frame=NSRect(x:343,y:279,width:300,height:27);dither.target=self;dither.action=#selector(updatePreview);root.addSubview(dither)
        for (title,slider,yy) in [("Saturation",saturation,240.0),("Horiz. Crop",x,202.0),("Vert. Crop",y,164.0)] {MicStyle.label(title,in:root,frame:NSRect(x:343,y:yy,width:80,height:23),size:12,muted:true);slider.frame=NSRect(x:423,y:yy,width:210,height:25);slider.target=self;slider.action=#selector(updatePreview);root.addSubview(slider)}
        status.frame=NSRect(x:30,y:83,width:610,height:64);status.font = .systemFont(ofSize:12);status.textColor=MicStyle.muted;root.addSubview(status)
        MicStyle.button("Backup & Upload",in:root,frame:NSRect(x:495,y:24,width:146,height:34),target:self,action:#selector(upload),primary:true)
        MicStyle.button("Close",in:root,frame:NSRect(x:338,y:24,width:146,height:34),target:self,action:#selector(close))
        x.isEnabled=false;y.isEnabled=false
        window.center();status.stringValue="Choose an image or preset. Previews are processed locally; clicking Backup & Upload connects to the device and runs a full backup first."
    }
    func useImage(_ image:NSImage,name:String){source=image;sourceName=name;fit.selectItem(at:0);dither.state = .off;saturation.doubleValue=1;x.doubleValue=0;y.doubleValue=0;updatePreview()}
    func show(){window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    @objc func close(){window.close()}
    @objc func choose(){
        let picker=NSOpenPanel();picker.allowedContentTypes=[.png,.jpeg];picker.allowsMultipleSelection=false
        guard picker.runModal() == .OK,let url=picker.url else{return}
        do {source=try loadWallpaperSource(url);sourceName=url.lastPathComponent;x.doubleValue=0;y.doubleValue=0;updatePreview()}
        catch {status.stringValue="Unable to read image. Please choose a PNG or JPEG under 20 MB. Previous preview kept."}
    }
    @objc func choosePreset(){
        guard preset.indexOfSelectedItem>0 else{return}
        let text=preset.titleOfSelectedItem ?? "Focus";sourceName="Preset: "+text
        let image=NSImage(size:NSSize(width:240,height:208));image.lockFocus()
        NSColor(calibratedWhite:0.63,alpha:1).setFill();NSRect(x:0,y:0,width:240,height:208).fill()
        NSColor(calibratedRed:50.0/255,green:100.0/255,blue:70.0/255,alpha:1).setFill();NSRect(x:40,y:36,width:160,height:4).fill();NSRect(x:40,y:168,width:160,height:4).fill()
        (text as NSString).draw(in:NSRect(x:53,y:76,width:170,height:54),withAttributes:[.font:NSFont.systemFont(ofSize:40,weight:.medium),.foregroundColor:NSColor(calibratedWhite:30.0/255,alpha:1)])
        image.unlockFocus();source=image;x.doubleValue=0;y.doubleValue=0;updatePreview()
    }
    @objc func updatePreview(){
        guard let source=source else{return}
        do {
            let options=WallpaperRenderOptions(fit:fit.indexOfSelectedItem==1 ? .cover : .contain,background:background.indexOfSelectedItem,dither:dither.state == .on,saturation:saturation.doubleValue,x:x.doubleValue,y:y.doubleValue)
            rendered=try renderedWallpaper(image:source,options:options);preview.image=rendered.flatMap{NSImage(data:$0)};preview.needsDisplay=true
            x.isEnabled=options.fit == .cover;y.isEnabled=options.fit == .cover
            status.stringValue=sourceName+" · 6-Color E-Ink Preview\nFit preserves aspect ratio; Fill allows panning crop. Preview stays local—upload creates a backup to restore the original."
        } catch {rendered=nil;preview.image=nil;preview.needsDisplay=true;status.stringValue="Preview generation failed; device was neither connected nor modified."}
    }
    @objc func upload(){
        guard let probe=probe else{return}
        guard !probe.deviceTransactionBusy,!probe.handoffSuppressed,probe.primaryControlAvailable else {status.stringValue="Reconnect to your Mac and wait for the current operation to finish; you can still edit the preview.";return}
        guard let data=rendered else {status.stringValue="Choose an image or preset first.";return}
        do {
            let folder=URL(fileURLWithPath:projectRoot+"/logs/wallpaper-previews");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let path=folder.appendingPathComponent(UUID().uuidString+".png");try data.write(to:path,options:.atomic);try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
            let id=UUID().uuidString;probe.screenUI=ScreenUIWorkflow(id:id,image:path.path);probe.startWallpaperBackup(id:id)
            status.stringValue="Backing up current wallpaper; this preview will upload only after backup succeeds.";window.close();probe.showControlPanel()
        } catch {status.stringValue="Could not save preview; device was neither connected nor modified."}
    }
}
