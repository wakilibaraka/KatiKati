import Foundation

/// Holds `wijeti://` URLs that arrive before the app can act on them.
///
/// A URL opened *at* launch is delivered while `applicationDidFinishLaunching` is still building the
/// desktop canvas, so there is no coordinator to add a widget to yet. Dropping that URL silently
/// makes a widget link work only when the app happens to be warm; queuing it until the canvas is up
/// makes cold and warm launches behave the same.
struct WijetiURLQueue {
    private(set) var pending: [URL] = []

    var isEmpty: Bool { pending.isEmpty }

    mutating func enqueue(_ url: URL) {
        pending.append(url)
    }

    /// Applies every queued URL in arrival order and empties the queue. `apply` returning false
    /// means the command itself was refused (unknown preset, delegated surface), not deferred —
    /// so it is dropped rather than re-queued, and one bad link cannot block the ones behind it.
    mutating func drain(_ apply: (URL) -> Bool) {
        let queued = pending
        pending.removeAll()
        for url in queued { _ = apply(url) }
    }
}
