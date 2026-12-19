import AppKit
import Combine
import Foundation

// NR-2a — the two default resting-notch anchors, with zero idle polling.
//
// Battery: `SystemStatusService` (IOKit power-source notifications), ref-counted by the resting view.
// Storage: one `volumeAvailableCapacityForImportantUsage` stat, refreshed only on events: first appear
// (launch), system wake, mount/unmount, Notch open/close (the resting view's appear/disappear), a download
// reaching a terminal state, and a Storage scan finishing. Never retains `DockTelemetryFeed` or
// `SystemMonitorController` and runs no timer.

@MainActor
final class NotchRestFeed: ObservableObject {
    static let shared = NotchRestFeed()

    @Published private(set) var freeBytes: UInt64?
    @Published private(set) var totalBytes: UInt64?
    @Published private(set) var battery: BatteryStatus = .noBattery

    private let status = SystemStatusService()
    private var holders = 0
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Shown by the resting view. First holder starts the observers; last one tears them down.
    func retain() {
        holders += 1
        guard holders == 1 else { return }
        start()
    }

    func release() {
        holders = max(0, holders - 1)
        guard holders == 0 else { return }
        stop()
    }

    private func start() {
        status.acquire()
        cancellables.insert(status.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] next in
                guard let self, next.battery != battery else { return }
                battery = next.battery
            })
        refreshStorage()

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshStorage() }
            }
            observers.append(token)
        }

        // Refresh only when a download finishes or fails, not on every progress tick.
        cancellables.insert(DownloadManagerService.shared.$items
            .receive(on: RunLoop.main)
            .map { items in items.reduce(0) { $0 + ($1.state.isTerminal ? 1 : 0) } }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.refreshStorage() })

        // One refresh when a Storage scan finishes.
        cancellables.insert(StorageScanService.shared.$state
            .receive(on: RunLoop.main)
            .map { $0 == .done }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] done in if done { self?.refreshStorage() } })
    }

    private func stop() {
        cancellables.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        status.release()
    }

    /// One on-demand stat. Publishes only when the value changed.
    func refreshStorage() {
        let url = URL(fileURLWithPath: "/")
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let raw = values?.volumeAvailableCapacityForImportantUsage else { return }
        let next = UInt64(max(0, raw))
        if next != freeBytes { freeBytes = next }
        let total = values?.volumeTotalCapacity.map { UInt64(max(0, $0)) }
        if total != totalBytes { totalBytes = total }
    }

    /// Claims for the two default anchors, in slot order.
    var anchorClaims: [NotchWingClaim] {
        var out: [NotchWingClaim] = []
        if let freeBytes { out.append(NotchRestAnchors.storageClaim(freeBytes: freeBytes)) }
        if let claim = NotchRestAnchors.batteryClaim(battery) { out.append(claim) }
        return out
    }
}
