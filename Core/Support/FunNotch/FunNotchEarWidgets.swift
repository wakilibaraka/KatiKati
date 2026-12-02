import CoreGraphics
import Foundation

// FunNotch preset — the 13 ear widgets that sit either side of the camera cutout
// (`Sources/Views/NotchWidgets.swift` in `JoshuaT1105/FunNotch`, GPL-3.0; see NOTICE).
//
// Only the descriptor table and the fitting rule live here. Every value the
// widgets draw comes from a KatiKati service the view layer already owns, so this
// file starts no poller and opens no second copy of anything.

enum FunNotchEarSide: String, CaseIterable, Codable, Sendable {
    case leading, trailing
}

/// Exactly the thirteen FunNotch widgets, in their catalog order.
enum FunNotchEarWidget: String, CaseIterable, Codable, Sendable, Identifiable {
    case battery, clock, date, focusTimer, nextEvent, nowPlaying, cpu, memory, disk, weather, wifi, moonPhase, shelfCount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .battery: return String(localized: "Battery")
        case .clock: return String(localized: "Clock")
        case .date: return String(localized: "Date")
        case .focusTimer: return String(localized: "Focus Timer")
        case .nextEvent: return String(localized: "Next Event")
        case .nowPlaying: return String(localized: "Now Playing")
        case .cpu: return String(localized: "CPU")
        case .memory: return String(localized: "Memory")
        case .disk: return String(localized: "Disk")
        case .weather: return String(localized: "Weather")
        case .wifi: return String(localized: "Wi-Fi")
        case .moonPhase: return String(localized: "Moon Phase")
        case .shelfCount: return String(localized: "Shelf")
        }
    }

    var symbol: String {
        switch self {
        case .battery: return "battery.75"
        case .clock: return "clock"
        case .date: return "calendar"
        case .focusTimer: return "timer"
        case .nextEvent: return "calendar.badge.clock"
        case .nowPlaying: return "music.note"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .weather: return "cloud.sun.fill"
        case .wifi: return "wifi"
        case .moonPhase: return "moon.stars.fill"
        case .shelfCount: return "tray.full"
        }
    }

    /// Time and level read best on the left; status readouts stack on the right.
    var defaultSide: FunNotchEarSide {
        switch self {
        case .clock, .date, .nowPlaying, .nextEvent, .weather, .focusTimer: return .leading
        case .battery, .cpu, .memory, .disk, .wifi, .moonPhase, .shelfCount: return .trailing
        }
    }

    /// The narrowest this widget is ever allowed to be drawn, in points.
    var minimumWidth: CGFloat {
        switch self {
        case .clock, .battery: return 34
        case .date, .cpu, .memory, .disk, .wifi: return 40
        case .focusTimer, .weather, .moonPhase, .shelfCount: return 28
        case .nextEvent, .nowPlaying: return 52
        }
    }
}

struct FunNotchEarPlan: Equatable, Sendable {
    var leading: [FunNotchEarWidget] = []
    var trailing: [FunNotchEarWidget] = []

    var isEmpty: Bool { leading.isEmpty && trailing.isEmpty }
    var all: [FunNotchEarWidget] { leading + trailing }
}

enum FunNotchEarPlanner {
    /// Gap between two widgets on the same side.
    static let spacing: CGFloat = 6

    /// Fit the enabled widgets into the two budgets, dropping the ones that do not
    /// fit rather than clipping them into the camera. Order is stable, so the same
    /// settings always draw the same notch.
    static func plan(enabled: Set<FunNotchEarWidget>,
                     sides: [FunNotchEarWidget: FunNotchEarSide] = [:],
                     leadingBudget: CGFloat,
                     trailingBudget: CGFloat) -> FunNotchEarPlan {
        var plan = FunNotchEarPlan()
        var leadingUsed: CGFloat = 0
        var trailingUsed: CGFloat = 0

        for widget in FunNotchEarWidget.allCases where enabled.contains(widget) {
            let side = sides[widget] ?? widget.defaultSide
            switch side {
            case .leading:
                let needed = widget.minimumWidth + (plan.leading.isEmpty ? 0 : spacing)
                guard leadingUsed + needed <= leadingBudget else { continue }
                leadingUsed += needed
                plan.leading.append(widget)
            case .trailing:
                let needed = widget.minimumWidth + (plan.trailing.isEmpty ? 0 : spacing)
                guard trailingUsed + needed <= trailingBudget else { continue }
                trailingUsed += needed
                plan.trailing.append(widget)
            }
        }
        return plan
    }

    /// Every widget switched on and sorted by its default side — the shipped state.
    static var allEnabled: Set<FunNotchEarWidget> { Set(FunNotchEarWidget.allCases) }
}

/// Rules the FunNotch shell must obey that are cheap to state and assert.
enum FunNotchEarPolicy {
    /// A closed notch may never reserve more than this much vertical space, or a
    /// non-activating panel starts sitting over app toolbars.
    static let maxClosedHeight: CGFloat = 60

    static func fitsClosedNotch(height: CGFloat) -> Bool { height <= maxClosedHeight }

    /// Animated content (pixel weather, spectrum, wattage meter) runs only while
    /// the notch is open and motion is welcome; otherwise it is a still frame.
    static func shouldAnimate(isExpanded: Bool, reduceMotion: Bool) -> Bool {
        isExpanded && !reduceMotion
    }
}

/// Moon phase as a 0…1 fraction of the synodic month, for the `.moonPhase` widget.
/// Pure arithmetic: a reference new moon plus the mean synodic month.
enum FunNotchMoon {
    /// 2000-01-06 18:14 UTC, a known new moon.
    static let referenceNewMoon: TimeInterval = 947_182_440
    static let synodicMonth: TimeInterval = 29.530588853 * 86_400

    static func phaseFraction(at date: Date) -> Double {
        let elapsed = date.timeIntervalSince1970 - referenceNewMoon
        let fraction = (elapsed / synodicMonth).truncatingRemainder(dividingBy: 1)
        return fraction < 0 ? fraction + 1 : fraction
    }

    /// 0 = new, 0.25 = first quarter, 0.5 = full, 0.75 = last quarter.
    static func symbolName(forPhase fraction: Double) -> String {
        switch fraction {
        case ..<0.0625, 0.9375...: return "moon.fill"
        case ..<0.1875: return "moonphase.waxing.crescent"
        case ..<0.3125: return "moonphase.first.quarter"
        case ..<0.4375: return "moonphase.waxing.gibbous"
        case ..<0.5625: return "moonphase.full.moon"
        case ..<0.6875: return "moonphase.waning.gibbous"
        case ..<0.8125: return "moonphase.last.quarter"
        default: return "moonphase.waning.crescent"
        }
    }
}
