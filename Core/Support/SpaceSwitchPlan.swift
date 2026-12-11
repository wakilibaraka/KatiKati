import Foundation

/// Which Space a request lands on, and how the Dock is asked to get there.
///
/// Ported from Spacewalk (MIT, © 2026 InsaneArts) — the pure half of its `SpaceEngine.Plan`. The
/// switching itself is the Dock's own, driven by `DockSwipeEventPoster`; nothing here touches the OS.
enum SpaceTransitionEffect: String, CaseIterable, Sendable {
    case instant, fade
}

/// Where Settings › Appearance keeps the two Space-transition knobs. Read straight from the
/// defaults on every switch, so the controller and the pane need no shared object.
enum SpaceTransitionSettings {
    static let effectKey = "com.katikati.spaces.effect"
    static let durationKey = "com.katikati.spaces.duration"
    static let defaultDuration: Double = 0.24
    static let durationRange: ClosedRange<Double> = 0.1 ... 0.6

    static func effect(from defaults: UserDefaults = .standard) -> SpaceTransitionEffect {
        SpaceTransitionEffect(rawValue: defaults.string(forKey: effectKey) ?? "") ?? .fade
    }

    /// Clamped: a hand-edited key cannot leave the slider's range.
    static func duration(from defaults: UserDefaults = .standard) -> Double {
        guard defaults.object(forKey: durationKey) != nil else { return defaultDuration }
        return min(max(defaults.double(forKey: durationKey), durationRange.lowerBound), durationRange.upperBound)
    }
}

struct SpaceSwitchPlan: Equatable, Sendable {
    let fromIndex: Int
    let toIndex: Int

    /// Dock swipes it takes: one per Space crossed, so 2→4 is two rightward swipes.
    var steps: Int { abs(toIndex - fromIndex) }

    /// A rightward swipe, in the same sense the fullscreen-intent code uses (`SpaceSwitchDirection.right`
    /// is the next Space in Mission Control order). `DockSwipeEventPoster` flips the sign on the macOS 27
    /// path, where direction is relative to natural scrolling.
    var direction: SpaceSwitchDirection { toIndex > fromIndex ? .right : .left }

    /// `nil` when there is nowhere to go: one Space, no wrap, or an index that is not in the list.
    /// Indices are positions in the desktop-only list — fullscreen Spaces are not switchable this way.
    static func plan(
        currentIndex: Int,
        spaceCount: Int,
        direction: SpaceSwitchDirection,
        wrap: Bool
    ) -> SpaceSwitchPlan? {
        guard spaceCount > 1, (0 ..< spaceCount).contains(currentIndex) else { return nil }
        let raw = direction == .right ? currentIndex + 1 : currentIndex - 1
        guard raw < 0 || raw >= spaceCount else {
            return SpaceSwitchPlan(fromIndex: currentIndex, toIndex: raw)
        }
        guard wrap else { return nil }
        return SpaceSwitchPlan(fromIndex: currentIndex, toIndex: raw >= spaceCount ? 0 : spaceCount - 1)
    }
}

// MARK: - Mission Control (MC-1: pure naming, framing, colouring and action models)

// Mission Control is macOS's own overview; there is no public API for it. These types are the pure
// half of KatiKati's overlays: names, borders, colours and the OpenMissionControl-style hover
// actions. Nothing here imports AppKit, reads Accessibility or draws anything — the session
// detector and overlay host in App/Entry and the executor in Platform/Accessibility consume them.

/// What a window is doing, which decides its border when it is neither hovered nor focused.
enum MissionControlWindowState: String, Codable, CaseIterable, Sendable {
    case standard, minimized, hidden, fullscreen

    var label: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .minimized: return String(localized: "Minimized")
        case .hidden: return String(localized: "Hidden")
        case .fullscreen: return String(localized: "Fullscreen")
        }
    }
}

enum MissionControlBorderStyle: String, Codable, CaseIterable, Sendable {
    case none, hairline, solid, dashed, glow

    var label: String {
        switch self {
        case .none: return String(localized: "None")
        case .hairline: return String(localized: "Hairline")
        case .solid: return String(localized: "Solid")
        case .dashed: return String(localized: "Dashed")
        case .glow: return String(localized: "Glow")
        }
    }
}

/// The shipped looks. Traffic Light is the default: category colour everywhere, red/yellow/green
/// action dots, and no border overlay (which is what looked wrong over real thumbnails). Liquid
/// Glass and Paper are deliberately different materials; Colourful Everything is the loud version
/// of the default.
enum MissionControlAppearance: String, Codable, CaseIterable, Sendable {
    case trafficLight, colourful, liquidGlass, paper

    var label: String {
        switch self {
        case .trafficLight: return String(localized: "Traffic Light")
        case .colourful: return String(localized: "Colourful Everything")
        case .liquidGlass: return String(localized: "Liquid Glass")
        case .paper: return String(localized: "Paper")
        }
    }

    var style: MissionControlAppearanceStyle {
        switch self {
        case .trafficLight:
            return MissionControlAppearanceStyle(
                borderStyle: .none, tintMultiplier: 2.0, usesMaterial: false,
                isLight: false, usesTrafficLightActions: true, badgeOpacityDelta: 0
            )
        case .colourful:
            return MissionControlAppearanceStyle(
                borderStyle: .solid, tintMultiplier: 2.4, usesMaterial: false,
                isLight: false, usesTrafficLightActions: true, badgeOpacityDelta: 0.08
            )
        case .liquidGlass:
            return MissionControlAppearanceStyle(
                borderStyle: .hairline, tintMultiplier: 0.25, usesMaterial: true,
                isLight: false, usesTrafficLightActions: false, badgeOpacityDelta: -0.12
            )
        case .paper:
            return MissionControlAppearanceStyle(
                borderStyle: .solid, tintMultiplier: 0.6, usesMaterial: false,
                isLight: true, usesTrafficLightActions: false, badgeOpacityDelta: 0.25
            )
        }
    }

    /// The dots of a real macOS window, for the default look. Hide and Quit are not traffic lights
    /// and stay neutral so the cluster still reads as five buttons.
    func actionColor(for action: MissionControlWindowAction) -> MissionControlColor? {
        guard self == .trafficLight || self == .colourful else { return nil }
        switch action {
        case .close: return MissionControlColor(red: 1.00, green: 0.37, blue: 0.34)
        case .minimize: return MissionControlColor(red: 0.99, green: 0.74, blue: 0.25)
        case .zoom: return MissionControlColor(red: 0.16, green: 0.78, blue: 0.35)
        case .hide, .quit: return nil
        }
    }
}

/// The pure half of an appearance: the renderer reads these numbers, the tests pin them.
struct MissionControlAppearanceStyle: Equatable, Sendable {
    var borderStyle: MissionControlBorderStyle
    var tintMultiplier: Double
    var usesMaterial: Bool
    var isLight: Bool
    var usesTrafficLightActions: Bool
    var badgeOpacityDelta: Double
}

/// sRGB, clamped on the way in so a hand-edited rule cannot emit an invalid colour.
struct MissionControlColor: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    static let blue = MissionControlColor(red: 0.22, green: 0.55, blue: 0.98)
    static let neutral = MissionControlColor(red: 0.62, green: 0.64, blue: 0.68)
    static let green = MissionControlColor(red: 0.28, green: 0.78, blue: 0.52)
    static let orange = MissionControlColor(red: 0.98, green: 0.58, blue: 0.20)
    static let pink = MissionControlColor(red: 0.94, green: 0.40, blue: 0.70)
    static let yellow = MissionControlColor(red: 0.95, green: 0.78, blue: 0.24)
    static let purple = MissionControlColor(red: 0.62, green: 0.48, blue: 0.96)
}

/// The categories a window is auto-assigned to when `autoAssignCategories` is on. The assignment is
/// only a starting colour: every category can be re-coloured, and a bundle-ID rule outranks it.
enum MissionControlAppCategory: String, Codable, CaseIterable, Sendable {
    case browser, code, comms, notes, media, other

    var label: String {
        switch self {
        case .browser: return String(localized: "Browser")
        case .code: return String(localized: "Code")
        case .comms: return String(localized: "Comms")
        case .notes: return String(localized: "Notes")
        case .media: return String(localized: "Media")
        case .other: return String(localized: "Other")
        }
    }

    var defaultColor: MissionControlColor {
        switch self {
        case .browser: return .blue
        case .code: return .green
        case .comms: return .orange
        case .notes: return .yellow
        case .media: return .pink
        case .other: return .neutral
        }
    }

    var defaultTintOpacity: Double {
        switch self {
        case .other: return 0
        default: return 0.10
        }
    }

    /// Bundle-ID prefixes KatiKati recognises without the user writing a rule. Matched
    /// case-insensitively; anything unrecognised is `.other`.
    static func inferred(fromBundleID bundleID: String?) -> MissionControlAppCategory {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return .other }
        let prefixes: [(String, MissionControlAppCategory)] = [
            ("com.apple.safari", .browser), ("com.google.chrome", .browser),
            ("org.mozilla.firefox", .browser), ("com.microsoft.edgemac", .browser),
            ("com.brave.browser", .browser), ("company.thebrowser", .browser),
            ("com.apple.terminal", .code), ("com.googlecode.iterm2", .code),
            ("dev.warp", .code), ("com.mitchellh.ghostty", .code),
            ("com.microsoft.vscode", .code), ("com.apple.dt.xcode", .code),
            ("com.todesktop", .code), ("com.jetbrains", .code), ("dev.zed", .code),
            ("com.apple.mail", .comms), ("com.microsoft.outlook", .comms),
            ("com.tinyspeck.slackmacgap", .comms), ("com.hnc.discord", .comms),
            ("ru.keepcoder.telegram", .comms), ("com.apple.messages", .comms),
            ("us.zoom.xos", .comms), ("com.apple.notes", .notes), ("notion.id", .notes),
            ("md.obsidian", .notes), ("com.apple.preview", .media),
            ("com.spotify.client", .media), ("com.apple.music", .media),
            ("com.apple.quicktimeplayerx", .media), ("com.apple.tv", .media)
        ]
        return prefixes.first { id.hasPrefix($0.0) }?.1 ?? .other
    }
}

/// One user rule. `bundleID` is an exact, case-insensitive match; `category` recolours every window
/// in that category. Rules are stored in the user's order and resolve in that order.
struct MissionControlColorRule: Codable, Equatable, Identifiable, Sendable {
    enum Match: Codable, Equatable, Sendable {
        case bundleID(String)
        case category(MissionControlAppCategory)
    }

    var id: UUID
    var match: Match
    var color: MissionControlColor

    init(id: UUID = UUID(), match: Match, color: MissionControlColor) {
        self.id = id
        self.match = match
        self.color = color
    }

    func matches(bundleID: String?, category: MissionControlAppCategory) -> Bool {
        switch match {
        case .bundleID(let wanted):
            guard let bundleID else { return false }
            return bundleID.caseInsensitiveCompare(wanted) == .orderedSame
        case .category(let wanted):
            return wanted == category
        }
    }
}

/// Naming, framing and colouring in one value: the settings pane, the overlay renderer and the tests
/// all resolve through these functions, so the preview cannot disagree with the live overlay.
struct MissionControlColouring: Codable, Equatable, Sendable {
    var isEnabled: Bool
    /// On by default (the product choice): categories start coloured, every rule stays editable.
    var autoAssignCategories: Bool
    var rules: [MissionControlColorRule]
    var defaultColor: MissionControlColor
    var tintOpacity: Double
    var showsSpaceAccents: Bool
    var spaceAccents: [String: MissionControlColor]
    /// A per-state override (e.g. full-screen windows green, minimized windows grey) that wins over
    /// the app rule for that state. Empty by default, so the app rule is what you see.
    var stateColors: [MissionControlWindowState: MissionControlColor]

    init(
        isEnabled: Bool = true,
        autoAssignCategories: Bool = true,
        rules: [MissionControlColorRule] = [],
        defaultColor: MissionControlColor = .neutral,
        tintOpacity: Double = 0.08,
        showsSpaceAccents: Bool = true,
        spaceAccents: [String: MissionControlColor] = [:],
        stateColors: [MissionControlWindowState: MissionControlColor] = [:]
    ) {
        self.isEnabled = isEnabled
        self.autoAssignCategories = autoAssignCategories
        self.rules = rules
        self.defaultColor = defaultColor
        self.tintOpacity = min(max(tintOpacity, 0), 0.5)
        self.showsSpaceAccents = showsSpaceAccents
        self.spaceAccents = spaceAccents
        self.stateColors = stateColors
    }

    /// Legacy posture: the first four-blob configuration had no `stateColors`, so absent keys fall
    /// back to empty rather than failing the whole overview's settings.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        autoAssignCategories = try container.decodeIfPresent(Bool.self, forKey: .autoAssignCategories) ?? true
        rules = try container.decodeIfPresent([MissionControlColorRule].self, forKey: .rules) ?? []
        defaultColor = try container.decodeIfPresent(MissionControlColor.self, forKey: .defaultColor) ?? .neutral
        tintOpacity = min(max(try container.decodeIfPresent(Double.self, forKey: .tintOpacity) ?? 0.08, 0), 0.5)
        showsSpaceAccents = try container.decodeIfPresent(Bool.self, forKey: .showsSpaceAccents) ?? true
        spaceAccents = try container.decodeIfPresent([String: MissionControlColor].self, forKey: .spaceAccents) ?? [:]
        stateColors = try container.decodeIfPresent(
            [MissionControlWindowState: MissionControlColor].self, forKey: .stateColors
        ) ?? [:]
    }

    /// Custom bundle rules first, then category overrides, then the auto-assigned category colour,
    /// then the neutral default: exactly the `custom > app > category > default` order the pane
    /// documents.
    func color(forBundleID bundleID: String?, category: MissionControlAppCategory) -> MissionControlColor {
        guard isEnabled else { return defaultColor }
        let bundleRule = rules.first {
            if case .bundleID = $0.match { return $0.matches(bundleID: bundleID, category: category) }
            return false
        }
        if let bundleRule { return bundleRule.color }
        if let categoryRule = rules.first(where: { $0.matches(bundleID: bundleID, category: category) }) {
            return categoryRule.color
        }
        return autoAssignCategories ? category.defaultColor : defaultColor
    }

    /// The wash under a thumbnail. A rule's own category wash wins; otherwise the shared opacity.
    func tint(forBundleID bundleID: String?, category: MissionControlAppCategory) -> Double {
        guard isEnabled else { return 0 }
        if color(forBundleID: bundleID, category: category) != defaultColor || autoAssignCategories {
            return autoAssignCategories ? max(tintOpacity, category.defaultTintOpacity) : tintOpacity
        }
        return tintOpacity
    }

    /// The border colour for a window in a state: a state override wins, otherwise the app rules.
    func borderColor(
        forBundleID bundleID: String?,
        category: MissionControlAppCategory,
        state: MissionControlWindowState
    ) -> MissionControlColor {
        guard isEnabled else { return defaultColor }
        return stateColors[state] ?? color(forBundleID: bundleID, category: category)
    }

    func accent(forSpaceID spaceID: String) -> MissionControlColor? {
        guard isEnabled, showsSpaceAccents, !spaceID.isEmpty else { return nil }
        return spaceAccents[spaceID]
    }
}

struct MissionControlBadge: Equatable, Sendable {
    let app: String
    let title: String?
}

// MARK: - MC-A: enter/exit rules and strict thumbnail geometry

/// What a probe means for the overlay. `.none` is the steady state; only a genuine transition asks
/// the session to build or tear down panels.
enum MissionControlPresenceAction: Equatable, Sendable {
    case none, enter, exit
}

/// The overlay's enter/exit rules, kept free of AppKit so they can be pinned synchronously. Both the
/// backdrop *and* at least one thumbnail are required to enter, and a single probe without them is an
/// exit: the Dock posts no readable Mission Control notification on current macOS, so a missed exit
/// used to leave the overlay painted over a normal desktop.
struct MissionControlPresence: Equatable, Sendable {
    private(set) var isActive = false

    init(isActive: Bool = false) {
        self.isActive = isActive
    }

    mutating func observe(backdropVisible: Bool, thumbnailCount: Int) -> MissionControlPresenceAction {
        if backdropVisible, thumbnailCount > 0 {
            guard !isActive else { return .none }
            isActive = true
            return .enter
        }
        guard isActive else { return .none }
        isActive = false
        return .exit
    }

    mutating func close() {
        isActive = false
    }
}

/// A Mission Control thumbnail is a scaled window inset inside the overview backdrop. Anything that
/// fills the backdrop (a normal full-screen window behind the frontmost app) or that hugs its edge is
/// rejected, so a false positive can never paint the desktop.
enum MissionControlThumbnailGeometry {
    static let minimumSize = CGSize(width: 80, height: 50)
    /// Every thumbnail sits at least this far inside the backdrop.
    static let backdropInset: CGFloat = 8
    /// No single thumbnail takes more than this share of the backdrop's area.
    static let maximumAreaFraction: Double = 0.72

    static func isThumbnail(_ rect: CGRect, within backdrop: CGRect) -> Bool {
        guard rect.width >= minimumSize.width, rect.height >= minimumSize.height,
              backdrop.width > 0, backdrop.height > 0 else { return false }
        guard backdrop.contains(rect.insetBy(dx: -backdropInset, dy: -backdropInset)) else { return false }
        let area = Double(rect.width * rect.height) / Double(backdrop.width * backdrop.height)
        return area <= maximumAreaFraction
    }
}

// MARK: - MC-B: tint budget and badge packing

/// Per-frame tint allowance. Every frame used to take `min(0.5, tint × multiplier)`, so six
/// overlapping thumbnails at the default `trafficLight` multiplier stacked to an opaque sheet. Only
/// the hovered/keyboard-focused frame may be strong; everything else whispers.
enum MissionControlTintBudget {
    static let emphasisedCap: Double = 0.32
    static let whisperCap: Double = 0.05

    static func alpha(base: Double, tintMultiplier: Double, isEmphasised: Bool) -> Double {
        guard base.isFinite, tintMultiplier.isFinite else { return 0 }
        let raw = max(0, base) * max(0, tintMultiplier)
        return min(isEmphasised ? emphasisedCap : whisperCap, raw)
    }
}

struct MissionControlBadgePlacement: Equatable, Sendable, Identifiable {
    let frameID: MissionControlWindowFrame.ID
    let rect: CGRect

    var id: MissionControlWindowFrame.ID { frameID }
}

/// One badge per application, packed so no two collide. Badges used to be drawn inside every frame
/// at its top edge, so full-height thumbnails piled into a single band at the top of the screen.
enum MissionControlBadgeLayout {
    static let height: CGFloat = 26
    static let gap: CGFloat = 4
    static let padding: CGFloat = 8
    static let maximumWidth: CGFloat = 230

    static func placements(
        frames: [MissionControlWindowFrame],
        bounds: CGRect,
        placement: MissionControlPlacement = .top,
        widthFor: (MissionControlWindowFrame) -> CGFloat = { $0.title == nil ? 120 : 200 }
    ) -> [MissionControlBadgePlacement] {
        var placed: [CGRect] = []
        var result: [MissionControlBadgePlacement] = []
        for frame in representativeFrames(frames) {
            let width = min(maximumWidth, max(96, widthFor(frame)))
            let origin: CGPoint = switch placement {
            case .top:
                CGPoint(x: frame.frame.minX + padding, y: frame.frame.minY + padding)
            case .bottom:
                CGPoint(x: frame.frame.minX + padding, y: frame.frame.maxY - padding - height)
            case .leading:
                CGPoint(x: frame.frame.minX + padding, y: frame.frame.midY - height / 2)
            case .trailing:
                CGPoint(x: frame.frame.maxX - padding - width, y: frame.frame.midY - height / 2)
            }
            var rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
            var attempts = 0
            let stepY = placement == .bottom ? -(height + gap) : (height + gap)
            while placed.contains(where: { $0.intersects(rect) }), attempts < 24 {
                rect.origin.y += stepY
                if rect.maxY > bounds.maxY - padding || rect.minY < bounds.minY + padding {
                    rect.origin.y = placement == .bottom ? bounds.maxY - padding - height : bounds.minY + padding
                    rect.origin.x += placement == .trailing ? -(width + gap) : (width + gap)
                }
                attempts += 1
            }
            if rect.maxX > bounds.maxX - padding {
                rect.origin.x = max(bounds.minX + padding, bounds.maxX - padding - width)
            }
            if rect.minX < bounds.minX + padding {
                rect.origin.x = bounds.minX + padding
            }
            if rect.maxY > bounds.maxY - padding {
                rect.origin.y = max(bounds.minY + padding, bounds.maxY - padding - height)
            }
            if rect.minY < bounds.minY + padding {
                rect.origin.y = bounds.minY + padding
            }
            placed.append(rect)
            result.append(MissionControlBadgePlacement(frameID: frame.id, rect: rect))
        }
        return result
    }

    /// The app's largest visible thumbnail carries its single badge; the rest only contribute area.
    static func representativeFrames(_ frames: [MissionControlWindowFrame]) -> [MissionControlWindowFrame] {
        var best: [String: MissionControlWindowFrame] = [:]
        for frame in frames {
            let key = (frame.bundleID ?? "name:\(frame.appName.lowercased())").lowercased()
            if let current = best[key], area(current) >= area(frame) { continue }
            best[key] = frame
        }
        return best.values.sorted { lhs, rhs in
            if lhs.frame.minY != rhs.frame.minY { return lhs.frame.minY < rhs.frame.minY }
            return lhs.frame.minX < rhs.frame.minX
        }
    }

    private static func area(_ frame: MissionControlWindowFrame) -> CGFloat {
        frame.frame.width * frame.frame.height
    }
}

struct MissionControlNaming: Codable, Equatable, Sendable {
    var spaceLabels: [String: String]
    var showsSpaceTitles: Bool
    var showsWindowBadges: Bool
    var showsAppIcon: Bool
    var showsWindowTitle: Bool
    /// Type-to-filter inside the overview: plain letters narrow the grid, Escape clears it.
    var filterEnabled: Bool
    /// Master opt-in for everything that listens to the keyboard globally. Off by default: Input
    /// Monitoring can be revoked, Mission Control does not forward keys reliably, and this is the
    /// least predictable part of the overlay.
    var keyboardEnabled: Bool
    /// The individual fragile paths under the master switch, each independently persisted so a user
    /// can keep Tab/Return navigation without handing every letter to the filter, or vice versa.
    var navigationEnabled: Bool

    init(
        spaceLabels: [String: String] = [:],
        showsSpaceTitles: Bool = true,
        showsWindowBadges: Bool = true,
        showsAppIcon: Bool = true,
        showsWindowTitle: Bool = true,
        filterEnabled: Bool = false,
        keyboardEnabled: Bool = false,
        navigationEnabled: Bool = false
    ) {
        self.spaceLabels = spaceLabels
        self.showsSpaceTitles = showsSpaceTitles
        self.showsWindowBadges = showsWindowBadges
        self.showsAppIcon = showsAppIcon
        self.showsWindowTitle = showsWindowTitle
        self.filterEnabled = filterEnabled
        self.keyboardEnabled = keyboardEnabled
        self.navigationEnabled = navigationEnabled
    }

    /// A naming blob saved before `keyboardEnabled` existed had type-to-filter on by default. That is
    /// exactly the behaviour that proved unreliable, so it migrates off once; after this build saves
    /// the blob, the user's own choice is kept.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spaceLabels = try container.decodeIfPresent([String: String].self, forKey: .spaceLabels) ?? [:]
        showsSpaceTitles = try container.decodeIfPresent(Bool.self, forKey: .showsSpaceTitles) ?? true
        showsWindowBadges = try container.decodeIfPresent(Bool.self, forKey: .showsWindowBadges) ?? true
        showsAppIcon = try container.decodeIfPresent(Bool.self, forKey: .showsAppIcon) ?? true
        showsWindowTitle = try container.decodeIfPresent(Bool.self, forKey: .showsWindowTitle) ?? true
        let storedKeyboard = try container.decodeIfPresent(Bool.self, forKey: .keyboardEnabled)
        keyboardEnabled = storedKeyboard ?? false
        // A blob written before MC-12 has no navigation key. Keep the deliberate reset for filter
        // (MC-11), but migrate navigation so a user who had keyboard control on keeps Tab/Return/
        // Escape instead of silently losing it. An explicit `false` written afterwards is kept.
        navigationEnabled = try container.decodeIfPresent(Bool.self, forKey: .navigationEnabled)
            ?? (storedKeyboard ?? false)
        filterEnabled = storedKeyboard == nil
            ? false
            : (try container.decodeIfPresent(Bool.self, forKey: .filterEnabled) ?? false)
    }

    /// True when any path that needs Input Monitoring is on. Settings uses it to keep the
    /// experimental warning visible exactly while a fragile input is enabled.
    var usesFragileInput: Bool {
        keyboardEnabled && (navigationEnabled || filterEnabled)
    }

    /// The user's name for a Space, trimmed; `nil` means "no custom name" and the caller falls back
    /// to the numbered desktop title.
    func spaceLabel(forSpaceID spaceID: String) -> String? {
        guard let raw = spaceLabels[spaceID] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "Coding · Desktop 2" when named, "Desktop 2" otherwise. `index` is the 1-based Mission Control
    /// position; the Space ID is the stable key that survives a reboot.
    func spaceTitle(forSpaceID spaceID: String, index: Int) -> String? {
        guard showsSpaceTitles else { return nil }
        let desktop = String(format: String(localized: "Desktop %lld"), index)
        guard let label = spaceLabel(forSpaceID: spaceID) else { return desktop }
        return "\(label) · \(desktop)"
    }

    /// The two lines of a badge, app first: naming is the point of the badge, so the app keeps the
    /// bold line and the document title sits under it instead of being flattened into a dash string.
    func badge(app: String?, title: String?) -> MissionControlBadge? {
        guard showsWindowBadges else { return nil }
        let app = app?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if showsAppIcon {
            guard !app.isEmpty || !title.isEmpty else { return nil }
            let primary = app.isEmpty ? title : app
            let secondary = (app.isEmpty || title.isEmpty || !showsWindowTitle) ? nil : title
            return MissionControlBadge(app: primary, title: secondary)
        }
        guard showsWindowTitle, !title.isEmpty else { return nil }
        return MissionControlBadge(app: title, title: nil)
    }

    /// The pill over a thumbnail: the document title with the app name, or whichever exists. Returns
    /// `nil` when the badge is off or both fields are empty, so the renderer draws nothing.
    func badgeTitle(app: String?, title: String?) -> String? {
        guard showsWindowBadges else { return nil }
        let app = app?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (showsAppIcon, showsWindowTitle) {
        case (true, true):
            if title.isEmpty { return app.isEmpty ? nil : app }
            return app.isEmpty ? title : "\(app) — \(title)"
        case (true, false):
            return app.isEmpty ? nil : app
        case (false, true):
            return title.isEmpty ? nil : title
        case (false, false):
            return nil
        }
    }
}

/// Type-to-filter: every whitespace-separated token must appear in the title or the app name, so
/// "saf docs" narrows to Safari windows rather than matching either word alone.
enum MissionControlFilter {
    static func matches(query: String, title: String?, app: String?) -> Bool {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return true }
        let haystack = "\(title ?? "") \(app ?? "")".lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    /// What the renderer draws: no query = everything at full opacity; a non-match dims.
    static func opacity(query: String, title: String?, app: String?) -> Double {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 1 }
        return matches(query: trimmed, title: title, app: app) ? 1 : 0.28
    }
}

struct MissionControlFraming: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var showsFocusFrame: Bool
    var focusStyle: MissionControlBorderStyle
    var hoverStyle: MissionControlBorderStyle
    var showsGroupFrame: Bool
    var groupStyle: MissionControlBorderStyle
    var stateStyles: [MissionControlWindowState: MissionControlBorderStyle]

    init(
        isEnabled: Bool = false,
        showsFocusFrame: Bool = true,
        focusStyle: MissionControlBorderStyle = .solid,
        hoverStyle: MissionControlBorderStyle = .hairline,
        showsGroupFrame: Bool = false,
        groupStyle: MissionControlBorderStyle = .dashed,
        stateStyles: [MissionControlWindowState: MissionControlBorderStyle] = [
            .standard: .hairline, .minimized: .dashed, .hidden: .dashed, .fullscreen: .glow
        ]
    ) {
        self.isEnabled = isEnabled
        self.showsFocusFrame = showsFocusFrame
        self.focusStyle = focusStyle
        self.hoverStyle = hoverStyle
        self.showsGroupFrame = showsGroupFrame
        self.groupStyle = groupStyle
        self.stateStyles = stateStyles
    }

    /// Off by default: the border overlay sat over Mission Control's own thumbnails and looked like
    /// a glitch, so the shipped look relies on colour and naming instead. Every border is still one
    /// switch away in Settings.
    /// Focused beats hovered beats the window's own state. A focused window whose focus frame is off
    /// still falls back to its state border, never to nothing, so a deliberate state border shows.
    func style(isFocused: Bool, isHovered: Bool, state: MissionControlWindowState) -> MissionControlBorderStyle {
        guard isEnabled else { return .none }
        if isFocused, showsFocusFrame { return focusStyle }
        if isHovered { return hoverStyle }
        return stateStyles[state] ?? .none
    }

    func groupBorder() -> MissionControlBorderStyle? {
        isEnabled && showsGroupFrame ? groupStyle : nil
    }
}

enum MissionControlWindowAction: String, Codable, CaseIterable, Sendable {
    case close, minimize, zoom, hide, quit

    var label: String {
        switch self {
        case .close: return String(localized: "Close")
        case .minimize: return String(localized: "Minimize")
        case .zoom: return String(localized: "Zoom")
        case .hide: return String(localized: "Hide")
        case .quit: return String(localized: "Quit")
        }
    }

    var defaultKey: String {
        switch self {
        case .close: return "w"
        case .minimize: return "m"
        case .zoom: return "f"
        case .hide: return "h"
        case .quit: return "q"
        }
    }
}

struct MissionControlButtons: Codable, Equatable, Sendable {
    var visible: [MissionControlWindowAction: Bool]
    var showsOnHover: Bool

    init(
        visible: [MissionControlWindowAction: Bool] = Dictionary(
            uniqueKeysWithValues: MissionControlWindowAction.allCases.map { ($0, true) }
        ),
        showsOnHover: Bool = true
    ) {
        self.visible = visible
        self.showsOnHover = showsOnHover
    }

    func isVisible(_ action: MissionControlWindowAction) -> Bool {
        visible[action] ?? true
    }

    /// In the order the cluster draws them; hidden buttons are removed, not blanked.
    var shownActions: [MissionControlWindowAction] {
        MissionControlWindowAction.allCases.filter(isVisible)
    }

    /// Target thumbnail for the action cluster: hover-only when `showsOnHover` is true, or
    /// persistent on the active/focused window when false.
    func targetFrameID(
        hoveredID: MissionControlWindowFrame.ID?,
        focusedID: MissionControlWindowFrame.ID?,
        frames: [MissionControlWindowFrame]
    ) -> MissionControlWindowFrame.ID? {
        guard !shownActions.isEmpty else { return nil }
        if showsOnHover { return hoveredID }
        return hoveredID
            ?? focusedID
            ?? frames.first(where: \.isFocused)?.id
            ?? frames.first?.id
    }
}

enum MissionControlModifier: String, Codable, CaseIterable, Sendable {
    case command, option, control, shift

    var label: String {
        switch self {
        case .command: return String(localized: "Command")
        case .option: return String(localized: "Option")
        case .control: return String(localized: "Control")
        case .shift: return String(localized: "Shift")
        }
    }
}

struct MissionControlHoverKeys: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var modifiers: Set<MissionControlModifier>
    var keys: [MissionControlWindowAction: String]

    init(
        isEnabled: Bool = false,
        modifiers: Set<MissionControlModifier> = [.command],
        keys: [MissionControlWindowAction: String] = Dictionary(
            uniqueKeysWithValues: MissionControlWindowAction.allCases.map { ($0, $0.defaultKey) }
        )
    ) {
        self.isEnabled = isEnabled
        self.modifiers = modifiers
        self.keys = keys
    }

    /// One character, lowercased. A key is only taken when the modifier set is exactly the configured
    /// one, so ⌘⇧W stays the app's own shortcut while ⌘W acts on the hovered window.
    func action(forKey key: String, modifiers: Set<MissionControlModifier>) -> MissionControlWindowAction? {
        guard isEnabled, modifiers == self.modifiers else { return nil }
        let pressed = key.lowercased()
        return keys.first { $0.value.lowercased() == pressed }?.key
    }
}

enum MissionControlMouseButton: String, Codable, CaseIterable, Sendable {
    case right, middle
}

struct MissionControlMouseBindings: Codable, Equatable, Sendable {
    enum Binding: String, Codable, CaseIterable, Sendable {
        case none, close, minimize, zoom, quit

        var label: String {
            switch self {
            case .none: return String(localized: "None")
            case .close: return String(localized: "Close")
            case .minimize: return String(localized: "Minimize")
            case .zoom: return String(localized: "Zoom")
            case .quit: return String(localized: "Quit")
            }
        }
    }

    var rightClick: Binding
    var middleClick: Binding

    init(rightClick: Binding = .none, middleClick: Binding = .none) {
        self.rightClick = rightClick
        self.middleClick = middleClick
    }

    func binding(for button: MissionControlMouseButton) -> Binding {
        button == .right ? rightClick : middleClick
    }

    func action(for button: MissionControlMouseButton) -> MissionControlWindowAction? {
        switch binding(for: button) {
        case .none: return nil
        case .close: return .close
        case .minimize: return .minimize
        case .zoom: return .zoom
        case .quit: return .quit
        }
    }
}

/// Where a pill or badge sits on its window, and how thick the borders are. `MissionControlPresentation`
/// is the visual half the renderer reads; nothing here decides *what* is drawn, only how.
enum MissionControlPlacement: String, Codable, CaseIterable, Sendable {
    case top, bottom, leading, trailing

    var label: String {
        switch self {
        case .top: return String(localized: "Top")
        case .bottom: return String(localized: "Bottom")
        case .leading: return String(localized: "Left")
        case .trailing: return String(localized: "Right")
        }
    }

    /// Corner/edge directly across the surface, used so the filter readout never sits under the
    /// Space pill.
    var opposite: MissionControlPlacement {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .leading: return .trailing
        case .trailing: return .leading
        }
    }
}

struct MissionControlPresentation: Codable, Equatable, Sendable {
    var borderWidth: Double
    var cornerRadius: Double
    var badgeOpacity: Double
    var groupPadding: Double
    var spaceTitlePlacement: MissionControlPlacement
    var badgePlacement: MissionControlPlacement
    var showsFilterChip: Bool
    var accentFallback: MissionControlColor
    /// Traffic Light by default: colourful category accents and coloured action dots, without the
    /// border overlay. Liquid Glass and Paper are the alternative materials.
    var appearance: MissionControlAppearance

    init(
        borderWidth: Double = 2.5,
        cornerRadius: Double = 12,
        badgeOpacity: Double = 0.62,
        groupPadding: Double = 8,
        spaceTitlePlacement: MissionControlPlacement = .top,
        badgePlacement: MissionControlPlacement = .top,
        showsFilterChip: Bool = true,
        accentFallback: MissionControlColor = .blue,
        appearance: MissionControlAppearance = .trafficLight
    ) {
        self.borderWidth = min(max(borderWidth, 1), 6)
        self.cornerRadius = min(max(cornerRadius, 0), 28)
        self.badgeOpacity = min(max(badgeOpacity, 0.2), 1)
        self.groupPadding = min(max(groupPadding, 0), 32)
        self.spaceTitlePlacement = spaceTitlePlacement
        self.badgePlacement = badgePlacement
        self.showsFilterChip = showsFilterChip
        self.accentFallback = accentFallback
        self.appearance = appearance
    }

    /// A presentation saved before the appearance picker has no `appearance`, and must keep every
    /// other value instead of falling back to the whole shipped default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = MissionControlPresentation()
        borderWidth = min(max(try container.decodeIfPresent(Double.self, forKey: .borderWidth) ?? fallback.borderWidth, 1), 6)
        cornerRadius = min(max(try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? fallback.cornerRadius, 0), 28)
        badgeOpacity = min(max(try container.decodeIfPresent(Double.self, forKey: .badgeOpacity) ?? fallback.badgeOpacity, 0.2), 1)
        groupPadding = min(max(try container.decodeIfPresent(Double.self, forKey: .groupPadding) ?? fallback.groupPadding, 0), 32)
        spaceTitlePlacement = try container.decodeIfPresent(MissionControlPlacement.self, forKey: .spaceTitlePlacement) ?? fallback.spaceTitlePlacement
        badgePlacement = try container.decodeIfPresent(MissionControlPlacement.self, forKey: .badgePlacement) ?? fallback.badgePlacement
        showsFilterChip = try container.decodeIfPresent(Bool.self, forKey: .showsFilterChip) ?? fallback.showsFilterChip
        accentFallback = try container.decodeIfPresent(MissionControlColor.self, forKey: .accentFallback) ?? fallback.accentFallback
        appearance = try container.decodeIfPresent(MissionControlAppearance.self, forKey: .appearance) ?? .trafficLight
    }
}

/// The bounding box of the windows that belong to one app, so a group frame can be drawn around
/// them. Only apps with at least two visible windows produce a group.
struct MissionControlGroup: Identifiable, Equatable, Sendable {
    let bundleID: String?
    let appName: String
    let frame: CGRect
    let windowIDs: [MissionControlWindowFrame.ID]

    /// Bundle ID when there is one, so two apps that share a display name never collide in a
    /// `ForEach`; the name is only the fallback for bundle-less windows.
    var id: String { bundleID ?? "name:\(appName.lowercased())" }
}

enum MissionControlGrouping {
    static func groups(for windows: [MissionControlWindowFrame], padding: Double) -> [MissionControlGroup] {
        var order: [String] = []
        var buckets: [String: [MissionControlWindowFrame]] = [:]
        for window in windows {
            let key = window.bundleID?.lowercased() ?? "name:\(window.appName.lowercased())"
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(window)
        }
        return order.compactMap { key in
            guard let members = buckets[key], members.count > 1 else { return nil }
            let union = members.dropFirst().reduce(members[0].frame) { $0.union($1.frame) }
            return MissionControlGroup(
                bundleID: members[0].bundleID,
                appName: members[0].appName,
                frame: union.insetBy(dx: -min(max(padding, 0), 32), dy: -min(max(padding, 0), 32)),
                windowIDs: members.map(\.id)
            )
        }
    }
}

struct MissionControlActions: Codable, Equatable, Sendable {
    var buttons: MissionControlButtons
    var hoverKeys: MissionControlHoverKeys
    var mouse: MissionControlMouseBindings

    init(
        buttons: MissionControlButtons = MissionControlButtons(),
        hoverKeys: MissionControlHoverKeys = MissionControlHoverKeys(),
        mouse: MissionControlMouseBindings = MissionControlMouseBindings()
    ) {
        self.buttons = buttons
        self.hoverKeys = hoverKeys
        self.mouse = mouse
    }
}

enum MissionControlPermission: String, Codable, Sendable {
    case granted, denied, unknown, unsupported
}

enum MissionControlBlocker: String, Codable, Equatable, Sendable {
    case accessibility, screenRecording, detectionUnavailable
}

/// What the overlay can actually do right now. The pane and the stage render this instead of
/// assuming success: a missing permission names itself, and an unobservable Dock says so.
struct MissionControlReadiness: Codable, Equatable, Sendable {
    var accessibility: MissionControlPermission
    var screenRecording: MissionControlPermission
    var detection: MissionControlPermission
    /// Global key monitoring (Tab, Return, Escape, filter typing and hover shortcuts) is an Input
    /// Monitoring grant on modern macOS, separate from Accessibility. The overlay and mouse work
    /// without it, so it is reported and never blocks the feature.
    var inputMonitoring: MissionControlPermission

    init(
        accessibility: MissionControlPermission,
        screenRecording: MissionControlPermission,
        detection: MissionControlPermission,
        inputMonitoring: MissionControlPermission = .unknown
    ) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
        self.detection = detection
        self.inputMonitoring = inputMonitoring
    }

    static let unknown = MissionControlReadiness(
        accessibility: .unknown, screenRecording: .unknown, detection: .unknown, inputMonitoring: .unknown
    )

    /// Only what an action needs blocks: labels, borders and AX actions work without Screen
    /// Recording, which merely enables the thumbnail wash, so it is reported, never fatal.
    var blocker: MissionControlBlocker? {
        if detection == .unsupported { return .detectionUnavailable }
        if accessibility == .denied { return .accessibility }
        return nil
    }

    var canTintThumbnails: Bool { screenRecording == .granted }

    /// Keyboard navigation, filtering and configured hover keys need Input Monitoring.
    var keyboardReady: Bool { inputMonitoring == .granted }

    var isReady: Bool { blocker == nil && accessibility == .granted && detection == .granted }
}

/// A window the overlay knows about, in screen coordinates (Mission Control's own thumbnails are
/// top-left origin, so callers convert once).
struct MissionControlWindowFrame: Identifiable, Equatable, Sendable {
    let id: UInt32
    let bundleID: String?
    let appName: String
    let title: String?
    let frame: CGRect
    let state: MissionControlWindowState
    let isFocused: Bool

    var category: MissionControlAppCategory { .inferred(fromBundleID: bundleID) }
}

/// Resolves the window under the pointer and the keyboard's next target. `windows` is front-to-back,
/// index 0 topmost, which is the order Mission Control draws its thumbnails in.
enum MissionControlTargetRanker {
    static func target(at point: CGPoint, in windows: [MissionControlWindowFrame]) -> MissionControlWindowFrame? {
        windows.first { $0.frame.contains(point) }
    }

    static func next(
        after current: MissionControlWindowFrame.ID?,
        step: Int,
        in windows: [MissionControlWindowFrame],
        visible: (MissionControlWindowFrame) -> Bool = { _ in true }
    ) -> MissionControlWindowFrame? {
        let candidates = windows.filter(visible)
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(where: { $0.id == current }) else {
            return step < 0 ? candidates.last : candidates.first
        }
        let count = candidates.count
        let offset = ((index + step) % count + count) % count
        return candidates[offset]
    }
}

/// The Mission Control overview's interaction state machine, kept out of the AppKit session so every
/// keyboard/mouse path is deterministically testable: frames, the typed filter, the keyboard target
/// and the hovered window live here, and `handle(_:)` answers with effects the session executes
/// (redraw, AX raise, dismiss). No timers, no AX calls, no UI.
struct MissionControlInteraction: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// Keyboard commands (Return, configured hover keys).
        case keyboard
        /// Pointer commands (hover buttons, right/middle click).
        case pointer
    }

    enum Input: Equatable, Sendable {
        case moveFocus(step: Int)
        case raise
        case escape
        case deleteBackward
        case text(String)
    }

    enum Effect: Equatable, Sendable {
        case render
        case raise(MissionControlWindowFrame.ID)
        case dismiss
    }

    private(set) var frames: [MissionControlWindowFrame] = []
    private(set) var query = ""
    private(set) var focusedID: MissionControlWindowFrame.ID?
    private(set) var hoveredID: MissionControlWindowFrame.ID?

    /// A fresh overview: no filter, the first window targeted so Return always has an answer, and
    /// no stale hover from the previous appearance.
    mutating func open(with windows: [MissionControlWindowFrame]) {
        frames = windows
        query = ""
        hoveredID = nil
        focusedID = visibleWindows.first?.id
    }

    /// An AX/Space notification while the overview stays open. The typed filter and keyboard target
    /// survive because a title change must not reset what the user is doing; only a target that no
    /// longer exists (closed window) or no longer matches the filter is replaced.
    mutating func update(frames windows: [MissionControlWindowFrame]) {
        frames = windows
        if let currentHover = hoveredID, !windows.contains(where: { $0.id == currentHover }) {
            hoveredID = nil
        }
        clampFocus()
    }

    mutating func close() {
        frames = []
        query = ""
        focusedID = nil
        hoveredID = nil
    }

    mutating func hover(_ id: MissionControlWindowFrame.ID?) {
        hoveredID = id
    }

    var isFiltering: Bool { !query.isEmpty }

    var visibleWindows: [MissionControlWindowFrame] {
        frames.filter { MissionControlFilter.matches(query: query, title: $0.title, app: $0.appName) }
    }

    /// Which window a command applies to. Keyboard commands prefer the keyboard target and fall back
    /// to the hovered window; pointer commands do the reverse, so a right-click always acts on what
    /// is under the cursor even when Tab targeted something else.
    func target(for source: Source) -> MissionControlWindowFrame? {
        func find(_ id: MissionControlWindowFrame.ID?) -> MissionControlWindowFrame? {
            guard let id else { return nil }
            return frames.first { $0.id == id }
        }
        switch source {
        case .keyboard:
            return find(focusedID) ?? find(hoveredID)
        case .pointer:
            return find(hoveredID) ?? find(focusedID)
        }
    }

    mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .moveFocus(let step):
            let next = MissionControlTargetRanker.next(
                after: focusedID, step: step, in: frames, visible: matchesFilter
            )?.id
            guard next != focusedID else { return [] }
            focusedID = next
            return [.render]

        case .raise:
            guard let target = target(for: .keyboard) else { return [] }
            return [.raise(target.id)]

        case .escape:
            guard isFiltering else { return [.dismiss] }
            query = ""
            clampFocus()
            return [.render]

        case .deleteBackward:
            guard !query.isEmpty else { return [] }
            query.removeLast()
            clampFocus()
            return [.render]

        case .text(let text):
            guard !text.isEmpty else { return [] }
            query.append(contentsOf: text)
            clampFocus()
            return [.render]
        }
    }

    private func matchesFilter(_ frame: MissionControlWindowFrame) -> Bool {
        MissionControlFilter.matches(query: query, title: frame.title, app: frame.appName)
    }

    private mutating func clampFocus() {
        if let focusedID, frames.contains(where: { $0.id == focusedID }), matchesFilterById(focusedID) {
            return
        }
        focusedID = visibleWindows.first?.id
    }

    private func matchesFilterById(_ id: MissionControlWindowFrame.ID) -> Bool {
        guard let frame = frames.first(where: { $0.id == id }) else { return false }
        return matchesFilter(frame)
    }
}

/// Geometry shared by the CGWindow fallback and the overlay panels. Two coordinate systems meet here:
/// NSScreen frames are Cocoa (bottom-left origin, global), while AX and CGWindowList report Mission
/// Control's thumbnails in the WindowServer's top-left space. Everything is in points, so a 1× or 2×
/// display uses the same numbers; the backing scale is never multiplied in.
enum MissionControlScreenGeometry {
    /// The WindowServer's top-left origin sits at the primary display's top edge. `NSScreen.screens`
    /// is ordered with the primary first, so its `maxY` is the height of the global Cocoa space.
    static func primaryHeight(_ screens: [CGRect]) -> CGFloat {
        screens.first?.maxY ?? 0
    }

    /// A display's Cocoa frame in the top-left global space of AX/CGWindowList.
    static func cgFrame(of screen: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: screen.minX,
            y: primaryHeight - screen.maxY,
            width: screen.width,
            height: screen.height
        )
    }

    /// Converts a top-left global window frame into the local space of the panel that covers `screen`.
    static func local(_ frame: CGRect, on screen: CGRect, primaryHeight: CGFloat) -> CGRect {
        let origin = cgFrame(of: screen, primaryHeight: primaryHeight).origin
        return frame.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    /// The display a window belongs to: the one whose visible area contains most of it, so a window
    /// straddling the seam is drawn once, on the display it mostly occupies.
    static func screenIndex(containing frame: CGRect, screens: [CGRect], primaryHeight: CGFloat) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let overlap = frame.intersection(cgFrame(of: screen, primaryHeight: primaryHeight))
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if best == nil || area > best!.area { best = (index, area) }
        }
        return best?.index
    }

    /// Groups the overview's windows by display, already converted to that panel's local space.
    static func framesByScreen(
        _ frames: [MissionControlWindowFrame],
        screens: [CGRect],
        primaryHeight: CGFloat
    ) -> [[MissionControlWindowFrame]] {
        var result = Array(repeating: [MissionControlWindowFrame](), count: screens.count)
        for frame in frames {
            guard let index = screenIndex(containing: frame.frame, screens: screens, primaryHeight: primaryHeight)
            else { continue }
            let local = local(frame.frame, on: screens[index], primaryHeight: primaryHeight)
            result[index].append(
                MissionControlWindowFrame(
                    id: frame.id, bundleID: frame.bundleID, appName: frame.appName, title: frame.title,
                    frame: local, state: frame.state, isFocused: frame.isFocused
                )
            )
        }
        return result
    }

    /// Stage Manager keeps windows for inactive stages parked outside every display. A real Mission
    /// Control thumbnail is almost entirely on a screen; a strip preview or an off-screen stage is
    /// not, and drawing it would put a phantom card over the overlay.
    static func isVisibleThumbnail(
        _ frame: CGRect,
        screens: [CGRect],
        primaryHeight: CGFloat,
        minimumFraction: CGFloat = 0.5
    ) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        let visible = screens.reduce(CGFloat(0)) { total, screen in
            let overlap = frame.intersection(cgFrame(of: screen, primaryHeight: primaryHeight))
            guard !overlap.isNull else { return total }
            return total + max(0, overlap.width * overlap.height)
        }
        return visible / (frame.width * frame.height) >= minimumFraction
    }
}

/// Everything the Mission Control section owns, persisted as four JSON blobs so a new field never
/// invalidates the others. Read on demand (session start, pane appearance), never polled.
struct MissionControlConfiguration: Codable, Equatable, Sendable {
    var naming: MissionControlNaming
    var framing: MissionControlFraming
    var colouring: MissionControlColouring
    var actions: MissionControlActions
    var presentation: MissionControlPresentation

    init(
        naming: MissionControlNaming = MissionControlNaming(),
        framing: MissionControlFraming = MissionControlFraming(),
        colouring: MissionControlColouring = MissionControlColouring(),
        actions: MissionControlActions = MissionControlActions(),
        presentation: MissionControlPresentation = MissionControlPresentation()
    ) {
        self.naming = naming
        self.framing = framing
        self.colouring = colouring
        self.actions = actions
        self.presentation = presentation
    }

    /// Older builds stored four blobs; a missing `presentation` decodes as the shipped defaults
    /// instead of failing the whole configuration.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        naming = try container.decode(MissionControlNaming.self, forKey: .naming)
        framing = try container.decode(MissionControlFraming.self, forKey: .framing)
        colouring = try container.decode(MissionControlColouring.self, forKey: .colouring)
        actions = try container.decode(MissionControlActions.self, forKey: .actions)
        presentation = try container.decodeIfPresent(MissionControlPresentation.self, forKey: .presentation)
            ?? MissionControlPresentation()
    }
}

enum MissionControlSettings {
    /// Posted when the section's master switch changes. The pane is dual-compiled (the test target
    /// has no session), so it announces the change instead of calling the App-only session.
    static let changedNotification = Notification.Name("com.katikati.missioncontrol.changed")

    static let enabledKey = "com.katikati.missioncontrol.enabled"
    static let namingKey = "com.katikati.missioncontrol.naming"
    static let framingKey = "com.katikati.missioncontrol.framing"
    static let colouringKey = "com.katikati.missioncontrol.colouring"
    static let actionsKey = "com.katikati.missioncontrol.actions"
    static let presentationKey = "com.katikati.missioncontrol.presentation"

    /// Off by default: the overlays only exist while the user asks for them, which keeps idle CPU at
    /// zero for every install that never opens the section.
    static func isEnabled(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
    }

    static func load(from defaults: UserDefaults = .standard) -> MissionControlConfiguration {
        func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }
        var framing = decode(MissionControlFraming.self, key: framingKey) ?? MissionControlFraming()
        // Every build before the appearance picker shipped borders on by default, and those borders
        // are the overlay the owner reported as glitching. One migration turns them off for an
        // existing configuration; after that the switch is the user's, and is never overridden.
        if presentationWasSavedWithoutAppearance(in: defaults) {
            framing.isEnabled = false
        }
        return MissionControlConfiguration(
            naming: decode(MissionControlNaming.self, key: namingKey) ?? MissionControlNaming(),
            framing: framing,
            colouring: decode(MissionControlColouring.self, key: colouringKey) ?? MissionControlColouring(),
            actions: decode(MissionControlActions.self, key: actionsKey) ?? MissionControlActions(),
            presentation: decode(MissionControlPresentation.self, key: presentationKey) ?? MissionControlPresentation()
        )
    }

    /// A presentation blob without the `appearance` key predates the new looks. A missing blob is
    /// also a legacy install (four-blob era); only a saved new configuration keeps its borders.
    static func presentationWasSavedWithoutAppearance(in defaults: UserDefaults = .standard) -> Bool {
        guard let data = defaults.data(forKey: presentationKey),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return true
        }
        return object["appearance"] == nil
    }

    static func save(_ configuration: MissionControlConfiguration, in defaults: UserDefaults = .standard) {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(configuration.naming) { defaults.set(data, forKey: namingKey) }
        if let data = try? encoder.encode(configuration.framing) { defaults.set(data, forKey: framingKey) }
        if let data = try? encoder.encode(configuration.colouring) { defaults.set(data, forKey: colouringKey) }
        if let data = try? encoder.encode(configuration.actions) { defaults.set(data, forKey: actionsKey) }
        if let data = try? encoder.encode(configuration.presentation) { defaults.set(data, forKey: presentationKey) }
    }
}
