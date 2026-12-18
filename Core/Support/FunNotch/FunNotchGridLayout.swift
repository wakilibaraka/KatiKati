import Foundation

// FunNotch preset — the composed home grid, ported from `JoshuaT1105/FunNotch`
// (`Sources/Core/HomeLayout.swift`, GPL-3.0; see NOTICE).
//
// FunNotch's grid is two rows whose tiles divide the row in proportion to their
// spans — "resize" is a wider span rather than a dragged pixel edge, which is the
// only gesture that works in a space this small. Everything here is Foundation
// only and dual-compiled, so the solver, the codec and the context rules are
// unit-tested instead of eyeballed.

/// Everything that can sit on the FunNotch home grid.
enum FunNotchTileKind: String, CaseIterable, Codable, Sendable {
    // Large tiles, at home in the top row.
    case nowPlaying, weather, calendar, mirror, agents, notes, timer
    // Compact tiles, at home in the bottom row.
    case quickActions, systemStats, battery, devices, focusStreak
    case recentShelf, clipboard, wifi, openApp, mediaScrubber, nextEvent, diskSpace
    case worldClock, devServers

    var title: String {
        switch self {
        case .nowPlaying: return String(localized: "Now Playing")
        case .weather: return String(localized: "Weather")
        case .calendar: return String(localized: "Calendar")
        case .mirror: return String(localized: "Camera Mirror")
        case .agents: return String(localized: "AI")
        case .notes: return String(localized: "Notes")
        case .timer: return String(localized: "Timer")
        case .quickActions: return String(localized: "Quick Actions")
        case .systemStats: return String(localized: "System")
        case .battery: return String(localized: "Battery")
        case .devices: return String(localized: "Devices")
        case .focusStreak: return String(localized: "Focus Streak")
        case .recentShelf: return String(localized: "Recent Files")
        case .clipboard: return String(localized: "Clipboard")
        case .wifi: return String(localized: "Wi-Fi")
        case .openApp: return String(localized: "Open App")
        case .mediaScrubber: return String(localized: "Media Scrubber")
        case .nextEvent: return String(localized: "Next Event")
        case .diskSpace: return String(localized: "Disk Space")
        case .worldClock: return String(localized: "World Clocks")
        case .devServers: return String(localized: "Dev Servers")
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .weather: return "cloud.sun.fill"
        case .calendar: return "calendar"
        case .mirror: return "person.crop.square"
        case .agents: return "sparkles"
        case .notes: return "note.text"
        case .timer: return "timer"
        case .quickActions: return "bolt.fill"
        case .systemStats: return "waveform.path.ecg"
        case .battery: return "battery.75"
        case .devices: return "airpods"
        case .focusStreak: return "flame.fill"
        case .recentShelf: return "tray.full"
        case .clipboard: return "doc.on.clipboard"
        case .wifi: return "wifi"
        case .openApp: return "app.badge"
        case .mediaScrubber: return "waveform"
        case .nextEvent: return "calendar.badge.clock"
        case .diskSpace: return "internaldrive"
        case .worldClock: return "globe"
        case .devServers: return "server.rack"
        }
    }

    /// Where a freshly added tile lands. Nothing stops it being moved to the other row.
    var naturalRow: Int {
        switch self {
        case .nowPlaying, .weather, .calendar, .mirror, .agents, .notes, .timer: return 0
        default: return 1
        }
    }

    var defaultSpan: Int {
        switch self {
        case .nowPlaying: return 6
        case .weather: return 5
        case .calendar: return 3
        case .agents: return 4
        case .notes, .timer: return 4
        case .mirror: return 2
        case .quickActions, .systemStats, .clipboard: return 2
        case .openApp: return 1
        case .mediaScrubber: return 3
        case .nextEvent: return 2
        default: return 2
        }
    }

    /// Below this a tile has nothing left to show but a label.
    var minimumSpan: Int {
        switch self {
        case .nowPlaying, .weather, .agents: return 3
        case .calendar, .notes, .timer, .clipboard, .mediaScrubber: return 2
        default: return 1
        }
    }

    /// Only "Open App" makes sense more than once: each points somewhere different.
    var allowsDuplicates: Bool { self == .openApp }
}

/// One tile on the grid.
struct FunNotchTile: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: FunNotchTileKind
    var row: Int
    var span: Int
    /// Path of the app to launch, for `.openApp`.
    var appPath: String?

    init(id: UUID = UUID(), kind: FunNotchTileKind, row: Int? = nil,
         span: Int? = nil, appPath: String? = nil) {
        self.id = id
        self.kind = kind
        self.row = row ?? kind.naturalRow
        self.span = max(span ?? kind.defaultSpan, kind.minimumSpan)
        self.appPath = appPath
    }

    /// `kind ␟ row ␟ span ␟ path` — the whole tile as one readable field.
    var encoded: String {
        [kind.rawValue, String(row), String(span), appPath ?? ""].joined(separator: "\u{1F}")
    }

    static func decode(_ raw: String) -> FunNotchTile? {
        let parts = raw.components(separatedBy: "\u{1F}")
        guard let kind = FunNotchTileKind(rawValue: parts.first ?? "") else { return nil }
        let row = parts.count > 1 ? Int(parts[1]) ?? kind.naturalRow : kind.naturalRow
        let span = parts.count > 2 ? Int(parts[2]) ?? kind.defaultSpan : kind.defaultSpan
        let path = parts.count > 3 && !parts[3].isEmpty ? parts[3] : nil
        return FunNotchTile(kind: kind, row: min(max(row, 0), 1), span: span, appPath: path)
    }
}

/// A situation the notch can have its own grid for.
///
/// Modelled as whole layouts rather than a condition per tile: "while media is
/// playing, show me this instead" is a different notch, not the same notch with
/// two things hidden — and editing it as a notch is far easier to reason about.
enum FunNotchLayoutCase: String, CaseIterable, Codable, Sendable, Identifiable {
    case standard, meetingSoon, mediaPlaying, focusActive, charging

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return String(localized: "Default")
        case .meetingSoon: return String(localized: "Before a meeting")
        case .mediaPlaying: return String(localized: "Media playing")
        case .focusActive: return String(localized: "Focus session")
        case .charging: return String(localized: "Charging")
        }
    }

    var symbol: String {
        switch self {
        case .standard: return "house"
        case .meetingSoon: return "video.fill"
        case .mediaPlaying: return "play.fill"
        case .focusActive: return "cup.and.saucer.fill"
        case .charging: return "bolt.fill"
        }
    }

    /// Checked in this order, so the most specific situation wins. A meeting
    /// beats music, because you are about to be on camera either way.
    static var priority: [FunNotchLayoutCase] {
        [.meetingSoon, .focusActive, .mediaPlaying, .charging]
    }
}

/// The one snapshot the context rules read. Built by the view layer from
/// KatiKati's existing services — nothing here starts a poller.
struct FunNotchContextState: Equatable, Sendable {
    var isPlaying = false
    var isCharging = false
    var isFocusActive = false
    /// Start and end of the next calendar item that carries a meeting link.
    var nextMeetingStart: Date?
    var nextMeetingEnd: Date?
    var now: Date = Date()

    static let idle = FunNotchContextState()
}

enum FunNotchContextResolver {
    /// How long before a video meeting the meeting layout takes over.
    static let meetingLeadTime: TimeInterval = 10 * 60
    /// How long after it ends the layout keeps the meeting on screen.
    static let meetingTrailTime: TimeInterval = 60 * 60

    static func isSatisfied(_ layoutCase: FunNotchLayoutCase, state: FunNotchContextState) -> Bool {
        switch layoutCase {
        case .standard:
            return true
        case .mediaPlaying:
            return state.isPlaying
        case .meetingSoon:
            return meetingIsImminent(state)
        case .focusActive:
            return state.isFocusActive
        case .charging:
            return state.isCharging
        }
    }

    /// A meeting already under way still counts; one that ended over an hour ago does not.
    static func meetingIsImminent(_ state: FunNotchContextState) -> Bool {
        guard let start = state.nextMeetingStart else { return false }
        let untilStart = start.timeIntervalSince(state.now)
        if untilStart > meetingLeadTime { return false }
        if let end = state.nextMeetingEnd, state.now.timeIntervalSince(end) > meetingTrailTime { return false }
        return untilStart > -meetingTrailTime
    }

    /// The most specific case that applies **and** the user has given a layout of
    /// its own. A case nobody customised is skipped rather than showing an empty notch.
    static func active(state: FunNotchContextState,
                       customised: Set<FunNotchLayoutCase>) -> FunNotchLayoutCase {
        for candidate in FunNotchLayoutCase.priority
        where isSatisfied(candidate, state: state) && customised.contains(candidate) {
            return candidate
        }
        return .standard
    }
}

/// The grid itself: two rows of tiles, and the geometry both the view and the
/// tests use to place them.
struct FunNotchGrid: Equatable, Sendable {
    var tiles: [FunNotchTile]

    init(tiles: [FunNotchTile]) { self.tiles = tiles }

    /// `kind ␞ kind …` — one preference string, readable in `defaults read`.
    var encoded: String {
        tiles.map(\.encoded).joined(separator: "\u{1E}")
    }

    init(encoded: String) {
        let tiles = encoded
            .components(separatedBy: "\u{1E}")
            .filter { !$0.isEmpty }
            .compactMap(FunNotchTile.decode)
        self.tiles = tiles.isEmpty ? Self.default.tiles : tiles
    }

    func tiles(inRow row: Int) -> [FunNotchTile] {
        tiles.filter { $0.row == row }
    }

    /// Proportional widths for one row. `available` is the row's content width with
    /// the inter-tile spacing already removed.
    static func widths(forRow tiles: [FunNotchTile], available: CGFloat) -> [(id: UUID, width: CGFloat)] {
        guard !tiles.isEmpty, available > 0 else { return [] }
        let total = tiles.reduce(0) { $0 + max($1.span, 1) }
        guard total > 0 else { return [] }
        var out: [(id: UUID, width: CGFloat)] = []
        var used: CGFloat = 0
        for (index, tile) in tiles.enumerated() {
            let share = CGFloat(max(tile.span, 1)) / CGFloat(total) * available
            // The last tile absorbs the rounding so the row never leaves a sliver.
            let width = index == tiles.count - 1 ? max(0, available - used) : share
            out.append((tile.id, width))
            used += width
        }
        return out
    }

    /// Clamp a tile after a resize: never below its kind's minimum span and never
    /// wider than the row it lives in.
    func resized(tileID: UUID, toSpan span: Int) -> FunNotchGrid {
        var next = tiles
        guard let index = next.firstIndex(where: { $0.id == tileID }) else { return self }
        let kind = next[index].kind
        let rowTotal = next.filter { $0.row == next[index].row }.reduce(0) { $0 + $1.span }
        let ceiling = max(kind.minimumSpan, rowTotal - (next[index].span - kind.minimumSpan))
        next[index].span = min(max(span, kind.minimumSpan), ceiling)
        return FunNotchGrid(tiles: next)
    }

    func removing(tileID: UUID) -> FunNotchGrid {
        FunNotchGrid(tiles: tiles.filter { $0.id != tileID })
    }

    /// `openApp` only: point the tile at the app the user picked.
    func settingAppPath(tileID: UUID, path: String) -> FunNotchGrid {
        var next = tiles
        guard let index = next.firstIndex(where: { $0.id == tileID }) else { return self }
        next[index].appPath = path
        return FunNotchGrid(tiles: next)
    }

    /// What the notch showed before the grid was configurable — the state
    /// "Reset" returns to.
    static var `default`: FunNotchGrid {
        FunNotchGrid(tiles: [
            FunNotchTile(kind: .nowPlaying, row: 0, span: 6),
            FunNotchTile(kind: .calendar, row: 0, span: 3),
            FunNotchTile(kind: .mirror, row: 0, span: 2),
            FunNotchTile(kind: .quickActions, row: 1, span: 2),
            FunNotchTile(kind: .systemStats, row: 1, span: 2),
            FunNotchTile(kind: .battery, row: 1, span: 2),
        ])
    }

    /// What a case starts as the first time the user gives it a layout of its own.
    static func starter(for layoutCase: FunNotchLayoutCase) -> FunNotchGrid {
        switch layoutCase {
        case .standard:
            return .default
        // Each situation owns a different question, so each starter is a different notch rather
        // than the default grid with one tile swapped: the meeting screen decides whether to join,
        // the media screen is the player, the focus screen is the dial and the day's note, and the
        // charging screen is the power drawer. No tile kind appears on two of these.
        case .meetingSoon:
            return FunNotchGrid(tiles: [
                FunNotchTile(kind: .calendar, row: 0, span: 7),
                FunNotchTile(kind: .mirror, row: 0, span: 4),
                FunNotchTile(kind: .nextEvent, row: 1, span: 6),
                FunNotchTile(kind: .quickActions, row: 1, span: 7),
            ])
        case .mediaPlaying:
            return FunNotchGrid(tiles: [
                FunNotchTile(kind: .nowPlaying, row: 0, span: 11),
                FunNotchTile(kind: .mediaScrubber, row: 1, span: 11),
            ])
        case .focusActive:
            return FunNotchGrid(tiles: [
                FunNotchTile(kind: .timer, row: 0, span: 11),
                FunNotchTile(kind: .notes, row: 1, span: 11),
            ])
        case .charging:
            return FunNotchGrid(tiles: [
                FunNotchTile(kind: .battery, row: 0, span: 6),
                FunNotchTile(kind: .devices, row: 0, span: 5),
                FunNotchTile(kind: .wifi, row: 1, span: 5),
                FunNotchTile(kind: .diskSpace, row: 1, span: 6),
            ])
        }
    }
}

/// Persistence for the grid and the context layouts. Keys are plain strings so a
/// store round-trip test can pin them without an App-layer store.
enum FunNotchLayoutStore {
    static let gridKey = "com.katikati.funnotch.grid"
    static let contextKey = "com.katikati.funnotch.contexts"
    static let contextEnabledKey = "com.katikati.funnotch.contextSwitchEnabled"

    /// `case=encodedGrid` pairs, `␝`-separated.
    static func encode(contexts: [FunNotchLayoutCase: FunNotchGrid]) -> String {
        FunNotchLayoutCase.allCases.compactMap { layoutCase in
            guard let grid = contexts[layoutCase] else { return nil }
            return "\(layoutCase.rawValue)=\(grid.encoded)"
        }.joined(separator: "\u{1D}")
    }

    static func decodeContexts(_ raw: String) -> [FunNotchLayoutCase: FunNotchGrid] {
        var out: [FunNotchLayoutCase: FunNotchGrid] = [:]
        for record in raw.components(separatedBy: "\u{1D}") where !record.isEmpty {
            let parts = record.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let layoutCase = FunNotchLayoutCase(rawValue: String(parts[0])) else { continue }
            out[layoutCase] = FunNotchGrid(encoded: String(parts[1]))
        }
        return out
    }

    static func grid(in defaults: UserDefaults = .standard) -> FunNotchGrid {
        guard let raw = defaults.string(forKey: gridKey), !raw.isEmpty else { return .default }
        return FunNotchGrid(encoded: raw)
    }

    static func contexts(in defaults: UserDefaults = .standard) -> [FunNotchLayoutCase: FunNotchGrid] {
        decodeContexts(defaults.string(forKey: contextKey) ?? "")
    }
}
