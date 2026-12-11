import AppKit
import SwiftUI

/// The Mission Control surface, shared by the live overlay and the stage preview so the two cannot
/// disagree: every border, tint, badge and dim comes from the same `MissionControl*` resolution.
/// `frames` are already in this view's coordinate space (top-left origin, like Mission Control).
/// Real app icons for the badges, cached: `NSWorkspace` is not cheap enough to ask on every hover
/// redraw, and the same bundle appears on several windows.
enum MissionControlAppIcon {
    private final class Cache: @unchecked Sendable {
        let images = NSCache<NSString, NSImage>()
    }
    private static let cache = Cache()

    static func image(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = cache.images.object(forKey: bundleID as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        cache.images.setObject(icon, forKey: bundleID as NSString)
        return icon
    }
}

struct MissionControlSurface: View {
    var frames: [MissionControlWindowFrame]
    var configuration: MissionControlConfiguration
    var hoveredID: MissionControlWindowFrame.ID?
    var focusedID: MissionControlWindowFrame.ID?
    var query: String = ""
    var spaceTitle: String?
    var spaceAccent: MissionControlColor?
    var showsButtons = false
    /// Only the display that owns the keyboard target (or hover) shows the filter readout.
    var showsFilterChip = true
    var onAction: ((MissionControlWindowAction) -> Void)?

    private var colouring: MissionControlColouring { configuration.colouring }
    private var naming: MissionControlNaming { configuration.naming }
    private var framing: MissionControlFraming { configuration.framing }
    private var presentation: MissionControlPresentation { configuration.presentation }
    private var appearance: MissionControlAppearance { presentation.appearance }
    private var appearanceStyle: MissionControlAppearanceStyle { appearance.style }
    private var ink: Color { Color(red: 0.16, green: 0.14, blue: 0.11) }
    private var badgeTextColor: Color { appearanceStyle.isLight ? ink : .white }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let groupStyle = framing.groupBorder() {
                ForEach(MissionControlGrouping.groups(for: frames, padding: presentation.groupPadding)) { group in
                    RoundedRectangle(cornerRadius: presentation.cornerRadius + 6, style: .continuous)
                        .stroke(
                            colouring.borderColor(
                                forBundleID: group.bundleID,
                                category: .inferred(fromBundleID: group.bundleID),
                                state: .standard
                            ).color.opacity(0.55),
                            style: StrokeStyle(lineWidth: 1.5, dash: groupStyle == .dashed ? [7, 5] : [])
                        )
                        .frame(width: group.frame.width, height: group.frame.height)
                        .position(x: group.frame.midX, y: group.frame.midY)
                        .allowsHitTesting(false)
                }
            }
            ForEach(frames) { frame in
                window(frame)
            }
            if naming.showsWindowBadges, !frames.isEmpty {
                ForEach(MissionControlBadgeLayout.placements(
                    frames: frames, bounds: badgeBounds, placement: presentation.badgePlacement
                )) { placement in
                    if let frame = frames.first(where: { $0.id == placement.frameID }),
                       let badge = naming.badge(app: frame.appName, title: frame.title) {
                        badgeContent(badge, bundleID: frame.bundleID)
                            .frame(width: placement.rect.width, alignment: .leading)
                            .position(x: placement.rect.midX, y: placement.rect.midY)
                            .allowsHitTesting(false)
                    }
                }
            }
            if let spaceTitle {
                spacePill(spaceTitle)
            }
            if presentation.showsFilterChip, showsFilterChip, !query.isEmpty {
                filterChip(query)
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: hoveredID)
        .animation(.easeInOut(duration: 0.18), value: query)
    }

    private func window(_ frame: MissionControlWindowFrame) -> some View {
        let hovered = frame.id == hoveredID
        let keyboardTargeted = frame.id == focusedID
        let style = framing.style(isFocused: frame.isFocused || keyboardTargeted, isHovered: hovered, state: frame.state)
        let colour = colouring.borderColor(
            forBundleID: frame.bundleID, category: frame.category, state: frame.state
        )
        // Only the frame under the pointer (or the keyboard target) gets a strong tint; every other
        // frame whispers, so overlapping thumbnails can never stack into an opaque sheet.
        let tint = MissionControlTintBudget.alpha(
            base: colouring.tint(forBundleID: frame.bundleID, category: frame.category),
            tintMultiplier: appearanceStyle.tintMultiplier,
            isEmphasised: hovered || keyboardTargeted
        )
        let opacity = MissionControlFilter.opacity(query: query, title: frame.title, app: frame.appName)
        let shape = RoundedRectangle(cornerRadius: presentation.cornerRadius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            if appearanceStyle.isLight {
                shape.fill(Color(red: 0.99, green: 0.97, blue: 0.92).opacity(0.74))
            } else {
                shape.fill(colour.color.opacity(tint))
            }
            if appearanceStyle.usesMaterial {
                shape.fill(.ultraThinMaterial).opacity(0.28)
            }
            appearanceBorder(shape: shape, categoryColour: colour)
            border(style, colour: colour, shape: shape)
            let clusterTargetID = configuration.actions.buttons.targetFrameID(
                hoveredID: hoveredID, focusedID: focusedID, frames: frames
            )
            if showsButtons, clusterTargetID == frame.id, let onAction {
                HStack(spacing: 5) {
                    ForEach(configuration.actions.buttons.shownActions, id: \.self) { action in
                        Button { onAction(action) } label: {
                            actionDot(action, size: 22)
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: action.label))
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(chromeFill.opacity(0.6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
            }
        }
        .frame(width: max(1, frame.frame.width), height: max(1, frame.frame.height))
        .opacity(opacity)
        .position(x: frame.frame.midX, y: frame.frame.midY)
        .accessibilityLabel(Text(verbatim: naming.badgeTitle(app: frame.appName, title: frame.title) ?? frame.appName))
    }

    /// The union of every frame, which bounds where packed badges may land.
    private var badgeBounds: CGRect {
        guard let first = frames.first else { return .zero }
        return frames.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    /// The app icon and the two lines that name the window: app name bold, document title under it.
    /// This is the part the default look leans on, since the border overlay is off. Placement is done
    /// by `MissionControlBadgeLayout` in the surface's own coordinate space, not inside each frame.
    private func badgeContent(_ badge: MissionControlBadge, bundleID: String?) -> some View {
        HStack(spacing: 5) {
            if naming.showsAppIcon {
                if let icon = MissionControlAppIcon.image(for: bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: badge.app)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                if let title = badge.title {
                    Text(verbatim: title)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(badgeTextColor.opacity(0.78))
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(badgeTextColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background { badgeBackground() }
        .overlay(Capsule().stroke(badgeStroke, lineWidth: 0.75))
        .frame(maxWidth: 230, alignment: .leading)
    }

    @ViewBuilder
    private func badgeBackground() -> some View {
        switch appearance {
        case .liquidGlass:
            Capsule().fill(.ultraThinMaterial)
        case .paper:
            Capsule().fill(Color(red: 1.0, green: 0.985, blue: 0.95).opacity(0.97))
        case .trafficLight, .colourful:
            Capsule().fill(.black.opacity(min(1, presentation.badgeOpacity + appearanceStyle.badgeOpacityDelta)))
        }
    }

    private var badgeStroke: Color {
        appearanceStyle.isLight ? ink.opacity(0.18) : .white.opacity(0.28)
    }

    @ViewBuilder
    private func appearanceBorder(shape: RoundedRectangle, categoryColour: MissionControlColor) -> some View {
        switch appearanceStyle.borderStyle {
        case .none:
            EmptyView()
        case .hairline:
            shape.stroke(.white.opacity(0.5), lineWidth: 1)
        case .solid:
            shape.stroke(
                categoryColour.color.opacity(appearanceStyle.isLight ? 0.5 : 0.8),
                lineWidth: max(1.5, presentation.borderWidth * 0.7)
            )
        case .dashed:
            shape.stroke(categoryColour.color, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        case .glow:
            shape.stroke(categoryColour.color, lineWidth: 1.5)
                .shadow(color: categoryColour.color.opacity(0.8), radius: 8)
        }
    }

    private var chromeFill: Color {
        appearanceStyle.isLight ? Color(red: 0.99, green: 0.97, blue: 0.92) : .black
    }

    private var chromeTextColor: Color { appearanceStyle.isLight ? ink : .white }

    /// The five actions as the window's own controls: close/minimize/zoom take the macOS traffic
    /// light colours in the default look; the other materials stay monochrome.
    private func actionDot(_ action: MissionControlWindowAction, size: CGFloat) -> some View {
        let traffic = appearance.actionColor(for: action)
        return Image(systemName: Self.symbol(for: action))
            .font(.system(size: size * 0.43, weight: .bold))
            .foregroundStyle(traffic == nil ? (appearanceStyle.isLight ? ink : .white) : Color(red: 0.16, green: 0.12, blue: 0.10))
            .frame(width: size, height: size)
            .background(Circle().fill(traffic?.color ?? chromeFill.opacity(0.7)))
            .overlay(Circle().stroke(traffic == nil ? (appearanceStyle.isLight ? ink.opacity(0.2) : .white.opacity(0.35)) : .black.opacity(0.12), lineWidth: 0.75))
    }

    @ViewBuilder
    private func border(_ style: MissionControlBorderStyle, colour: MissionControlColor, shape: RoundedRectangle) -> some View {
        switch style {
        case .none:
            EmptyView()
        case .hairline:
            shape.stroke(colour.color, lineWidth: max(1, presentation.borderWidth * 0.4))
        case .solid:
            shape.stroke(colour.color, lineWidth: presentation.borderWidth)
        case .dashed:
            shape.stroke(colour.color, style: StrokeStyle(lineWidth: max(1, presentation.borderWidth * 0.8), dash: [6, 4]))
        case .glow:
            shape.stroke(colour.color, lineWidth: max(1, presentation.borderWidth * 0.8))
                .shadow(color: colour.color.opacity(0.85), radius: 9)
        }
    }

    private func spacePill(_ title: String) -> some View {
        let accent = (spaceAccent ?? presentation.accentFallback).color
        return HStack(spacing: 6) {
            Circle().fill(accent).frame(width: 7, height: 7)
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(chromeTextColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background { pillBackground }
        .overlay(Capsule().stroke(accent.opacity(0.85), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: presentation.spaceTitlePlacement))
        .padding(10)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var pillBackground: some View {
        switch appearance {
        case .liquidGlass:
            Capsule().fill(.ultraThinMaterial)
        case .paper:
            Capsule().fill(Color(red: 1.0, green: 0.985, blue: 0.95).opacity(0.97))
        case .trafficLight, .colourful:
            Capsule().fill(.black.opacity(0.55))
        }
    }

    /// The type-to-filter readout: the query, how many windows match, and Escape as the way out.
    private func filterChip(_ text: String) -> some View {
        let matches = frames.filter {
            MissionControlFilter.matches(query: text, title: $0.title, app: $0.appName)
        }.count
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 10, weight: .semibold))
            Text(verbatim: "\(text)  ·  \(matches)/\(frames.count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(chromeTextColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background { pillBackground }
        .overlay(Capsule().stroke(appearanceStyle.isLight ? ink.opacity(0.18) : .white.opacity(0.25), lineWidth: 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: presentation.spaceTitlePlacement.opposite))
        .padding(12)
        .allowsHitTesting(false)
    }

    static func alignment(for placement: MissionControlPlacement) -> Alignment {
        switch placement {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }

    static func symbol(for action: MissionControlWindowAction) -> String {
        switch action {
        case .close: return "xmark"
        case .minimize: return "minus"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .hide: return "eye.slash"
        case .quit: return "power"
        }
    }
}

extension MissionControlColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// MC-3: the stage's Mission Control preview. It draws the same `MissionControlSurface` the live
/// overlay uses, over four symbolic thumbnails, and reloads whenever the section writes a setting —
/// so Naming, Framing, Colouring and the hover cluster are visible before Mission Control opens.
/// Shared sample scene for every Mission Control preview. The inline Settings card and the optional
/// stage both render this, so the sample windows, hover target and scaling cannot drift apart.
struct MissionControlPreview: View {
    var configuration: MissionControlConfiguration
    var hoveredID: MissionControlWindowFrame.ID? = 2

    private var sampleFrames: [MissionControlWindowFrame] {
        [
            frame(1, app: "Safari", title: String(localized: "Release notes"), x: 0.05, y: 0.14, w: 0.41, h: 0.35,
                  focused: true, bundle: "com.apple.Safari"),
            frame(2, app: "Xcode", title: "KatiKati", x: 0.53, y: 0.08, w: 0.40, h: 0.37,
                  bundle: "com.apple.dt.Xcode"),
            frame(3, app: "Terminal", title: "swift test", x: 0.08, y: 0.58, w: 0.37, h: 0.30,
                  bundle: "com.apple.Terminal"),
            frame(4, app: "Slack", title: String(localized: "Design"), x: 0.52, y: 0.55, w: 0.35, h: 0.31,
                  state: .minimized, bundle: "com.tinyspeck.slackmacgap")
        ]
    }

    var body: some View {
        GeometryReader { proxy in
            MissionControlSurface(
                frames: sampleFrames.map { offset($0, in: proxy.size) },
                configuration: configuration,
                hoveredID: hoveredID,
                focusedID: 1,
                spaceTitle: configuration.naming.spaceTitle(forSpaceID: "2", index: 2),
                spaceAccent: configuration.colouring.accent(forSpaceID: "2"),
                showsButtons: true
            )
            .padding(10)
        }
    }

    private func frame(
        _ id: UInt32, app: String, title: String,
        x: Double, y: Double, w: Double, h: Double,
        state: MissionControlWindowState = .standard,
        focused: Bool = false, bundle: String?
    ) -> MissionControlWindowFrame {
        MissionControlWindowFrame(
            id: id, bundleID: bundle, appName: app, title: title,
            frame: CGRect(x: x, y: y, width: w, height: h),
            state: state, isFocused: focused
        )
    }

    private func offset(_ frame: MissionControlWindowFrame, in size: CGSize) -> MissionControlWindowFrame {
        MissionControlWindowFrame(
            id: frame.id, bundleID: frame.bundleID, appName: frame.appName, title: frame.title,
            frame: CGRect(
                x: frame.frame.minX * size.width, y: frame.frame.minY * size.height,
                width: frame.frame.width * size.width, height: frame.frame.height * size.height
            ),
            state: frame.state, isFocused: frame.isFocused
        )
    }
}
