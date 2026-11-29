import SwiftUI

/// Rounded on the outward-facing side only, so a tab reads as docked to the screen edge
/// (`UnevenRoundedRectangle` is macOS 13+; the floor is 12, so the corners are drawn by hand).
struct EdgeTabShape: Shape {
    let onRight: Bool
    var radius: CGFloat = 11

    func path(in r: CGRect) -> Path {
        let rad = min(radius, r.width / 2, r.height / 2)
        var p = Path()
        if onRight {
            // Round the left corners.
            p.move(to: CGPoint(x: r.minX + rad, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
            p.addArc(center: CGPoint(x: r.minX + rad, y: r.maxY - rad), radius: rad,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + rad))
            p.addArc(center: CGPoint(x: r.minX + rad, y: r.minY + rad), radius: rad,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        } else {
            // Round the right corners.
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - rad, y: r.minY))
            p.addArc(center: CGPoint(x: r.maxX - rad, y: r.minY + rad), radius: rad,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rad))
            p.addArc(center: CGPoint(x: r.maxX - rad, y: r.maxY - rad), radius: rad,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// RS-5: the deck's silhouette at any point of its growth — the resting handle's ink swelling into the panel.
///
/// A nub on the docked edge, centred on the panel's mid-line, grows into the shell's rounded rect. The path is
/// animatable, which is why the window frame never has to move: only the outline drawn inside it changes. It is
/// used for the fill *and* the clip, so the material, the rim and the content can never disagree about the
/// shape the deck is currently in.
struct SideDeckMorphShape: Shape {
    var progress: CGFloat
    let edge: SideDeckConfig.Side
    /// The shell's own radius, reached exactly at full growth.
    let expandedRadius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = SideDeckMorph.width(progress: progress, panelWidth: rect.width)
        let height = SideDeckMorph.height(progress: progress, panelHeight: rect.height)
        let radius = SideDeckMorph.cornerRadius(progress: progress, panelWidth: rect.width,
                                                panelHeight: rect.height, expanded: expandedRadius)
        // The nub grows inward from the edge the deck is docked to, never from the shape's centre.
        let x = edge == .left ? rect.minX : rect.maxX - width
        let box = CGRect(x: x, y: rect.midY - height / 2, width: width, height: height)
        // One corner treatment all the way through: continuous corners at the nub are the same construction as
        // the shell's own, so the deck never swaps how it is rounded on its last frame.
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: box)
    }
}

/// RS-5: content is revealed by the silhouette's growth, not by a delay. The deck used to fade its content 20 ms
/// behind the shell, which is a second clock to keep in step; now the nub decides — nothing while it is still a
/// capsule, everything once it has unfolded. Animatable for the same reason the shape is: both read one value.
struct SideDeckMorphReveal: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(SideDeckMorph.contentOpacity(progress: progress))
    }
}

/// The dashed rule the deck hangs from, right at the screen edge.
struct EdgeLine: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        return p
    }
}

struct DeckPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension NotePaletteEntry {
    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
    var paperColor: Color { Self.color(paper) }
    var dashColor: Color { Self.color(dash) }
    var inkColor: Color { Self.color(ink) }
}
