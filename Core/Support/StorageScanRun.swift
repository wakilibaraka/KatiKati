import Foundation

/// Phase 11.2 — one explicitly started storage scan at a time, owned by the surface that started it.
///
/// The notch page and the Side Deck both read one `StorageScanService`; this gate is what keeps them from
/// cancelling each other's work and from applying a finished run's results after a cancel or a restart.
/// Pure so the rules are testable without a window, a timer or a filesystem.
struct StorageScanRunGate: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        let token: UUID
        let owner: UUID
    }

    private(set) var current: Run?

    var isScanning: Bool { current != nil }

    /// Starts a run unless one is already going. `nil` means the caller's request was refused, which is
    /// exactly what a second surface (or a second press) gets while another scan is live.
    mutating func begin(owner: UUID) -> UUID? {
        guard current == nil else { return nil }
        let run = Run(token: UUID(), owner: owner)
        current = run
        return run.token
    }

    /// Cancels only the run this owner started. A surface that merely opened while another one scanned
    /// still gets `false`, so closing it leaves the other surface's scan alone.
    mutating func cancel(owner: UUID) -> Bool {
        guard current?.owner == owner else { return false }
        current = nil
        return true
    }

    /// Ends a run from its own completion. A stale token (after cancel or a newer run) is refused.
    mutating func finish(token: UUID) -> Bool {
        guard current?.token == token else { return false }
        current = nil
        return true
    }

    /// Whether a callback carrying `token` still belongs to the run the service is showing.
    func isCurrent(token: UUID) -> Bool { current?.token == token }

    func isOwner(_ owner: UUID) -> Bool { current?.owner == owner }

    mutating func reset() { current = nil }
}
