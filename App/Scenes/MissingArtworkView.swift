import SwiftUI

/// Designed duotone sleeve for audio tracks and streams with no embedded artwork.
/// Deterministic per `title|artist`, static under Reduce Motion, and free of any background timer.
struct MissingArtworkView: View {
    let artwork: MissingArtwork
    var isPlaying: Bool = false
    var labelOnly: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(artwork: MissingArtwork, isPlaying: Bool = false, labelOnly: Bool = false) {
        self.artwork = artwork
        self.isPlaying = isPlaying
        self.labelOnly = labelOnly
    }

    init(state: NowPlayingState, isPlaying: Bool? = nil, labelOnly: Bool = false) {
        self.artwork = MissingArtwork(state: state)
        self.isPlaying = isPlaying ?? state.isPlaying
        self.labelOnly = labelOnly
    }

    private var primaryColor: Color { Color(red: artwork.primary.r, green: artwork.primary.g, blue: artwork.primary.b) }
    private var secondaryColor: Color { Color(red: artwork.secondary.r, green: artwork.secondary.g, blue: artwork.secondary.b) }
    private var inkColor: Color { Color(red: artwork.ink.r, green: artwork.ink.g, blue: artwork.ink.b) }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let motifOpacity = (isPlaying && !reduceMotion) ? 0.24 : 0.16
            ZStack {
                LinearGradient(
                    colors: [primaryColor, secondaryColor],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Canvas { context, size in
                    drawMotif(in: &context, size: size, opacity: motifOpacity)
                }
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: isPlaying)

                Text(verbatim: artwork.monogram)
                    .font(.system(size: max(10, min(32, side * (labelOnly ? 0.44 : 0.36))), weight: .bold, design: .rounded))
                    .foregroundStyle(inkColor.opacity(0.94))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                if side >= 48 && !labelOnly {
                    VStack {
                        Spacer(minLength: 0)
                        HStack {
                            Spacer(minLength: 0)
                            Image(systemName: artwork.sourceKind.badgeSymbol)
                                .font(.system(size: max(8, side * 0.13), weight: .semibold))
                                .foregroundStyle(inkColor.opacity(0.65))
                                .padding(max(4, side * 0.08))
                        }
                    }
                }
            }
            .overlay(
                Rectangle()
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: 0.5)
                    .opacity(labelOnly ? 0 : 1)
            )
        }
        .accessibilityHidden(true)
    }

    private func drawMotif(in context: inout GraphicsContext, size: CGSize, opacity: Double) {
        let stroke = GraphicsContext.Shading.color(inkColor.opacity(opacity))
        let fill = GraphicsContext.Shading.color(inkColor.opacity(opacity * 0.55))
        let w = size.width
        let h = size.height
        let minSide = min(w, h)

        switch artwork.motif {
        case .grooves:
            let center = CGPoint(x: w * 0.5, y: h * 0.5)
            for step in 1...3 {
                let radius = minSide * (0.18 + CGFloat(step) * 0.13)
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: rect), with: stroke, lineWidth: max(0.75, minSide * 0.014))
            }
        case .splitHorizon:
            var band = Path()
            band.move(to: CGPoint(x: 0, y: h * 0.62))
            band.addCurve(
                to: CGPoint(x: w, y: h * 0.48),
                control1: CGPoint(x: w * 0.35, y: h * 0.42),
                control2: CGPoint(x: w * 0.68, y: h * 0.72)
            )
            band.addLine(to: CGPoint(x: w, y: h))
            band.addLine(to: CGPoint(x: 0, y: h))
            band.closeSubpath()
            context.fill(band, with: fill)
            var crest = Path()
            crest.move(to: CGPoint(x: 0, y: h * 0.62))
            crest.addCurve(
                to: CGPoint(x: w, y: h * 0.48),
                control1: CGPoint(x: w * 0.35, y: h * 0.42),
                control2: CGPoint(x: w * 0.68, y: h * 0.72)
            )
            context.stroke(crest, with: stroke, lineWidth: max(1, minSide * 0.02))
        case .harmonicBars:
            let heights: [CGFloat] = [0.32, 0.58, 0.44, 0.72, 0.38]
            let barW = w * 0.08
            let gap = w * 0.07
            let startX = (w - (CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap)) * 0.5
            for (index, frac) in heights.enumerated() {
                let bh = h * frac
                let rect = CGRect(
                    x: startX + CGFloat(index) * (barW + gap),
                    y: (h - bh) * 0.5,
                    width: barW,
                    height: bh
                )
                context.fill(RoundedRectangle(cornerRadius: barW * 0.5).path(in: rect), with: fill)
            }
        case .broadcastOrbit:
            let origin = CGPoint(x: w * 0.16, y: h * 0.84)
            for step in 1...3 {
                let r = minSide * (0.28 + CGFloat(step) * 0.22)
                var arc = Path()
                arc.addArc(center: origin, radius: r, startAngle: .degrees(-95), endAngle: .degrees(5), clockwise: false)
                context.stroke(arc, with: stroke, lineWidth: max(0.85, minSide * 0.016))
            }
        }
    }
}
