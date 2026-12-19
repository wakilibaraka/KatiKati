import Foundation

// NR-2a — pure helpers for the two default resting anchors (Storage left, Battery right).
// Storage is a single `volumeAvailableCapacityForImportantUsage` read (see `NotchRestFeed`); Battery
// arrives event-driven from `SystemStatusService`. No timers, no AppKit here.

enum NotchStorageLevel: Equatable, Sendable {
    case normal, warning, critical
}

enum NotchRestAnchors {
    static let warningThreshold = 0.15
    static let criticalThreshold = 0.07

    /// Finder-style free space ("142 GB").
    static func freeSpaceText(bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    /// Short label for a wing that cannot fit the full value ("142G").
    static func compactFreeSpaceText(bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 10 { return "\(Int(gb.rounded()))G" }
        if gb >= 1 { return String(format: "%.1fG", gb) }
        return "\(Int((Double(bytes) / 1_048_576.0).rounded()))M"
    }

    /// Amber under 15 % free, red under 7 % free. A missing total (desktop/unknown) stays normal.
    static func storageLevel(freeBytes: UInt64, totalBytes: UInt64?) -> NotchStorageLevel {
        guard let totalBytes, totalBytes > 0 else { return .normal }
        let fraction = Double(freeBytes) / Double(totalBytes)
        if fraction < criticalThreshold { return .critical }
        if fraction < warningThreshold { return .warning }
        return .normal
    }

    static func storageClaim(freeBytes: UInt64) -> NotchWingClaim {
        NotchWingClaim(
            slot: .storage,
            symbol: "internaldrive",
            text: freeSpaceText(bytes: freeBytes),
            compactText: compactFreeSpaceText(bytes: freeBytes)
        )
    }

    /// Nil on a Mac without an internal battery (nothing to draw in the right wing).
    static func batteryClaim(_ battery: BatteryStatus) -> NotchWingClaim? {
        guard let level = battery.level else { return nil }
        return NotchWingClaim(slot: .battery, symbol: battery.symbolName, text: "\(level)%")
    }
}
