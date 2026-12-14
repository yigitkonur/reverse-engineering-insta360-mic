import AppKit
import SwiftUI

/// Compact AppKit circular device silhouette kept for optional EdgeDock.swift.
final class MicDeviceView: NSView {
    var connected = false
    var recording = false
    var preview: NSImage?
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        let scale = min(bounds.width / 248, bounds.height / 254)
        let transform = NSAffineTransform(); transform.scale(by: scale); transform.concat()
        let shell = NSBezierPath(ovalIn: NSRect(x: 22, y: 32, width: 204, height: 204))
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        NSGraphicsContext.saveGraphicsState(); shadow.set(); NSColor(calibratedWhite: 0.32, alpha: 1).setFill(); shell.fill(); NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(calibratedWhite: 0.48, alpha: 1), ending: NSColor(calibratedWhite: 0.24, alpha: 1))?.draw(in: shell, angle: 280)
        NSColor(calibratedWhite: 0.10, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: 34, y: 44, width: 180, height: 180)).fill()
        let screen = NSBezierPath(ovalIn: NSRect(x: 39, y: 49, width: 170, height: 170))
        NSGraphicsContext.saveGraphicsState(); screen.addClip()
        NSColor(calibratedWhite: 0.65, alpha: 1).setFill(); screen.fill()
        preview?.draw(in: NSRect(x: 39, y: 71.67, width: 170, height: 147.33), from: NSRect(x: 0, y: 32, width: 240, height: 208), operation: .sourceOver, fraction: 1)
        let band = NSBezierPath()
        band.move(to: NSPoint(x: 45, y: 91))
        band.curve(to: NSPoint(x: 87, y: 85), controlPoint1: NSPoint(x: 61, y: 72), controlPoint2: NSPoint(x: 72, y: 98))
        band.curve(to: NSPoint(x: 163, y: 85), controlPoint1: NSPoint(x: 112, y: 72), controlPoint2: NSPoint(x: 143, y: 72))
        band.curve(to: NSPoint(x: 205, y: 91), controlPoint1: NSPoint(x: 178, y: 98), controlPoint2: NSPoint(x: 190, y: 72))
        band.line(to: NSPoint(x: 220, y: 40)); band.line(to: NSPoint(x: 28, y: 40)); band.close()
        NSColor(calibratedWhite: 0.07, alpha: 1).setFill(); band.fill()
        NSColor(calibratedWhite: 0.62, alpha: 1).setStroke()
        let power = NSBezierPath(); power.appendArc(withCenter: NSPoint(x: 90, y: 68), radius: 7, startAngle: 125, endAngle: 415, clockwise: false); power.lineWidth = 2; power.stroke()
        let stem = NSBezierPath(); stem.move(to: NSPoint(x: 90, y: 68)); stem.line(to: NSPoint(x: 90, y: 79)); stem.lineWidth = 2; stem.stroke()
        for radius in [CGFloat(7), CGFloat(4.5)] {
            let rec = NSBezierPath(ovalIn: NSRect(x: 158 - radius, y: 68 - radius, width: radius * 2, height: radius * 2))
            rec.lineWidth = 1.5; rec.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

extension Probe {
    @objc func toggleControlPanel() {
        Task { @MainActor in
            if studioWindowVisible, let win = NSApp.windows.first(where: { $0.title == "Mic Pro Studio" && $0.isVisible }) {
                win.close()
            } else {
                studioStore.requestOpenStudio(section: nil)
            }
        }
    }

    @objc func showControlPanel() {
        Task { @MainActor in
            studioStore.requestOpenStudio(section: nil)
        }
    }

    @objc func selectPanelAudio(_ popup: NSPopUpButton) {
        guard let uid = popup.selectedItem?.representedObject as? String else { return }
        do {
            try AudioRouting.select(uid: uid, direction: popup.tag == 0 ? .input : .output)
            lastActionSummary = "Switched " + (popup.tag == 0 ? "input" : "output") + " to " + (popup.titleOfSelectedItem ?? "")
        } catch {
            lastActionSummary = "Audio selection failed: " + error.localizedDescription
        }
        Task { @MainActor in
            studioStore.syncFromProbe()
        }
        edgeDock?.refresh()
    }

    @objc func chooseWallpaperImage() {
        Task { @MainActor in
            studioStore.requestOpenStudio(section: .eink)
        }
    }

    @objc func chooseWallpaperRestore() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: projectRoot + "/backups")
        picker.message = "Choose a wallpaper backup folder to restore."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        startWallpaperUpload(id: UUID().uuidString, action: "wallpaper-restore", image: nil, backup: url.path)
    }
}

extension Probe {
    func handleUIResult(id: String, payload: [String: Any]) {
        let ok = payload["ok"] as? Bool == true
        if let action = payload["action"] as? String {
            let names = [
                "vibrate": "Vibration cue",
                "blink": "Status lights",
                "wallpaper-backup": "E-Ink backup",
                "wallpaper-upload": "E-Ink upload",
                "wallpaper-restore": "E-Ink restore",
            ]
            if let name = names[action] {
                lastActionSummary = ok ? name + " complete" : name + " failed"
            }
        } else if let error = payload["error"] as? String {
            lastActionSummary = "Operation incomplete: " + error
        }
        Task { @MainActor in
            studioStore.receiveAgentPayload(id: id, payload: payload)
            studioStore.syncFromProbe()
        }
        guard let workflow = screenUI, workflow.id == id else { return }
        if let backup = workflow.acceptBackup(payload) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.studioStore.einkStatusMessage = "Uploading to Mic Pro…"
                self.studioStore.setToolbarStatus("Uploading E-Ink display…")
                self.startWallpaperUpload(id: workflow.id, action: "wallpaper-upload", image: workflow.image, backup: backup)
            }
        } else {
            screenUI = nil
        }
    }
}
