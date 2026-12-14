import AppKit
import UniformTypeIdentifiers

private final class WallpaperLibraryCanvas: MicSurface {
    override var isFlipped: Bool {true}
}
final class WallpaperLibraryWindow: NSObject, NSSearchFieldDelegate {
    let window: NSWindow
    let store: WallpaperLibrary
    weak var probe: Probe?
    private let search=NSSearchField(),origin=NSPopUpButton(),style=NSPopUpButton(),state=NSPopUpButton(),topic=NSPopUpButton()
    private let favorites=NSButton(checkboxWithTitle:"Favorites Only",target:nil,action:nil)
    private let count=NSTextField(labelWithString:""),status=NSTextField(wrappingLabelWithString:"")
    private let grid=WallpaperLibraryCanvas(),detail=WallpaperLibraryCanvas(),preview=NSImageView()
    private let name=NSTextField(),styles=NSTextField(),states=NSTextField(),topics=NSTextField()
    private let provenance=NSTextField(wrappingLabelWithString:"")
    private var save: NSButton!,favorite: NSButton!,use: NSButton!
    private var selectedID: String?
    init(probe: Probe){
        self.probe=probe;store=WallpaperLibrary(root:URL(fileURLWithPath:projectRoot));window=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:680),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        super.init();window.title="Mic Pro · Wallpaper Library";window.isReleasedWhenClosed=false;window.appearance=nil;window.backgroundColor=MicStyle.paper
        let root=WallpaperLibraryCanvas(frame:NSRect(x:0,y:0,width:1000,height:680));window.contentView=root
        MicStyle.label("Wallpaper Library",in:root,frame:NSRect(x:22,y:19,width:180,height:30),size:21,weight:.semibold)
        search.frame=NSRect(x:214,y:20,width:380,height:30);search.placeholderString="Search name, style, state, or topic";search.delegate=self;root.addSubview(search)
        count.frame=NSRect(x:605,y:25,width:135,height:20);count.font = .systemFont(ofSize:11);count.textColor=MicStyle.muted;root.addSubview(count)
        MicStyle.button("Import Custom…",in:root,frame:NSRect(x:765,y:18,width:210,height:34),target:self,action:#selector(importFiles),symbol:"plus")
        origin.addItems(withTitles:["All Sources","Official Reference","Original Design","Custom"])
        for (title,popup,y) in [("Source",origin,87.0),("Style",style,166.0),("State",state,245.0),("Topic",topic,324.0)]{
            MicStyle.label(title,in:root,frame:NSRect(x:22,y:y,width:172,height:20),size:11,muted:true);popup.frame=NSRect(x:18,y:y+26,width:178,height:30);popup.font = .systemFont(ofSize:11);popup.target=self;popup.action=#selector(filterChanged);popup.setAccessibilityLabel("Asset "+title);root.addSubview(popup)
        }
        favorites.frame=NSRect(x:22,y:416,width:174,height:25);favorites.target=self;favorites.action=#selector(filterChanged);root.addSubview(favorites)
        MicStyle.button("Clear Filters",in:root,frame:NSRect(x:18,y:460,width:178,height:29),target:self,action:#selector(clearFilters))
        MicStyle.label("Imported images are copied\nand saved locally; favorites\nand tags persist on relaunch.\n\nSelecting opens Preview\nonly and will not upload.",in:root,frame:NSRect(x:22,y:517,width:174,height:111),size:11,muted:true)
        let scroll=NSScrollView(frame:NSRect(x:214,y:74,width:526,height:552));scroll.hasVerticalScroller=true;scroll.drawsBackground=false;scroll.documentView=grid;root.addSubview(scroll)
        detail.frame=NSRect(x:761,y:74,width:219,height:552);detail.layer?.cornerRadius=14;detail.layer?.borderWidth=1;root.addSubview(detail)
        preview.frame=NSRect(x:20,y:12,width:179,height:159);preview.imageScaling = .scaleProportionallyUpOrDown;detail.addSubview(preview)
        provenance.frame=NSRect(x:16,y:178,width:190,height:50);provenance.font = .systemFont(ofSize:10);provenance.textColor=MicStyle.muted;detail.addSubview(provenance)
        for (label,field,y) in [("Name",name,231.0),("Style Tags",styles,292.0),("State Tags",states,353.0),("Topic Tags",topics,414.0)] {
            MicStyle.label(label,in:detail,frame:NSRect(x:17,y:y,width:187,height:18),size:10,muted:true);field.frame=NSRect(x:16,y:y+21,width:187,height:26);field.font = .systemFont(ofSize:11);field.setAccessibilityLabel("Wallpaper "+label);detail.addSubview(field)
        }
        save=MicStyle.button("Save Tags",in:detail,frame:NSRect(x:13,y:477,width:103,height:29),target:self,action:#selector(saveTags));favorite=MicStyle.button("Star",in:detail,frame:NSRect(x:118,y:477,width:88,height:29),target:self,action:#selector(toggleFavorite),symbol:"star")
        use=MicStyle.button("Select & Preview",in:detail,frame:NSRect(x:12,y:513,width:195,height:30),target:self,action:#selector(useSelected),primary:true)
        status.frame=NSRect(x:214,y:635,width:765,height:35);status.font = .systemFont(ofSize:11);status.textColor=MicStyle.muted;root.addSubview(status)
        window.center();updateMenus();refresh();status.stringValue=store.storageError ?? "Official images are screenshot references; original designs and custom images are saved separately. Separate tags with commas."
    }
    func show(){refresh();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    private func setMenu(_ popup:NSPopUpButton,values:[String],title:String){let selection=popup.titleOfSelectedItem;popup.removeAllItems();popup.addItems(withTitles:[title]+values);if let selection=selection,popup.itemTitles.contains(selection){popup.selectItem(withTitle:selection)}}
    private func updateMenus(){setMenu(style,values:store.values(\.styles),title:"All Styles");setMenu(state,values:store.values(\.states),title:"All States");setMenu(topic,values:store.values(\.topics),title:"All Topics")}
    private func filter()->WallpaperFilter {WallpaperFilter(query:search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),origin:origin.indexOfSelectedItem>0 ? ["","official","design","custom"][origin.indexOfSelectedItem] : "",style:style.indexOfSelectedItem>0 ? style.titleOfSelectedItem ?? "" : "",state:state.indexOfSelectedItem>0 ? state.titleOfSelectedItem ?? "" : "",topic:topic.indexOfSelectedItem>0 ? topic.titleOfSelectedItem ?? "" : "",favorites:favorites.state == .on)}
    @objc private func filterChanged(){refresh()}
    func controlTextDidChange(_ obj: Notification){refresh()}
    @objc private func clearFilters(){search.stringValue="";for p in [origin,style,state,topic]{p.selectItem(at:0)};favorites.state = .off;refresh()}
    private func refresh(){
        let visible=store.filtered(filter());count.stringValue="\(visible.count) / \(store.assets.count) items";grid.subviews.forEach{$0.removeFromSuperview()};grid.frame=NSRect(x:0,y:0,width:510,height:max(552,CGFloat((visible.count+3)/4)*169))
        for (i,asset) in visible.enumerated(){
            let cell=WallpaperLibraryCanvas(frame:NSRect(x:CGFloat(i%4)*127,y:CGFloat(i/4)*169,width:118,height:157));cell.layer?.cornerRadius=10;cell.layer?.borderWidth=asset.id==selectedID ? 2 : 1;if asset.id==selectedID {cell.layer?.borderColor=MicStyle.green.cgColor};grid.addSubview(cell);if asset.id==selectedID{cell.layer?.borderColor=MicStyle.green.cgColor}
            let image=NSImageView(frame:NSRect(x:9,y:9,width:100,height:100));image.image=store.image(for:asset);image.imageScaling = .scaleProportionallyUpOrDown;cell.addSubview(image)
            let title=MicStyle.label((asset.favorite ? "★ " : "")+asset.title,in:cell,frame:NSRect(x:9,y:116,width:100,height:19),size:10);title.lineBreakMode = .byTruncatingTail
            MicStyle.label(asset.origin=="official" ? "Screenshot Crop" : asset.originLabel,in:cell,frame:NSRect(x:9,y:136,width:100,height:15),size:9,muted:true)
            let button=NSButton(title:asset.title,target:self,action:#selector(selectAsset(_:)));button.frame=cell.bounds;button.isTransparent=true;button.identifier=NSUserInterfaceItemIdentifier(asset.id);button.setAccessibilityLabel("Select wallpaper: "+asset.title);cell.addSubview(button)
        }
        if visible.isEmpty{MicStyle.label("No matching wallpapers. Try clearing filters or importing images.",in:grid,frame:NSRect(x:15,y:40,width:475,height:35),size:12,muted:true)}
        if let id=selectedID,!visible.contains(where:{$0.id==id}){selectedID=nil};updateDetail()
    }
    private var selected: WallpaperAsset? {store.assets.first(where:{$0.id==selectedID})}
    private func updateDetail(){
        guard let asset=selected else{preview.image=nil;provenance.stringValue="Select a wallpaper\nto view its source, tags, and open Preview.";for field in [name,styles,states,topics]{field.stringValue="";field.isEnabled=false};save.isEnabled=false;favorite.isEnabled=false;use.isEnabled=false;return}
        preview.image=store.image(for:asset);provenance.stringValue=asset.originLabel+"\n"+(asset.origin=="official" ? "Screenshot crop only; not an official wallpaper file" : asset.origin=="custom" ? "Copied and saved to local library" : "Four-state design · Not uploaded")
        name.stringValue=asset.title;styles.stringValue=asset.styles.joined(separator:", ");states.stringValue=asset.states.joined(separator:", ");topics.stringValue=asset.topics.joined(separator:", ");for field in [name,styles,states,topics]{field.isEnabled=store.storageError==nil};save.isEnabled=store.storageError==nil;favorite.isEnabled=save.isEnabled;favorite.title=asset.favorite ? "Unstar" : "Star";use.isEnabled=preview.image != nil
    }
    @objc private func selectAsset(_ sender:NSButton){selectedID=sender.identifier?.rawValue;refresh()}
    private func tags(_ field:NSTextField)->[String]{var result=[String]();for part in field.stringValue.components(separatedBy:","){let tag=part.trimmingCharacters(in:.whitespacesAndNewlines);if !tag.isEmpty,!result.contains(tag){result.append(tag)}};return result}
    @objc private func saveTags(){guard let asset=selected else{return};do{try store.edit(id:asset.id,title:name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),styles:tags(styles),states:tags(states),topics:tags(topics),favorite:asset.favorite);updateMenus();refresh();status.stringValue="Name and tags saved; changes persist on relaunch."}catch{status.stringValue="Could not save: check the name or library folder; original index preserved."}}
    @objc private func toggleFavorite(){guard let asset=selected else{return};do{try store.edit(id:asset.id,title:asset.title,styles:asset.styles,states:asset.states,topics:asset.topics,favorite:!asset.favorite);refresh();status.stringValue="Favorite state saved."}catch{status.stringValue="Failed to save favorite state; original index preserved."}}
    @objc private func importFiles(){
        let picker=NSOpenPanel();picker.allowedContentTypes=[.png,.jpeg];picker.allowsMultipleSelection=true;picker.message="Copy images into your library; nothing is uploaded to Mic Pro."
        guard picker.runModal() == .OK else{return};var failures=0,loaded=0
        for url in picker.urls {do{selectedID=try store.importImage(url).id;loaded+=1}catch{failures+=1}}
        clearFilters();updateMenus();refresh();status.stringValue="Imported \(loaded) image(s), \(failures) failed; duplicates are skipped automatically. Edit tags, then preview when ready."
    }
    @objc private func useSelected(){guard let asset=selected,let image=store.image(for:asset),let probe=probe else{return};if probe.controlPanel?.wallpaperEditor==nil{probe.controlPanel?.wallpaperEditor=WallpaperEditor(probe:probe)};probe.controlPanel?.wallpaperEditor?.useImage(image,name:asset.title);probe.controlPanel?.wallpaperEditor?.show()}
}
