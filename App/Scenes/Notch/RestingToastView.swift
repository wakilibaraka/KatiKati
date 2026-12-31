import AppKit
import SwiftUI

// NR-4a — the one below-notch toast plate. Dark-plate glass with a hairline rim and the resting
// notch's corner radius; measured width, multi-line wrap (`fixedSize(horizontal: false, vertical:
// true)`), tail ellipsis after the measured line limit. Hover and click are local SwiftUI handlers;
// the presenter owns the one-shot dismiss work.

struct RestingToastView: View {
    let content: RestingToastContent
    let layout: RestingToastGeometry
    var presentationTier: LiveEventPresentationTier = .peek
    var onHover: (Bool) -> Void = { _ in }
    var onDismiss: () -> Void = {}
    var onAction: (() -> Void)? = nil

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(NotchSurfaceAppearance.StorageKey.preset) private var surfacePresetRaw = NotchColorPreset.oledBlack.rawValue
    @AppStorage(NotchSurfaceAppearance.StorageKey.customHex) private var surfaceCustomHex = NotchSurfaceAppearance.defaultCustomHex
    @AppStorage(NotchSurfaceAppearance.StorageKey.transparency) private var surfaceTransparency = NotchSurfaceAppearance.defaultTransparency

    private var plate: ResolvedNotchSurface {
        NotchSurfaceAppearance(
            preset: NotchColorPreset(rawValue: surfacePresetRaw) ?? .oledBlack,
            customHex: surfaceCustomHex,
            transparency: surfaceTransparency
        ).effectiveAppearance(
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            reduceTransparency: reduceTransparency,
            increaseContrast: contrast == .increased
        )
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RestingToastLayout.cornerRadius, style: .continuous)
    }

    var body: some View {
        let surface = plate
        HStack(alignment: .center, spacing: RestingToastLayout.iconSpacing) {
            if !content.symbol.isEmpty {
                Image(systemName: content.symbol)
                    .font(.system(size: presentationTier == .banner ? 16 : (presentationTier == .hud ? 15 : (presentationTier == .pill ? 12 : 14)), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: RestingToastLayout.iconWidth, height: RestingToastLayout.iconWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: RestingToastLayout.lineGap) {
                Text(verbatim: content.title)
                    .font(.system(size: RestingToastLayout.titleFontSize, weight: presentationTier == .banner ? .bold : .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(max(1, layout.titleLines))
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                if layout.showsDetail, let detail = content.detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.system(size: RestingToastLayout.detailFontSize))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(layout.detailLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let level = content.level {
                    HStack(spacing: 6) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                Capsule().fill(Color.white.opacity(0.9))
                                    .frame(width: max(4, proxy.size.width * CGFloat(level)))
                            }
                        }
                        .frame(width: 120, height: 4)
                        if content.showsPercentage {
                            Text(level, format: .percent.precision(.fractionLength(0)))
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(width: layout.textWidth, alignment: .leading)
            if let actionTitle = content.actionTitle, let onAction {
                Button(action: onAction) {
                    Text(verbatim: actionTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .frame(width: RestingToastLayout.actionWidth)
                .accessibilityLabel(Text(verbatim: actionTitle))
            }
        }
        .padding(.horizontal, RestingToastLayout.horizontalPadding)
        .padding(.vertical, RestingToastLayout.verticalPadding)
        .frame(width: layout.width, alignment: .leading)
        .background {
            ZStack {
                if surface.shouldRenderBlurMaterial {
                    shape.fill(.ultraThinMaterial)
                }
                shape.fill(surface.baseColor.color.opacity(surface.baseOpacity))
                shape.strokeBorder(surface.rimColor.color.opacity(surface.rimOpacity * (presentationTier == .banner ? 1.4 : (presentationTier == .pill ? 0.8 : 1.0))), lineWidth: presentationTier == .banner ? 1.5 : 1)
            }
        }
        .contentShape(shape)
        .onHover { hovering in onHover(hovering) }
        .onTapGesture { onDismiss() }
        .scaleEffect(shown || reduceMotion ? 1 : 0.95, anchor: .top)
        .offset(y: shown || reduceMotion ? 0 : -6)
        .opacity(shown ? 1 : 0)
        .onAppear {
            if reduceMotion {
                shown = true
            } else {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { shown = true }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: layout.width)
    }
}
