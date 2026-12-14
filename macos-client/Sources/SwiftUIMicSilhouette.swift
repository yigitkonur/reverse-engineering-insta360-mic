import AppKit
import SwiftUI

/// Circular Insta360 Mic Pro TX hardware silhouette with live 240×208 E-Ink preview window.
struct MicHardwareSilhouetteView: View {
    let preview: NSImage?
    let connected: Bool
    let recording: Bool
    var size: CGFloat = 148

    var body: some View {
        ZStack {
            // Outer metallic housing bezel
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(white: 0.44),
                            Color(white: 0.24),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: Color.black.opacity(0.22), radius: size * 0.06, x: 0, y: size * 0.03)

            // Subtle live connection accent ring
            Circle()
                .strokeBorder(
                    recording ? Color.red.opacity(0.85) : (connected ? Color.green.opacity(0.65) : Color.secondary.opacity(0.25)),
                    lineWidth: max(2, size * 0.018)
                )
                .padding(size * 0.012)

            // Inner dark bezel
            Circle()
                .fill(Color(white: 0.10))
                .padding(size * 0.06)

            // Active circular screen + bottom physical button legend band
            ZStack {
                Circle()
                    .fill(Color(white: 0.65))

                if let preview {
                    // Visible E-Ink area is top 208 px of the 240×240 canvas (bottom 32 px sit under hardware mask).
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size * 0.82, height: size * 0.82)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: size * 0.18, weight: .semibold))
                            .foregroundStyle(Color(white: 0.22))
                        Text("E-Ink")
                            .font(.system(size: max(10, size * 0.08), weight: .semibold))
                            .foregroundStyle(Color(white: 0.26))
                    }
                    .offset(y: -size * 0.07)
                }

                // Bottom curved physical icon mask (Power & Record marks)
                Canvas { context, canvasSize in
                    let w = canvasSize.width
                    let h = canvasSize.height
                    let bandTop = h * 0.72
                    var band = Path()
                    band.move(to: CGPoint(x: 0, y: bandTop))
                    band.addQuadCurve(to: CGPoint(x: w, y: bandTop), control: CGPoint(x: w * 0.5, y: bandTop + h * 0.06))
                    band.addLine(to: CGPoint(x: w, y: h))
                    band.addLine(to: CGPoint(x: 0, y: h))
                    band.closeSubpath()
                    context.fill(band, with: .color(Color(white: 0.07)))

                    let iconY = h * 0.855
                    let r = w * 0.042
                    let strokeStyle = StrokeStyle(lineWidth: max(1.2, w * 0.012), lineCap: .round)
                    let iconColor = Color(white: 0.62)

                    // Power icon (left)
                    let pCenter = CGPoint(x: w * 0.34, y: iconY)
                    var powerArc = Path()
                    powerArc.addArc(center: pCenter, radius: r, startAngle: .degrees(-55), endAngle: .degrees(235), clockwise: false)
                    context.stroke(powerArc, with: .color(iconColor), style: strokeStyle)
                    var stem = Path()
                    stem.move(to: CGPoint(x: pCenter.x, y: pCenter.y - r * 1.25))
                    stem.addLine(to: CGPoint(x: pCenter.x, y: pCenter.y - r * 0.15))
                    context.stroke(stem, with: .color(iconColor), style: strokeStyle)

                    // Record double-ring icon (right)
                    let rCenter = CGPoint(x: w * 0.66, y: iconY)
                    let outerRec = Path(ellipseIn: CGRect(x: rCenter.x - r, y: rCenter.y - r, width: r * 2, height: r * 2))
                    let innerR = r * 0.56
                    let innerRec = Path(ellipseIn: CGRect(x: rCenter.x - innerR, y: rCenter.y - innerR, width: innerR * 2, height: innerR * 2))
                    context.stroke(outerRec, with: .color(recording ? .red : iconColor), style: strokeStyle)
                    context.fill(innerRec, with: .color(recording ? .red : iconColor))
                }
            }
            .clipShape(Circle())
            .padding(size * 0.09)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Insta360 Mic Pro hardware preview, \(connected ? "connected" : "disconnected")\(recording ? ", onboard recording active" : "")"
        )
    }
}
