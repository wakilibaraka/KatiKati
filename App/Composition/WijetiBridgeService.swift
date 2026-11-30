import AppKit
import Foundation

/// KatiKati's side of the bridge: writes `katikati-state.json` and answers "is Wijeti there?".
///
/// Two rules are load-bearing and are enforced here rather than at the call sites:
/// * KatiKati never writes `wijeti-state.json`.
/// * A wallpaper release restores the user's pictures *before* it publishes, and publishes the
///   exact URLs that went back. Wijeti adopts those URLs and never captures the desktop itself.
@MainActor
final class WijetiBridgeService {
    static let shared = WijetiBridgeService()

    private let paths = BridgePaths.standard()
    private let defaults = UserDefaults.standard
    private(set) var handoff: WallpaperHandoffCoordinator
    private(set) var lastPublishedAt: Date?

    private init() {
        let stored = BridgeFile(url: paths.katiKatiState).read(KatiKatiBridgeState.self)?.wallpaperHandoff
        handoff = WallpaperHandoffCoordinator(handoff: stored ?? WallpaperHandoff())
    }

    // MARK: - Identity

    var peer: BridgePeer {
        BridgePeer(
            pid: ProcessInfo.processInfo.processIdentifier,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? BridgeContract.katiKatiBundleID,
            updatedAt: Date().timeIntervalSince1970
        )
    }

    /// `.notInstalled` when Wijeti has never written state, `.stopped` when its pid no longer
    /// belongs to Wijeti, `.running` otherwise. Never a stored flag.
    func wijetiStatus() -> BridgePeerStatus {
        let state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
        return BridgePeer.status(
            of: state?.peer,
            expectedBundleID: BridgeContract.wijetiBundleID,
            isAlive: Self.isRunning
        )
    }

    static func isRunning(pid: Int32, bundleIdentifier: String) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleIdentifier
    }

    var wijetiState: WijetiBridgeState? {
        BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
    }

    /// Accents Wijeti published for the picture it painted, for a wallpaper-adaptive accent.
    var wallpaperAccentHexes: [String] {
        wijetiState?.wallpaper.accentHexes ?? []
    }

    // MARK: - Wallpaper hand-off

    /// Restore, then publish. Called from `WallpaperEngine.start()` when the wallpaper is delegated.
    func releaseWallpaper(from engine: WallpaperEngine) {
        let now = Date().timeIntervalSince1970
        guard handoff.beginRelease(at: now) else { return }
        engine.restoreNow()
        let urls = Self.desktopPictureURLsByDisplayUUID()
        guard handoff.released(urls: urls, at: now) else { return }
        publish()
        NSLog("bridge: wallpaper released to Wijeti (%d display(s))", urls.count)
    }

    /// Wijeti claimed the surface: strip everything KatiKati was painting over the desktop too.
    @discardableResult
    func markWallpaperOwned() -> Bool {
        guard handoff.markOwned(at: Date().timeIntervalSince1970) else { return false }
        publish()
        return true
    }

    // MARK: - Publishing

    /// Writes the whole state file. `sharedData` is stored redacted: a lock surface must never be
    /// able to read a title the user asked to hide, even if it ignores its own detail setting.
    func publish(
        sharedData: SharedData = SharedData(),
        lockScreen: LockScreenState? = nil
    ) {
        let lock = lockScreen ?? LockScreenState(enabled: false, detail: .busyOnly)
        let state = KatiKatiBridgeState(
            peer: peer,
            delegatedSurfaces: SurfaceDelegation.bridgeSurfaces(defaults: defaults),
            wallpaperHandoff: handoff.handoff,
            sharedData: sharedData.redacted(for: lock.detail),
            lockScreen: lock
        )
        do {
            try BridgeFile(url: paths.katiKatiState).write(state)
        } catch {
            NSLog("bridge: could not write %@: %@", paths.katiKatiState.lastPathComponent,
                  String(describing: error))
            return
        }
        lastPublishedAt = Date()
        DistributedNotificationCenter.default().postNotificationName(
            BridgeContract.katiKatiChanged, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    // MARK: - Display identity

    /// The current desktop picture of every display, keyed the way the hand-off expects: CGDisplay
    /// UUID, because display names repeat across identical monitors.
    static func desktopPictureURLsByDisplayUUID() -> [String: String] {
        var urls: [String: String] = [:]
        for screen in NSScreen.screens {
            guard let uuid = displayUUID(for: screen),
                  let url = NSWorkspace.shared.desktopImageURL(for: screen)
            else { continue }
            urls[uuid] = url.absoluteString
        }
        return urls
    }

    static func displayUUID(for screen: NSScreen) -> String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?
                  .takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
