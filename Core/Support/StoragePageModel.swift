import Foundation

/// Phase 11.2 — the notch Storage page's capacity facts.
///
/// Built from the existing `DriveInventory` reader, so "available" is the same
/// `volumeAvailableCapacityForImportantUsage` figure the resting Disk Space chip prints. The page only
/// formats these numbers; it never re-derives free space from another source.
struct StorageVolumeCapacity: Identifiable, Equatable, Sendable {
    let mountPath: String
    let name: String
    let totalBytes: Int64
    let availableBytes: Int64
    let isRemovable: Bool

    var id: String { mountPath }

    init(volume: DriveVolume) {
        mountPath = volume.mountPath
        name = volume.name
        totalBytes = volume.totalBytes
        availableBytes = volume.freeBytes
        isRemovable = volume.isRemovable
    }

    init(mountPath: String, name: String, totalBytes: Int64, availableBytes: Int64,
         isRemovable: Bool = false) {
        self.mountPath = mountPath
        self.name = name
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.isRemovable = isRemovable
    }

    /// False when the volume published no capacity at all. The page says "Unavailable" rather than
    /// drawing a bar, because a zeroed total divided into anything would read as a full disk.
    var isAvailable: Bool { totalBytes > 0 }

    /// APFS can report purgeable space above the total, so the useful figure is clamped; a volume with
    /// nothing free stays at `total` instead of inventing negative used space.
    var usedBytes: Int64 { max(0, totalBytes - min(totalBytes, max(0, availableBytes))) }

    /// `nil` when capacity is unavailable — never 0, because an entirely free volume is a real empty bar.
    var usedFraction: Double? {
        guard isAvailable else { return nil }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }
}

/// The startup volume plus every other mounted local volume, in the order the system lists them.
struct StoragePageSnapshot: Equatable, Sendable {
    let startup: StorageVolumeCapacity?
    let others: [StorageVolumeCapacity]

    init(volumes: [DriveVolume], startupPath: String = "/") {
        var seen = Set<String>()
        let unique = volumes.filter { seen.insert($0.mountPath).inserted }
        startup = unique.first { $0.mountPath == startupPath }.map(StorageVolumeCapacity.init(volume:))
        others = unique
            .filter { $0.mountPath != startupPath }
            .map(StorageVolumeCapacity.init(volume:))
    }

    init(startup: StorageVolumeCapacity?, others: [StorageVolumeCapacity]) {
        self.startup = startup
        self.others = others
    }
}

/// What the notch shows about the shared scan. The view localizes these facts; nothing here decides
/// wording, so the page and the Side Deck can describe the same run differently without disagreeing.
struct StorageScanSummary: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case idle, scanning, done }

    let phase: Phase
    let wasCancelled: Bool
    let fileCount: Int
    let developerCount: Int
    let accessLimited: Bool

    var hasResults: Bool { fileCount > 0 || developerCount > 0 }

    /// A cancelled run leaves its partial list on screen; the page labels it instead of hiding it.
    var isPartial: Bool { wasCancelled && hasResults }
}
