import AppKit
import CoreImage
import Foundation

/// Offline crisp 6-color E-Ink template & QR code generators (zero API required).
enum WallpaperTemplates {
    struct BadgePreset: Identifiable, Hashable {
        let id: String
        let title: String
        let headline: String
        let subline: String
        let bgIndex: Int
        let accentIndex: Int
        let textIndex: Int
        let symbol: String
    }

    static let presets: [BadgePreset] = [
        BadgePreset(id: "on_air", title: "ON AIR", headline: "ON AIR", subline: "LIVE MIC", bgIndex: 3, accentIndex: 1, textIndex: 1, symbol: "dot.radiowaves.left.and.right"),
        BadgePreset(id: "meeting", title: "IN A MEETING", headline: "MEETING", subline: "DO NOT DISTURB", bgIndex: 4, accentIndex: 2, textIndex: 1, symbol: "video.fill"),
        BadgePreset(id: "recording", title: "RECORDING", headline: "REC ●", subline: "32-BIT FLOAT", bgIndex: 0, accentIndex: 3, textIndex: 1, symbol: "record.circle.fill"),
        BadgePreset(id: "focus", title: "DEEP FOCUS", headline: "FOCUS", subline: "MUTE WORLD", bgIndex: 5, accentIndex: 1, textIndex: 1, symbol: "brain.head.profile"),
        BadgePreset(id: "yellow_warn", title: "STUDIO WARN", headline: "QUIET", subline: "RECORDING", bgIndex: 2, accentIndex: 0, textIndex: 0, symbol: "waveform"),
        BadgePreset(id: "minimal_id", title: "MONOGRAM", headline: "STUDIO", subline: "MIC PRO", bgIndex: 1, accentIndex: 0, textIndex: 0, symbol: "mic.fill"),
    ]

    private static func pigmentColor(_ index: Int) -> NSColor {
        let idx = wallpaperRGB.indices.contains(index) ? index : 0
        let c = wallpaperRGB[idx]
        return NSColor(deviceRed: Double(c[0]) / 255.0, green: Double(c[1]) / 255.0, blue: Double(c[2]) / 255.0, alpha: 1)
    }

    /// Renders a razor-sharp circular-friendly E-Ink status badge into a 240×208 NSImage using exact Spectra pigments.
    static func renderBadge(
        headline: String,
        subline: String,
        bgIndex: Int,
        accentIndex: Int,
        textIndex: Int
    ) -> NSImage {
        let size = NSSize(width: 240, height: 208)
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }

        pigmentColor(bgIndex).setFill()
        NSRect(origin: .zero, size: size).fill()

        // Decorative high-contrast top & bottom accent bars inside the circular safe zone
        pigmentColor(accentIndex).setFill()
        NSRect(x: 42, y: 158, width: 156, height: 6).fill()
        NSRect(x: 56, y: 42, width: 128, height: 4).fill()

        let textColor = pigmentColor(textIndex)
        let mainText = headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ON AIR" : headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let subText = subline.trimmingCharacters(in: .whitespacesAndNewlines)

        // Adaptive bold headline sizing so text never overflows the circular mask
        var fontSize: CGFloat = mainText.count <= 5 ? 42 : (mainText.count <= 8 ? 32 : 24)
        var mainAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .black),
            .foregroundColor: textColor,
        ]
        var mainSize = (mainText as NSString).size(withAttributes: mainAttrs)
        while mainSize.width > 194 && fontSize > 16 {
            fontSize -= 2
            mainAttrs[.font] = NSFont.systemFont(ofSize: fontSize, weight: .black)
            mainSize = (mainText as NSString).size(withAttributes: mainAttrs)
        }
        let mainY: CGFloat = subText.isEmpty ? (208 - mainSize.height) / 2 : 96
        (mainText as NSString).draw(at: NSPoint(x: (240 - mainSize.width) / 2, y: mainY), withAttributes: mainAttrs)

        if !subText.isEmpty {
            var subFontSize: CGFloat = 15
            var subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: subFontSize, weight: .bold),
                .foregroundColor: pigmentColor(accentIndex),
            ]
            var subSize = (subText as NSString).size(withAttributes: subAttrs)
            while subSize.width > 176 && subFontSize > 11 {
                subFontSize -= 1
                subAttrs[.font] = NSFont.systemFont(ofSize: subFontSize, weight: .bold)
                subSize = (subText as NSString).size(withAttributes: subAttrs)
            }
            (subText as NSString).draw(at: NSPoint(x: (240 - subSize.width) / 2, y: 58), withAttributes: subAttrs)
        }

        return image
    }

    /// Generates a crisp black-on-white scannable QR code sized for the circular 240×208 E-Ink safe window.
    static func renderQRCode(payload: String, caption: String = "") -> NSImage? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let targetQRSize: CGFloat = caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 132 : 114
        let scale = max(1, floor(targetQRSize / output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: nil)
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        let canvas = NSImage(size: NSSize(width: 240, height: 208))
        canvas.lockFocus()
        defer { canvas.unlockFocus() }

        // Pure E-Ink white backdrop for reliable phone camera scanning
        pigmentColor(1).setFill()
        NSRect(x: 0, y: 0, width: 240, height: 208).fill()

        let drawW = CGFloat(cg.width)
        let drawH = CGFloat(cg.height)
        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let qrX = (240 - drawW) / 2
        let qrY = cleanCaption.isEmpty ? (208 - drawH) / 2 + 4 : 58 + (132 - drawH) / 2
        let qrImage = NSImage(cgImage: cg, size: NSSize(width: drawW, height: drawH))
        NSGraphicsContext.current?.imageInterpolation = .none
        qrImage.draw(in: NSRect(x: qrX, y: qrY, width: drawW, height: drawH))

        if !cleanCaption.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                .foregroundColor: pigmentColor(0),
            ]
            let cSize = (cleanCaption as NSString).size(withAttributes: attrs)
            (cleanCaption as NSString).draw(at: NSPoint(x: max(12, (240 - cSize.width) / 2), y: 24), withAttributes: attrs)
        }
        return canvas
    }
}
