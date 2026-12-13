import Foundation

// Phase 33c — NotchSectionPaging: 5-page bento gallery structure, discrete row paging,
// and context-aware default page opening logic. Dual-compiled.

/// The dedicated pages of the redesigned Dynamic Island Notch bento gallery: five always-on pages, plus
/// the teleprompter and the camera mirror, which exist only while their own switch is on.
enum NotchPage: Int, CaseIterable, Identifiable, Sendable {
    case home = 11
    /// HC-3: the smart home page. Its own case, not `home`: `home` is the owner's widget dashboard and
    /// taking it over would replace a page they built.
    case smartHome = 15
    case shelf = 12
    // Retained for older opening preferences and direct links into Home.
    case audioDeck = 3
    case calendar = 8
    case aiTracker = 2      // AI Mission Control (Claude, Codex, OpenCode, Copilot)
    case peripherals = 10   // Peripherals & AirPods battery hub (DO-8)
    case studioHub = 9      // Multipurpose Studio & System Hub
    case teleprompter = 4   // Opt-in Teleprompter page
    case cameraMirror = 5   // Camera & Mic Check-in
    case keepAwake = 7
    // Raw values 0 and 1 belonged to an older Downloads/Storage pair, and 13/14 to the notch pages this
    // roster no longer draws: Storage and Downloads left the notch for the Side Deck, whose own
    // `SideDeckTab.storage`/`.downloads` are the only pages that show them now. The retired values stay
    // absent so a stored notch layout cannot reintroduce a surface this build does not draw.

    var id: Int { rawValue }
    var navigationPage: NotchPage { self == .audioDeck || self == .calendar ? .home : self }

    var title: String {
        switch self {
        case .aiTracker: return String(localized: "AI Usage")
        case .audioDeck: return String(localized: "Music")
        case .home: return String(localized: "Home")
        case .smartHome: return String(localized: "Smart Home")
        case .shelf: return String(localized: "Shelf")
        case .calendar: return String(localized: "Calendar")
        case .peripherals: return String(localized: "Peripherals")
        case .studioHub: return "Studio Hub"
        case .teleprompter: return "Teleprompter"
        // Localised at the source: the title is rendered as data (`Text(page.title)`), so a bare literal
        // would ship English in every language — and the catalog gate reads it as an unreferenced key.
        case .cameraMirror: return String(localized: "Camera Mirror")
        case .keepAwake: return String(localized: "Keep Awake")
        }
    }

    var symbol: String {
        switch self {
        case .aiTracker: return "sparkles"
        case .audioDeck: return "music.note"
        case .home: return "house.fill"
        case .smartHome: return "lightbulb.fill"
        case .shelf: return "tray.fill"
        case .calendar: return "calendar"
        case .peripherals: return "airpodspro"
        case .studioHub: return "slider.horizontal.2.square"
        case .teleprompter: return "text.alignleft"
        case .cameraMirror: return "camera.viewfinder"
        case .keepAwake: return "cup.and.saucer.fill"
        }
    }

    /// Reads an optional page's enabled flag, defaulting to `true` when unset so all pages show by default.
    static func isEnabled(_ key: String, in defaults: UserDefaults = .standard) -> Bool {
        if key == "com.katikati.teleprompter.enabled" {
            return defaults.object(forKey: key) as? Bool ?? false
        }
        return defaults.object(forKey: key) as? Bool ?? true
    }

    static let teleprompterDefaultMigrationKey = "com.katikati.migration.teleprompterDefaultOff.v1"

    /// Fresh installs and untouched legacy installs both resolve off. The migration stamp means a later
    /// explicit opt-in is preserved. Existing explicit settings are not rewritten after the stamp is set.
    static func migrateTeleprompterDefaultOff(in defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: teleprompterDefaultMigrationKey) else { return }
        if defaults.object(forKey: "com.katikati.teleprompter.enabled") == nil {
            defaults.set(false, forKey: "com.katikati.teleprompter.enabled")
        } else if defaults.object(forKey: "com.katikati.teleprompter.enabled") as? Bool == true {
            defaults.set(false, forKey: "com.katikati.teleprompter.enabled")
        }
        defaults.set(true, forKey: teleprompterDefaultMigrationKey)
    }

    /// The pages in paging order. All pages show by default unless switched off or hidden.
    static func visible(teleprompter: Bool = false, mirror: Bool = true,
                        layout: NotchPageLayout = .stored) -> [NotchPage] {
        layout.apply(allCases.filter { page in
            switch page {
            case .audioDeck, .calendar: return false
            case .teleprompter: return teleprompter
            case .cameraMirror: return mirror
            default: return true
            }
        })
    }

    func next(wrap: Bool = true, teleprompter: Bool = false, mirror: Bool = true) -> NotchPage {
        let all = Self.visible(teleprompter: teleprompter, mirror: mirror)
        guard let index = all.firstIndex(of: self) else { return all[0] }
        if index + 1 < all.count { return all[index + 1] }
        return wrap ? all[0] : self
    }

    func previous(wrap: Bool = true, teleprompter: Bool = false, mirror: Bool = true) -> NotchPage {
        let all = Self.visible(teleprompter: teleprompter, mirror: mirror)
        guard let index = all.firstIndex(of: self) else { return all[0] }
        if index > 0 { return all[index - 1] }
        return wrap ? all[all.count - 1] : self
    }
}

/// 51c: the owner's page order and hidden pages, stored as "order|hidden" (raw values, comma separated).
struct NotchPageLayout: Equatable, Sendable {
    static let defaultsKey = "com.katikati.notch.pageOrder"
    static var stored: NotchPageLayout { NotchPageLayout(raw: UserDefaults.standard.string(forKey: defaultsKey) ?? "") }

    /// Always a permutation of every page: unknown or repeated values are dropped, missing pages appended.
    private(set) var order: [NotchPage]
    var hidden: Set<NotchPage>

    init(order: [NotchPage] = NotchPage.allCases, hidden: Set<NotchPage> = []) {
        var seen = Set<NotchPage>()
        self.order = (order + NotchPage.allCases).filter { seen.insert($0).inserted }
        self.hidden = hidden
    }

    init(raw: String) {
        func pages(_ part: Substring) -> [NotchPage] { part.split(separator: ",").compactMap { Int($0).flatMap(NotchPage.init(rawValue:)) } }
        let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(order: parts.first.map(pages) ?? [], hidden: Set(parts.count > 1 ? pages(parts[1]) : []))
    }

    var raw: String { order.map { String($0.rawValue) }.joined(separator: ",") + "|" + hidden.map { String($0.rawValue) }.sorted().joined(separator: ",") }

    /// The pages reordered and minus the hidden ones. Never empty while `pages` is not: when every page is
    /// hidden the notch is switched off by the settings, and the gallery must still have a page to stand on.
    func apply(_ pages: [NotchPage]) -> [NotchPage] {
        let sorted = pages.sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }
        let shown = sorted.filter { !hidden.contains($0) }
        return shown.isEmpty ? sorted : shown
    }
}

/// +1 when paging forward, -1 when paging back. Used for directional slide transitions
/// so a swipe/header/dot jump animates the way the pointer moved.
enum NotchPageDirection {
    static func between(from: NotchPage, to: NotchPage, visible: [NotchPage]) -> Int {
        guard let a = visible.firstIndex(of: from), let b = visible.firstIndex(of: to), a != b else { return 1 }
        // Wrap jumps (last -> first, first -> last) keep the swipe's wrap direction.
        if a == visible.count - 1, b == 0 { return 1 }
        if a == 0, b == visible.count - 1 { return -1 }
        return b > a ? 1 : -1
    }
}

/// Dynamic context-aware default page resolver.
enum NotchPagingPolicy {
    static let pinnedDefaultPageKey = "com.katikati.notch.defaultPage"

    static func storedPinnedPage(_ defaults: UserDefaults = .standard) -> NotchPage? {
        guard let raw = defaults.object(forKey: pinnedDefaultPageKey) as? Int, raw >= 0 else { return nil }
        return NotchPage(rawValue: raw)
    }

    static func defaultPage(
        aiTurnActive: Bool,
        userPinnedPage: NotchPage? = nil,
        usesBoringHome: Bool = false,
        frontmostBundleID: String? = nil,
        contextualRules: [ContextualPageRule] = ContextualPagePolicy.defaults
    ) -> NotchPage {
        if let pinned = userPinnedPage { return pinned.navigationPage }
        if let raw = frontmostBundleID.flatMap({ ContextualPagePolicy.page(for: $0, rules: contextualRules) }),
           let page = NotchPage(rawValue: raw) { return page.navigationPage }
        if usesBoringHome { return .home }
        if aiTurnActive { return .aiTracker }
        return .home
    }
}

/// Pure Companion State policy:
/// When Notch is active / expanded, the dock capsule auto-hides or dims to avoid visual duplication.
enum NotchDockCompanionPolicy {
    static func shouldHideDockCapsule(notchExpanded: Bool, dockCompanionAutoHide: Bool = true) -> Bool {
        dockCompanionAutoHide && notchExpanded
    }
}

/// Wheel and trackpad input accumulator for horizontal page stepping.
struct NotchSectionScroll: Sendable {
    static let firstStep: Double = 24.0
    static let pageStep: Double = 60.0
    static let sequenceGap: TimeInterval = 0.35

    private var distance: Double = 0.0
    private var direction: Int = 0
    private var stepped: Bool = false
    private var lastTimestamp: TimeInterval?

    /// Steps to move across pages; positive = forward (next), negative = backward (previous).
    mutating func steps(
        deltaX: Double,
        timestamp: TimeInterval,
        precise: Bool,
        hasPhase: Bool,
        began: Bool,
        ended: Bool,
        momentum: Bool
    ) -> Int {
        guard deltaX.isFinite, timestamp.isFinite else { self = Self(); return 0 }
        if momentum { return 0 }
        if ended { self = Self(); return 0 }
        guard precise else {
            self = Self()
            return deltaX == 0 ? 0 : (deltaX < 0 ? 1 : -1)
        }
        if began || lastTimestamp.map({ timestamp < $0 || (!hasPhase && timestamp - $0 > Self.sequenceGap) }) == true {
            self = Self()
        }
        lastTimestamp = timestamp
        if deltaX != 0 {
            let incomingDirection = deltaX < 0 ? 1 : -1
            if direction != 0, direction != incomingDirection { distance = 0; stepped = false }
            direction = incomingDirection
        }
        distance += deltaX
        var steps = 0
        let threshold = stepped ? Self.pageStep : Self.firstStep
        while abs(distance) >= threshold {
            distance = distance > 0 ? distance - threshold : distance + threshold
            stepped = true
            steps += 1
        }
        return direction * steps
    }
}

/// Custom content travels separately from the built-in navigation roster and its saved deep links.
struct NotchWidgetPages: Codable, Equatable, Sendable {
    struct Page: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        var name: String
        var widgets: [String]
    }

    static let defaultsKey = "com.katikati.notch.widgetPages"
    static let catalog: [FunNotchTileKind] = [
        .nowPlaying, .mediaScrubber, .calendar, .weather, .notes, .battery, .clipboard,
        .quickActions, .systemStats, .mirror, .timer, .nextEvent, .diskSpace,
        .wifi, .devices, .agents, .recentShelf
    ]
    static let pageLimit = 20
    static let widgetLimit = 12
    static let byteLimit = 192_000

    private let version = 1
    var pages: [Page] = []
    var homeID: UUID?
    var dockID: UUID?
    var hiddenIDs: Set<UUID> = []

    private enum CodingKeys: String, CodingKey { case version, pages, homeID, dockID, hiddenIDs }

    var visiblePages: [Page] { pages.filter { !hiddenIDs.contains($0.id) } }
    var home: Page? { visiblePages.first { $0.id == homeID && !$0.widgets.isEmpty } }
    var dock: Page? { visiblePages.first { $0.id == dockID && Self.canUseInDock($0) } }

    mutating func movePage(_ id: UUID, by offset: Int) {
        guard offset == -1 || offset == 1, let index = pages.firstIndex(where: { $0.id == id }),
              pages.indices.contains(index + offset) else { return }
        pages.swapAt(index, index + offset)
    }

    @discardableResult
    mutating func moveWidget(_ widget: String, to target: String, in pageID: UUID) -> Bool {
        guard widget != target, let page = pages.firstIndex(where: { $0.id == pageID }),
              let source = pages[page].widgets.firstIndex(of: widget),
              let destination = pages[page].widgets.firstIndex(of: target) else { return false }
        let item = pages[page].widgets.remove(at: source)
        pages[page].widgets.insert(item, at: destination)
        return true
    }

    static func supportsDock(_ kind: FunNotchTileKind) -> Bool {
        switch kind {
        case .nowPlaying, .mediaScrubber, .calendar, .weather, .battery, .clipboard, .systemStats, .timer, .nextEvent, .diskSpace, .wifi:
            return true
        default:
            return false
        }
    }

    static func canUseInDock(_ page: Page) -> Bool {
        !page.widgets.isEmpty && page.widgets.allSatisfy {
            kind(for: $0).map(supportsDock) ?? isWijetiID($0)
        }
    }

    static func isWijetiID(_ id: String) -> Bool {
        id.hasPrefix("wijeti.") && id.utf8.count > "wijeti.".utf8.count && id.utf8.count <= 160
    }

    static func wijetiCatalog(_ state: WijetiBridgeState?, peerIsRunning: Bool) -> [String: InlineWidgetKind] {
        guard peerIsRunning, let state, state.schemaVersion == BridgeContract.schemaVersion else { return [:] }
        var result: [String: InlineWidgetKind] = [:]
        for widget in state.widgets {
            let id = "wijeti." + widget.id
            if isWijetiID(id), let kind = widget.inlineKind {
                result[id] = kind
            }
        }
        return result
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .version) == version else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: values, debugDescription: "Unsupported page version")
        }
        let storedPages = try values.decode([Page].self, forKey: .pages)
        guard storedPages.count <= Self.pageLimit,
              Set(storedPages.map(\.id)).count == storedPages.count,
              storedPages.allSatisfy({ page in
                  page.name.count <= 80 && !page.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && page.widgets.count <= Self.widgetLimit && Set(page.widgets).count == page.widgets.count
                      && page.widgets.allSatisfy { !$0.isEmpty && $0.utf8.count <= 160 }
              }) else {
            throw DecodingError.dataCorruptedError(forKey: .pages, in: values, debugDescription: "Invalid widget pages")
        }
        pages = storedPages
        let storedHidden = try values.decodeIfPresent(Set<UUID>.self, forKey: .hiddenIDs) ?? []
        hiddenIDs = storedHidden.intersection(storedPages.map(\.id))
        let storedHome = try values.decodeIfPresent(UUID.self, forKey: .homeID)
        homeID = storedPages.contains { $0.id == storedHome } ? storedHome : nil
        let storedDock = try values.decodeIfPresent(UUID.self, forKey: .dockID)
        dockID = storedPages.contains { $0.id == storedDock } ? storedDock : nil
    }

    static func decode(_ raw: String) -> Self? {
        guard !raw.isEmpty else { return Self() }
        guard raw.utf8.count <= byteLimit else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(raw.utf8))
    }

    func encoded() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        let raw = String(decoding: data, as: UTF8.self)
        return Self.decode(raw) == self ? raw : nil
    }

    static func kind(for widgetID: String) -> FunNotchTileKind? {
        catalog.first { id(for: $0) == widgetID }
    }

    static func id(for kind: FunNotchTileKind) -> String { "katikati.\(kind.rawValue)" }

    mutating func removePage(_ id: UUID) {
        pages.removeAll { $0.id == id }
        hiddenIDs.remove(id)
        if homeID == id { homeID = nil }
        if dockID == id { dockID = nil }
    }
}
