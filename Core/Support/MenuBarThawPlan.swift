import CoreGraphics
import Foundation

// TH-3a — the one menu bar setting the page reads.
//
// TH-3a also shipped a model of Thaw's sections, groups, profiles, reveal triggers, rehide policy and
// Zen mode. Nothing consumed it: the page never drew those switches (see the honesty pass in
// `Docs/Plans/THAW_NOTCH_HYBRID_PLAN.md`) and no engine read the values, so it was a set of names that
// promised behaviour that did not exist. It is deleted here. `MenuBarLaneProbe` and
// `MenuBarMetricGate` do read the clearance below, so that part stays.
//
// `MenuBarThawSettings` is still Codable and still keeps unknown keys out of its way: a blob written
// by the earlier model decodes into this one, because JSON decoding ignores fields the struct no
// longer has. `MenuBarThawPlanTests` pins that.

/// The settings the Menu Bar & Thaw page owns.
struct MenuBarThawSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = MenuBarThawSettings.currentSchemaVersion
    /// Whether KatiKati keeps its own status items clear of the notch and the island.
    var keepItemsClearOfNotch = true
    /// Points kept clear on each horizontal side of the no-go zone.
    var notchClearance: Double = Double(NotchExclusionGeometry.defaultClearance)

    /// The clearance slider's range, in points. It starts at Thaw's own notch gap and not below it:
    /// both apps must agree on how much of the bar is off limits (§7 of the hybrid plan).
    static let clearanceRange = Double(NotchExclusionGeometry.minimumClearance)...Double(NotchExclusionGeometry.maximumClearance)

    static func clampedClearance(_ points: Double) -> Double {
        guard points.isFinite else { return Double(NotchExclusionGeometry.defaultClearance) }
        return min(max(points, clearanceRange.lowerBound), clearanceRange.upperBound)
    }

    var resolvedClearance: Double { Self.clampedClearance(notchClearance) }

    /// Idempotent write: a value inside the range that matches the stored one writes nothing.
    @discardableResult
    mutating func setNotchClearance(_ points: Double) -> Bool {
        let next = Self.clampedClearance(points)
        guard next != notchClearance else { return false }
        notchClearance = next
        return true
    }
}

// MARK: - Storage

/// UserDefaults-backed store. Reads once, writes one JSON blob, and skips identical writes so a
/// Settings page that re-saves the same value does not touch disk.
struct MenuBarThawStore {
    static let defaultsKey = "com.katikati.menuBarThaw.settings"

    var defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> MenuBarThawSettings {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(MenuBarThawSettings.self, from: data)
        else { return MenuBarThawSettings() }
        return decoded
    }

    @discardableResult
    func save(_ settings: MenuBarThawSettings) -> Bool {
        if let existing = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(MenuBarThawSettings.self, from: existing),
           decoded == settings {
            return false
        }
        guard let data = try? JSONEncoder().encode(settings) else { return false }
        defaults.set(data, forKey: Self.defaultsKey)
        return true
    }
}
