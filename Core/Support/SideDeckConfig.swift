import Foundation

/// SD-1: everything the Side Deck's shell needs to know about itself, in one stored value.
///
/// The deck used to be hardcoded — 400 pt wide, left edge only, 18 pt corners, no activation preference of its
/// own — and its edge hover was a 7 Hz `NSEvent.mouseLocation` poll. This replaces that with clamped values
/// behind `com.katikati.sidedeck.prefs.v1`, plus a one-way migration from the old `drawer.edgeHover` opt-in.
struct SideDeckConfig: Equatable, Sendable {
    /// Which screen edge the deck docks to. The right Edge Bar owns the other one, so the two surfaces never
    /// fight over an edge (`Settings › Edge Bars` promises the left one stays free until the owner swaps).
    enum Side: String, CaseIterable, Sendable {
        case left, right

        var toggled: Side { self == .left ? .right : .left }
    }

    /// Placement when a visible vertical Dock (macOS or KatiKati) occupies SideDeck's configured edge.
    enum VerticalDockCollision: String, CaseIterable, Sendable {
        case inward
        case oppositeEdge
        case centered
    }

    enum SizePreset: String, CaseIterable, Sendable {
        case compact, standard, expanded, fullScreen

        var next: Self {
            switch self {
            case .compact: return .standard
            case .standard: return .expanded
            case .expanded: return .fullScreen
            case .fullScreen: return .compact
            }
        }
    }

    /// Pure geometry description of a macOS or KatiKati Dock strip on one display.
    struct DockObstacle: Equatable, Sendable {
        enum Edge: String, Equatable, Sendable { case bottom, left, right }
        var edge: Edge
        var frame: CGRect
        var magnificationPad: CGFloat
        var autoHide: Bool

        init(edge: Edge, frame: CGRect, magnificationPad: CGFloat = 0, autoHide: Bool = false) {
            self.edge = edge
            self.frame = frame
            self.magnificationPad = max(0, magnificationPad)
            self.autoHide = autoHide
        }

        func matches(_ side: Side) -> Bool {
            (edge == .left && side == .left) || (edge == .right && side == .right)
        }
    }

    static let defaultsKey = "com.katikati.sidedeck.prefs.v1"
    static let sizePresetKey = defaultsKey + ".sizePreset"
    static let migrationKey = "com.katikati.migration.sidedeck.v1"
    static let widthRange: ClosedRange<CGFloat> = 360...560
    static let dwellRange: ClosedRange<Double> = 0.08...0.6
    /// The panel floats this far below the menu bar and this far above the bottom, so the resting handle and
    /// the traffic lights never sit under glass.
    static let topInset: CGFloat = 20
    static let bottomInset: CGFloat = 16
    /// Release 1 target: 12–16 pt clearance above a visible bottom Dock (and its magnification zone).
    static let bottomDockGap: CGFloat = 14
    /// Clear edge lane preserved when a Dock is auto-hidden so pointer-reveal still triggers.
    static let autoHideRevealLane: CGFloat = 6
    /// The plan's bento breakpoints: 3 columns at ≥900 pt of content, 2 at 620–900, 1 below.
    static let threeColumnMinimum: CGFloat = 900
    static let twoColumnMinimum: CGFloat = 620

    var side: Side
    var width: CGFloat
    var sizePreset: SizePreset
    /// Edge activation (a resting handle that opens on hover) is opt-in, exactly like the poll it replaces.
    var edgeActivation: Bool
    /// How long the pointer must rest on the handle before the deck opens.
    var dwell: Double
    /// Off by default: a second text surface costs localization and vertical room.
    var identityStrip: Bool
    /// Off by default: Weather stays a page, not a handle.
    var mergedWeatherHandle: Bool
    /// SV-1: the deck's appearance. `vivid` is the default — the colourful preset — and `classic` keeps the
    /// pre-Vivid look whole, so switching back restores the original deck rather than a faded copy of it.
    var stylePreset: SideDeckStylePreset
    /// SV-7: the in-deck edge control strip (Volume / Mute / Brightness). Vivid only, and only when the
    /// panel has the room for it.
    var edgeControls: Bool
    /// User-configurable default page when SideDeck opens without an explicit target tab.
    var defaultTab: SideDeckTab
    /// How SideDeck resolves a vertical Dock on its configured edge.
    var verticalDockCollision: VerticalDockCollision
    /// Optional display UUID to pin SideDeck to; nil = Auto (follow focused window, cursor fallback).
    var pinnedDisplayUUID: String?

    init(side: Side = .left, width: CGFloat = 400, edgeActivation: Bool = false, dwell: Double = 0.18,
         identityStrip: Bool = false, mergedWeatherHandle: Bool = false,
         defaultTab: SideDeckTab = .dashboard, verticalDockCollision: VerticalDockCollision = .inward,
         pinnedDisplayUUID: String? = nil, sizePreset: SizePreset = .standard,
         stylePreset: SideDeckStylePreset = .graphite, edgeControls: Bool = true) {
        self.side = side
        self.width = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        self.sizePreset = sizePreset
        self.edgeActivation = edgeActivation
        self.dwell = min(max(dwell, Self.dwellRange.lowerBound), Self.dwellRange.upperBound)
        self.identityStrip = identityStrip
        self.mergedWeatherHandle = mergedWeatherHandle
        self.stylePreset = stylePreset
        self.edgeControls = edgeControls
        self.defaultTab = defaultTab
        self.verticalDockCollision = verticalDockCollision
        self.pinnedDisplayUUID = pinnedDisplayUUID?.isEmpty == true ? nil : pinnedDisplayUUID
    }

    static let standard = SideDeckConfig()

    // MARK: - Panel geometry

    /// Full height, inset below the menu bar and above the Dock, hugging the active edge and clearing
    /// both macOS and KatiKati Docks (including magnification zones and auto-hide reveal lanes).
    func panelFrame(
        in visible: CGRect,
        screenFrame: CGRect? = nil,
        dockObstacles: [DockObstacle] = [],
        edgeGap: CGFloat = 8
    ) -> CGRect {
        let screen = screenFrame ?? visible
        var safe = visible
        var hasVisibleBottomDock = false
        var hasVisibleSameEdgeVerticalDock = false

        for obstacle in dockObstacles {
            switch obstacle.edge {
            case .bottom:
                if obstacle.autoHide {
                    let minAllowedY = screen.minY + Self.autoHideRevealLane
                    if safe.minY < minAllowedY {
                        let delta = min(minAllowedY - safe.minY, safe.height)
                        safe = CGRect(x: safe.minX, y: safe.minY + delta, width: safe.width, height: safe.height - delta)
                    }
                } else {
                    hasVisibleBottomDock = true
                    let targetMinY = obstacle.frame.maxY + obstacle.magnificationPad + Self.bottomDockGap
                    if targetMinY > safe.minY {
                        let delta = min(targetMinY - safe.minY, safe.height)
                        safe = CGRect(x: safe.minX, y: safe.minY + delta, width: safe.width, height: safe.height - delta)
                    }
                }
            case .left:
                if obstacle.autoHide {
                    let minAllowedX = screen.minX + Self.autoHideRevealLane
                    if safe.minX < minAllowedX {
                        let delta = min(minAllowedX - safe.minX, safe.width)
                        safe = CGRect(x: safe.minX + delta, y: safe.minY, width: safe.width - delta, height: safe.height)
                    }
                } else {
                    if obstacle.matches(side) { hasVisibleSameEdgeVerticalDock = true }
                    let targetMinX = obstacle.frame.maxX + obstacle.magnificationPad + Self.bottomDockGap
                    if targetMinX > safe.minX {
                        let delta = min(targetMinX - safe.minX, safe.width)
                        safe = CGRect(x: safe.minX + delta, y: safe.minY, width: safe.width - delta, height: safe.height)
                    }
                }
            case .right:
                if obstacle.autoHide {
                    let maxAllowedX = screen.maxX - Self.autoHideRevealLane
                    if safe.maxX > maxAllowedX {
                        let delta = min(safe.maxX - maxAllowedX, safe.width)
                        safe = CGRect(x: safe.minX, y: safe.minY, width: safe.width - delta, height: safe.height)
                    }
                } else {
                    if obstacle.matches(side) { hasVisibleSameEdgeVerticalDock = true }
                    let targetMaxX = obstacle.frame.minX - obstacle.magnificationPad - Self.bottomDockGap
                    if targetMaxX < safe.maxX {
                        let delta = min(safe.maxX - targetMaxX, safe.width)
                        safe = CGRect(x: safe.minX, y: safe.minY, width: safe.width - delta, height: safe.height)
                    }
                }
            }
        }

        let maxW = max(Self.widthRange.lowerBound, safe.width - 2 * edgeGap)
        let targetWidth: CGFloat
        switch sizePreset {
        case .compact: targetWidth = Self.widthRange.lowerBound
        case .standard: targetWidth = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        case .expanded:
            // SV-9: Expanded is the *labelled, three-column* deck, so it has to pay for a named rail and then
            // still leave `threeColumnMinimum` of content. Below that it was a stretched copy of Standard: the
            // same one-column cards, twice as wide, with a third of the panel empty underneath.
            let widePanelWidth = Self.threeColumnMinimum
                + SideDeckMetrics.chromeWidth(labeledRail: true)
                + (identityStrip ? SideDeckMetrics.identityStripChromeWidth : 0)
            // The presets stay ordered: on a display too narrow for both, Expanded gives up the last 24 pt so
            // Full Screen is still the wider of the two. There the deck is a two-column, glyph-railed deck and
            // `SideDeckRailLayout.showsLabels` says so from the width it actually got.
            let ceiling = min(1_240, maxW - 24)
            targetWidth = min(ceiling, max(safe.width * 0.72, widePanelWidth))
        case .fullScreen: targetWidth = max(0, safe.width - 2 * edgeGap)
        }
        let width = min(targetWidth, maxW, safe.width)
        let top = min(Self.topInset, max(0, safe.height / 4))
        let bottom = hasVisibleBottomDock ? 0 : min(Self.bottomInset, max(0, safe.height / 4))
        // RS-6: never shorter than the floor the rail is proved at, and never taller than the display it hangs on.
        let inset = min(max(safe.height - top - bottom, 0), safe.height)
        let height = min(max(inset, SideDeckMetrics.minimumPanelHeight), safe.height)

        let rawX: CGFloat
        if hasVisibleSameEdgeVerticalDock {
            switch verticalDockCollision {
            case .inward:
                rawX = side == .left ? safe.minX : safe.maxX - width
            case .oppositeEdge:
                rawX = side.toggled == .left ? safe.minX + edgeGap : safe.maxX - edgeGap - width
            case .centered:
                rawX = safe.midX - width / 2
            }
        } else {
            rawX = side == .left ? safe.minX + edgeGap : safe.maxX - edgeGap - width
        }

        let minClampX = safe.width >= width + 2 * edgeGap && !(hasVisibleSameEdgeVerticalDock && verticalDockCollision == .inward && side == .left)
            ? safe.minX + edgeGap : safe.minX
        let maxClampX = safe.width >= width + 2 * edgeGap && !(hasVisibleSameEdgeVerticalDock && verticalDockCollision == .inward && side == .right)
            ? safe.maxX - edgeGap - width : safe.maxX - width
        let x = min(max(rawX, minClampX), max(minClampX, maxClampX))
        return CGRect(x: x.rounded(), y: (safe.minY + bottom).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// Resolves which display SideDeck should target: pinned UUID (falling back to primary while keeping the
    /// UUID stored) or Auto (focused window display -> cursor display -> primary).
    static func resolveScreenIndex(
        pinnedUUID: String?,
        focusedWindowDisplayUUID: String?,
        cursorDisplayUUID: String?,
        screenUUIDs: [String?],
        primaryIndex: Int = 0
    ) -> Int? {
        guard !screenUUIDs.isEmpty else { return nil }
        let fallback = screenUUIDs.indices.contains(primaryIndex) ? primaryIndex : 0
        if let pinnedUUID, !pinnedUUID.isEmpty {
            return screenUUIDs.firstIndex(where: { $0 == pinnedUUID }) ?? fallback
        }
        if let focusedWindowDisplayUUID, !focusedWindowDisplayUUID.isEmpty,
           let idx = screenUUIDs.firstIndex(where: { $0 == focusedWindowDisplayUUID }) {
            return idx
        }
        if let cursorDisplayUUID, !cursorDisplayUUID.isEmpty,
           let idx = screenUUIDs.firstIndex(where: { $0 == cursorDisplayUUID }) {
            return idx
        }
        return fallback
    }

    /// Bento columns from the content width, not the panel width: padding and the rail are already off it.
    static func columns(forContentWidth width: CGFloat) -> Int {
        if width >= threeColumnMinimum { return 3 }
        if width >= twoColumnMinimum { return 2 }
        return 1
    }

    /// RS-1: the same breakpoints, fed the panel width the shell actually stores, through `SideDeckMetrics`.
    /// The view used to subtract `60 + 12 + 32` by hand; one rail-width change would have desynced the grids
    /// from the column they are drawn beside.
    static func columns(forPanelWidth width: CGFloat, identityStrip: Bool = false, labeledRail: Bool = false) -> Int {
        let strip = identityStrip ? SideDeckMetrics.identityStripChromeWidth : 0
        return columns(forContentWidth: width - SideDeckMetrics.chromeWidth(labeledRail: labeledRail) - strip)
    }

    // MARK: - Motion

    /// The plan's entry scale: 0.98 → 1. Reduce Motion keeps the fade and drops the scale.
    static func entryScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : 0.98 }

    /// RS-1/RS-2: how far the deck starts from its docked edge. Negative on the left, positive on the right, so
    /// entry and exit travel along the same path — toward the edge the deck lives on, never from its centre.
    /// Reduce Motion drops the travel and keeps the fade.
    func entryOffset(reduceMotion: Bool = false) -> CGFloat {
        SideDeckMotion.standard.travel(reduceMotion: reduceMotion) * (side == .left ? -1 : 1)
    }

    // MARK: - Storage

    static func stored(in defaults: UserDefaults = .standard) -> SideDeckConfig {
        let rawSide = defaults.string(forKey: defaultsKey + ".side").flatMap(Side.init(rawValue:))
        let width = defaults.object(forKey: defaultsKey + ".width") as? Double
        let dwell = defaults.object(forKey: defaultsKey + ".dwell") as? Double
        let rawTab = defaults.string(forKey: defaultsKey + ".defaultTab").flatMap(SideDeckTab.init(rawValue:))
        let rawCollision = defaults.string(forKey: defaultsKey + ".verticalDockCollision")
            .flatMap(VerticalDockCollision.init(rawValue:))
        return SideDeckConfig(
            side: rawSide ?? standard.side,
            width: width.map { CGFloat($0) } ?? standard.width,
            edgeActivation: defaults.object(forKey: defaultsKey + ".edgeActivation") as? Bool ?? standard.edgeActivation,
            dwell: dwell ?? standard.dwell,
            identityStrip: defaults.object(forKey: defaultsKey + ".identityStrip") as? Bool ?? standard.identityStrip,
            mergedWeatherHandle: defaults.object(forKey: defaultsKey + ".mergedWeatherHandle") as? Bool
                ?? standard.mergedWeatherHandle,
            defaultTab: rawTab ?? standard.defaultTab,
            verticalDockCollision: rawCollision ?? standard.verticalDockCollision,
            pinnedDisplayUUID: defaults.string(forKey: defaultsKey + ".pinnedDisplayUUID"),
            sizePreset: defaults.string(forKey: sizePresetKey).flatMap(SizePreset.init(rawValue:)) ?? .standard,
            stylePreset: SideDeckStylePreset.stored(in: defaults),
            edgeControls: defaults.object(forKey: defaultsKey + ".edgeControls") as? Bool ?? standard.edgeControls
        )
    }

    func write(to defaults: UserDefaults = .standard) {
        defaults.set(side.rawValue, forKey: Self.defaultsKey + ".side")
        defaults.set(Double(width), forKey: Self.defaultsKey + ".width")
        defaults.set(sizePreset.rawValue, forKey: Self.sizePresetKey)
        defaults.set(edgeActivation, forKey: Self.defaultsKey + ".edgeActivation")
        defaults.set(dwell, forKey: Self.defaultsKey + ".dwell")
        defaults.set(identityStrip, forKey: Self.defaultsKey + ".identityStrip")
        defaults.set(mergedWeatherHandle, forKey: Self.defaultsKey + ".mergedWeatherHandle")
        defaults.set(stylePreset.rawValue, forKey: Self.defaultsKey + ".stylePreset")
        defaults.set(edgeControls, forKey: Self.defaultsKey + ".edgeControls")
        defaults.set(defaultTab.rawValue, forKey: Self.defaultsKey + ".defaultTab")
        defaults.set(verticalDockCollision.rawValue, forKey: Self.defaultsKey + ".verticalDockCollision")
        defaults.set(pinnedDisplayUUID, forKey: Self.defaultsKey + ".pinnedDisplayUUID")
    }

    /// One-way, stamped, and only when v1 has nothing to say: the old opt-in edge hover becomes the deck's own
    /// activation preference. `drawer.pinned` is deliberately not copied — the deck still reads that same key,
    /// so moving it would be a no-op that could only lose the owner's choice.
    static func migrating(from defaults: UserDefaults = .standard) -> SideDeckConfig {
        var config = stored(in: defaults)
        guard !defaults.bool(forKey: migrationKey) else { return config }
        if defaults.object(forKey: "com.katikati.drawer.edgeHover") != nil {
            config.edgeActivation = defaults.bool(forKey: "com.katikati.drawer.edgeHover")
        }
        defaults.set(true, forKey: migrationKey)
        config.write(to: defaults)
        return config
    }
}

// MARK: - Motion (RS-1)

/// The deck's motion contract, in plain numbers so Core stays free of SwiftUI and the values stay testable.
///
/// These are a response and a damping ratio, not a duration: a spring has no fixed end, which is exactly why
/// the deck can be grabbed and reversed mid-flight. `damping 1.0` is critically damped (no overshoot) and is
/// the default for anything the owner did not throw; the selection plate and the press rebound sit below it
/// only because a pointer gesture carried momentum into them.
struct SideDeckMotion: Equatable, Sendable {
    /// The deck spring: entry, exit and the content stagger.
    var deckResponse: Double = 0.34
    var deckDamping: Double = 0.84
    /// RS-5: the silhouette's own spring. A shape that changes size reads slower than one that changes opacity,
    /// so the nub swells a touch behind the shell's fade and carries a little more momentum than the deck's 0.84.
    var morphResponse: Double = 0.42
    var morphDamping: Double = 0.78
    /// Press down, then release rebound, for a rail item.
    var pressResponse: Double = 0.16
    var pressDamping: Double = 0.6
    var releaseResponse: Double = 0.22
    var releaseDamping: Double = 0.5
    /// The selection plate sliding between rail items and page-dock tabs.
    var selectionResponse: Double = 0.28
    var selectionDamping: Double = 0.82
    /// Resting scale and the distance the deck travels toward its edge on enter and exit.
    var restingScale: CGFloat = 0.98
    var edgeTravel: CGFloat = 8
    /// A pressed rail item.
    var pressScale: CGFloat = 0.94

    /// How long the single one-shot `orderOut` waits for the exit spring. Derived, never guessed: the visible
    /// settle of a damped spring runs past its response, so the window must outlive the motion it is drawing —
    /// and the exit is the slowest of them, because the silhouette is what collapses last.
    var settleDelay: Double { max(deckResponse, morphResponse) * 1.8 }

    /// Reduce Motion keeps the fade and drops everything that travels through space.
    func travel(reduceMotion: Bool) -> CGFloat { reduceMotion ? 0 : edgeTravel }
    func scale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : restingScale }

    static let standard = SideDeckMotion()
}

// MARK: - Metrics (RS-1)

/// The shell's fixed measurements, in one place, so the bento column count and the views cannot drift apart.
enum SideDeckMetrics {
    /// RS-6: the shortest deck the app draws. Below this the header, the page dock and the rail's pinned foot
    /// crowd the content out, so `SideDeckConfig.panelFrame` stops shrinking here — which is also the height the
    /// rail's scroll rule is proved at (`SideDeckRailLayout`).
    static let minimumPanelHeight: CGFloat = 360
    static let railWidth: CGFloat = 60
    /// SV-9: the wide deck's rail. The same column, wide enough for each destination's name beside its glyph —
    /// sixteen unnamed outline icons is a memory test, not a navigation column. Only a panel that can pay for it
    /// draws it (`SideDeckRailLayout.showsLabels`), so Standard and Compact keep the 60 pt glyph rail they shipped
    /// with and nothing in the narrow deck is spent on names.
    static let railWidthLabeled: CGFloat = 150
    static let railGap: CGFloat = 12
    static let panelPadding: CGFloat = 16
    /// Rail + gap + the shell's horizontal padding on both sides — the chrome a grid never gets to use.
    static let chromeWidth = railWidth + railGap + panelPadding * 2
    /// The same arithmetic for whichever rail the panel draws, so a labelled column can never desync a grid.
    static func chromeWidth(labeledRail: Bool) -> CGFloat {
        (labeledRail ? railWidthLabeled : railWidth) + railGap + panelPadding * 2
    }
    static let identityStripWidth: CGFloat = 26
    static let identityStripChromeWidth = identityStripWidth + railGap
}

// MARK: - Morph (RS-5)

/// How the deck arrives: it grows out of the resting handle instead of fading in as a finished panel.
///
/// The reference is the volume/mode nub on a phone's edge — a small glass capsule swells out of the bezel,
/// gains room, and the surface around it becomes the module. The deck's version is one silhouette: a nub the
/// width of the handle's ink, centred on the panel's mid-line where that handle sits, growing into the shell's
/// rounded rect. Width leads height, so the deck gains body and then unfurls; it never crosses the screen as a
/// tall thin stripe. Every number here is pure, so the geometry is testable without a window.
///
/// This is a *shape*, not a scale: the silhouette, the material and the rim all live in the same path, and the
/// window frame never moves — from the first frame to the last, only the path drawn inside it changes.
enum SideDeckMorph {
    /// The nub at rest: the handle's 4–6 pt ink plus enough body that the glass reads as a volume, not a hairline.
    static let nubWidth: CGFloat = 14
    /// Tall enough to be a capsule at rest, short enough to read as a nub on an 860 pt panel.
    static let nubHeight: CGFloat = 96
    /// Share of the growth where content starts to have room, and where it is fully there.
    static let revealStart: CGFloat = 0.32
    static let revealEnd: CGFloat = 0.86

    /// A spring may overshoot past 1 or reverse past 0; the silhouette stays a sane rectangle either way.
    static func clamp(_ progress: CGFloat) -> CGFloat { min(max(progress, 0), 1) }

    /// Width leads: ease-out, so the nub has body early and the last of the growth is the quiet part.
    static func width(progress: CGFloat, panelWidth: CGFloat) -> CGFloat {
        let p = clamp(progress)
        let grown = 1 - (1 - p) * (1 - p)
        return nubWidth + (max(panelWidth, nubWidth) - nubWidth) * grown
    }

    /// Height follows: smoothstep, so the unfurl starts gently and settles with the width.
    static func height(progress: CGFloat, panelHeight: CGFloat) -> CGFloat {
        let p = clamp(progress)
        let grown = p * p * (3 - 2 * p)
        return nubHeight + (max(panelHeight, nubHeight) - nubHeight) * grown
    }

    /// One rule for the whole morph: the shell's radius until the shape is too small to carry it, then half the
    /// short side. The nub is a capsule by construction rather than by a second hand-tuned number, and at full
    /// growth this is exactly the shell's own 26 pt.
    static func cornerRadius(progress: CGFloat, panelWidth: CGFloat, panelHeight: CGFloat,
                             expanded: CGFloat) -> CGFloat {
        min(expanded, min(width(progress: progress, panelWidth: panelWidth),
                          height(progress: progress, panelHeight: panelHeight)) / 2)
    }

    /// Content arrives with the room, not on a timer: nothing while the deck is still a capsule, everything once
    /// it has unfolded. On the way out the same curve empties the content while there is still glass to leave in,
    /// so the deck goes as one surface instead of dropping its content on the last frame.
    static func contentOpacity(progress: CGFloat) -> Double {
        let p = clamp(progress)
        guard p > revealStart else { return 0 }
        let t = min((p - revealStart) / (revealEnd - revealStart), 1)
        return Double(t * t * (3 - 2 * t))
    }

    /// Reduce Motion keeps the finished panel from the first frame and moves only its opacity: the deck still
    /// arrives and leaves, it just does not travel through space to do it.
    static func progress(reduceMotion: Bool, presented: Bool) -> CGFloat {
        reduceMotion ? 1 : (presented ? 1 : 0)
    }
}

// MARK: - Rail layout (RS-6)

/// The rail's hierarchy, and the arithmetic that proves it cannot clip.
///
/// The rail was one flat `VStack` of sixteen buttons plus Pin and Collapse — roughly 890 pt — in a fixed-height
/// column, so below about 900 pt of panel the bottom of the list was simply unreachable. Grouping it is a visual
/// choice; *proving* no destination is ever clipped is arithmetic, so the arithmetic lives here: the item and
/// group rhythm, the pinned foot, and the height at which the grouped run starts scrolling instead of
/// overflowing. The view reads these numbers — it does not re-derive them.
///
/// The rule is one line: everything except the foot goes in the scroll, the scroll gets whatever height is left,
/// and the run is never given less than one button. So a short deck scrolls; it never crops.
enum SideDeckRailLayout {
    /// One rail button, as `SideDeckRailButton` draws it.
    static let itemHeight: CGFloat = 36
    static let itemSpacing: CGFloat = 8
    /// Between groups. A hairline is drawn inside this gap, so hierarchy costs no extra height.
    static let groupSpacing: CGFloat = 10
    static let hairlineHeight: CGFloat = 1
    /// The rail capsule's inset above the first button and below the foot.
    static let padding: CGFloat = 8
    /// The pinned foot: Pin and Collapse. The way out never scrolls away.
    static let footItemCount = 2

    /// SV-9: the panel width at which the rail stops being a glyph column and starts naming its destinations.
    /// 1,000 pt is the narrowest Expanded panel (`threeColumnMinimum` plus the labelled chrome), so the names
    /// arrive exactly when Expanded does — never in the 400 pt deck, where the labels would eat the content.
    static let labeledMinimumPanelWidth: CGFloat = 1_000

    static func showsLabels(panelWidth: CGFloat) -> Bool { panelWidth >= labeledMinimumPanelWidth }

    /// The rail's three runs, in the order it draws them.
    enum Group: CaseIterable, Sendable {
        /// The surfaces that are not the deck's pages: Search, Apps, and Windows (the page that opens a window).
        case reach
        /// The deck's pages.
        case pages
        /// The pocket tools.
        case tools
    }

    /// Reach is two commands plus one page, so it is declared rather than derived from `SideDeckTab`.
    static let reachCommands = 2
    static let reachPages: [SideDeckTab] = [.windows]

    /// The pages the rail carries, in the order it has always carried them. `.markets` is deliberately absent:
    /// it opens from the dashboard, and the deck's live check counts the rail's eighteen buttons by name.
    /// HC-3 puts Home first: the home is the destination the deck opens on.
    static let pages: [SideDeckTab] = [.home, .aiMissionControl, .notifications, .downloads, .dictionary, .translation,
                                       .dashboard, .storage, .weather, .quickAccess]
    /// The pocket tools.
    static let tools: [SideDeckTab] = [.layouts, .emoji, .clipboard, .tendedero, .scratchpad]

    static func tabs(in group: Group) -> [SideDeckTab] {
        switch group {
        case .reach: return reachPages
        case .pages: return pages
        case .tools: return tools
        }
    }

    static func itemCount(in group: Group) -> Int {
        group == .reach ? reachCommands + reachPages.count : tabs(in: group).count
    }

    /// Every button the rail draws, commands included.
    static var groupedItemCount: Int {
        Group.allCases.reduce(0) { $0 + itemCount(in: $1) }
    }

    /// How tall a run of `count` buttons is, without the gaps between runs.
    static func runHeight(itemCount count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * itemHeight + CGFloat(count - 1) * itemSpacing
    }

    /// The three runs and the two hairlines between them, as one `VStack(spacing: groupSpacing)`: each separator
    /// costs its own hairline plus the spacing on both sides of it.
    static var groupedHeight: CGFloat {
        let runs = Group.allCases.reduce(CGFloat(0)) { $0 + runHeight(itemCount: itemCount(in: $1)) }
        let separators = CGFloat(max(Group.allCases.count - 1, 0))
        return runs + separators * (hairlineHeight + groupSpacing * 2)
    }

    static var footHeight: CGFloat { runHeight(itemCount: footItemCount) }

    /// The gap between the scrolling run and the pinned foot.
    static var pinnedHeight: CGFloat { groupSpacing + footHeight }

    /// Everything the rail needs if nothing scrolls.
    static var naturalHeight: CGFloat { padding * 2 + groupedHeight + pinnedHeight }

    /// What the rail does at a given height. `needsScroll` is the rule; `viewport` is the run's height, and the
    /// foot always keeps the rest, so a destination is only ever scrolled to, never cropped.
    struct Fit: Equatable, Sendable {
        let availableHeight: CGFloat
        let needsScroll: Bool
        /// The height the scrolling run gets. Equal to `groupedHeight` when nothing has to scroll.
        let viewport: CGFloat
        /// A run shorter than one button cannot show a destination at all; that is the only way to clip.
        var clips: Bool { viewport < itemHeight }
    }

    static func fit(availableHeight: CGFloat) -> Fit {
        let available = max(availableHeight, 0)
        guard naturalHeight > available else {
            return Fit(availableHeight: available, needsScroll: false, viewport: groupedHeight)
        }
        // The foot is pinned: it is the deck's way out, so it is never the thing that goes off the bottom.
        let viewport = max(available - padding * 2 - pinnedHeight, 0)
        return Fit(availableHeight: available, needsScroll: true, viewport: viewport)
    }

    /// What the shell takes off the rail: the header capsule (54 pt plus its 4 pt top), the page dock (44 pt
    /// plus its 10 pt foot) and the 16 pt the content row is padded by top and bottom. The view measures the
    /// real height; this is the worst case the layout is proved against, so the test cannot guess at the slack.
    static let panelChrome: CGFloat = 54 + 4 + 44 + 10 + 32

    static func railHeight(forPanelHeight panelHeight: CGFloat) -> CGFloat {
        max(panelHeight - panelChrome, 0)
    }
}

/// SD-8: the swap the Side Deck pane and the Edge Bars pane share. Each surface owns one edge, so the
/// control exchanges them in one write — a pane that moved only its own half could park both surfaces on
/// the same edge, which is the state `SideDeckConfig.Side` exists to prevent.
enum SideDeckEdgeSwap {
    struct Sides: Equatable, Sendable {
        var deck: SideDeckConfig.Side
        var edgeBar: EdgeSide
    }

    /// The deck takes the bar edge and the bar takes the deck edge. Applying it twice is the identity.
    static func exchange(_ sides: Sides) -> Sides {
        Sides(deck: sides.edgeBar == .left ? .left : .right,
              edgeBar: sides.deck == .left ? .left : .right)
    }
}
