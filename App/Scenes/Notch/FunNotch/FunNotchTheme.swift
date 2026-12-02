import SwiftUI

// FunNotch preset — one spacing/type/rim spec, so no FunNotch surface can invent
// its own (ported look from `JoshuaT1105/FunNotch`, GPL-3.0; see NOTICE).

enum FunNotchTheme {
    /// FunNotch's 8 pt modular tile grid.
    static let spacing: CGFloat = 8
    static let cardRadius: CGFloat = 14
    static let cardPadding: CGFloat = 10
    static let rowSpacing: CGFloat = 8
    static let titleSize: CGFloat = 10.5
    static let metricSize: CGFloat = 22
    static let captionSize: CGFloat = 9.5

    static func mono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func label(_ size: CGFloat = captionSize, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static let matteBlack = Color.black
    static let rimOpacity: Double = 0.08
    static let fillOpacity: Double = 0.06
    static let dimText: Double = 0.55
}

/// The one FunNotch tile surface: matte black fill, hairline rim, 14 pt radius.
struct FunNotchTileSurface: ViewModifier {
    var radius: CGFloat = FunNotchTheme.cardRadius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background(shape.fill(FunNotchTheme.matteBlack.opacity(0.55)))
            .background(shape.fill(Color.white.opacity(FunNotchTheme.fillOpacity)))
            .overlay(shape.strokeBorder(Color.white.opacity(FunNotchTheme.rimOpacity), lineWidth: 1))
    }
}

extension View {
    func funNotchTile(radius: CGFloat = FunNotchTheme.cardRadius) -> some View {
        modifier(FunNotchTileSurface(radius: radius))
    }
}

/// A tile's small header: symbol, title, optional trailing value.
struct FunNotchTileHeader: View {
    let kind: FunNotchTileKind
    var trailing: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text(verbatim: kind.title)
                .font(FunNotchTheme.label(FunNotchTheme.captionSize, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
            Spacer(minLength: 2)
            if let trailing {
                Text(verbatim: trailing)
                    .font(FunNotchTheme.mono(9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
    }
}
