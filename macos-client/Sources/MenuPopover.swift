import AppKit
import SwiftUI

@MainActor
final class MenuPopover {
    let popover = NSPopover()
    weak var probe: Probe?
    let store: MicProStore

    init(probe: Probe) {
        self.probe = probe
        self.store = probe.ensureStudioControlPanel().store
        let rootView = MicProMenuPopoverView(
            store: self.store,
            onOpenStudio: { [weak self] section in
                self?.close()
                guard let probe = self?.probe else { return }
                let panel = probe.ensureStudioControlPanel()
                if let section { panel.selectSection(section) }
                panel.show()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = hosting
    }

    func update(probe: Probe) {
        guard popover.isShown else { return }
        store.syncFromProbe()
    }

    func close() {
        popover.performClose(nil)
    }
}

extension Probe {
    @MainActor @objc func toggleMenuPopover() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            if let btn = statusItem.button { showMoreMenu(btn) }
            return
        }
        if menuPopover == nil { menuPopover = MenuPopover(probe: self) }
        guard let button = statusItem.button, let panel = menuPopover else { return }
        if panel.popover.isShown {
            panel.close()
            return
        }
        refreshPowerStatus()
        panel.store.syncFromProbe()
        panel.popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @MainActor @objc func showMoreMenu(_ sender: NSButton) {
        menuPopover?.close()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        buildCompactMenu(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }
}
