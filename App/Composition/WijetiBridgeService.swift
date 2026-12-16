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

    /// Where Dock II is, per display. Injected by `AppDelegate` because the panels live there;
    /// nil publishes an empty band list, which reads as "no dock" and changes nothing.
    var dockBandProvider: (() -> [DockBand])?
    /// The placement policy KatiKati's own desktop boxes run, published so Wijeti can show it and
    /// so both apps agree on the rules.
    var layoutProvider: (() -> WidgetLayoutPublication)?
    /// SideDeck, edge bar and desktop folder box clearance. Injected by `AppDelegate` because
    /// those panels live there; nil publishes an empty list.
    var clearanceBandProvider: (() -> [ClearanceBand])?
    /// The weather city and units KatiKati is showing, so Wijeti fetches the same place itself.
    var weatherPreferenceProvider: (() -> WeatherPreferenceSync?)?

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

    var inlineWidgets: [String: InlineWidgetKind] {
        let state = wijetiState
        let status = BridgePeer.status(
            of: state?.peer, expectedBundleID: BridgeContract.wijetiBundleID, isAlive: Self.isRunning
        )
        return NotchWidgetPages.wijetiCatalog(state, peerIsRunning: status == .running)
    }

    /// The strips Wijeti trims its widget work area with: the very same bands the desktop boxes
    /// are laid out against, so a box and a widget can never claim the same square of desktop.
    func dockBandsForPlacement() -> [DockBand] {
        dockBandProvider?() ?? []
    }

    /// Accents Wijeti published for the picture it painted, for a wallpaper-adaptive accent.
    var wallpaperAccentHexes: [String] {
        wijetiState?.wallpaper.accentHexes ?? []
    }

    var wallpaperLuminance: Double? {
        wijetiState?.wallpaper.luminance
    }

    var isScreenLocked: Bool {
        wijetiState?.isScreenLocked ?? false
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

    /// Taking the surface back. The originals captured at release are put back here, before the
    /// engine paints again — otherwise its first capture would record a Wijeti-painted frame as
    /// the user's own wallpaper.
    func reclaimWallpaper(from engine: WallpaperEngine) {
        let now = Date().timeIntervalSince1970
        guard handoff.beginReclaim(at: now) else {
            engine.resumeAfterReclaim()
            return
        }
        for (uuid, raw) in handoff.handoff.originalURLsByDisplayUUID {
            guard let url = URL(string: raw) else { continue }
            for screen in NSScreen.screens where Self.displayUUID(for: screen) == uuid {
                try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            }
        }
        handoff.finishReclaim(at: now)
        publish()
        engine.resumeAfterReclaim()
        NSLog("bridge: wallpaper reclaimed from Wijeti (%d display(s) restored)",
              handoff.displaysAwaitingRestore.count)
    }

    // MARK: - Live shared data

    /// Publishes once and observes delegation. No polling timer and no calendar retain: each app
    /// now fetches its own weather, media and calendar feeds.
    func startSharedDataFeed() {
        observeDelegation()
        publishLive()
    }

    /// The city and units KatiKati reads from the same defaults its Weather UI writes.
    static func liveWeatherPreferences(defaults: UserDefaults = .standard) -> WeatherPreferenceSync? {
        let state = WeatherService.shared.currentState
        guard !state.cityName.isEmpty else { return nil }
        let temp = TemperatureUnit(rawValue: defaults.string(forKey: WeatherUnits.temperatureKey) ?? "")
            ?? .celsius
        let wind = WindSpeedUnit(rawValue: defaults.string(forKey: WeatherUnits.windKey) ?? "")
            ?? .kmh
        return WeatherPreferenceSync(
            cityName: state.cityName,
            latitude: state.latitude,
            longitude: state.longitude,
            temperatureUnit: temp.rawValue,
            windUnit: wind.rawValue
        )
    }

    /// Weather, media and the next few events, from the services KatiKati already runs — no second
    /// network call, no second calendar or media daemon.
    func liveSharedData() -> SharedData {
        var data = SharedData()

        let weather = WeatherService.shared.currentState
        if !weather.cityName.isEmpty {
            data.weather = WeatherSnapshot(
                temperatureCelsius: weather.temperatureCelsius,
                symbol: weather.symbolName,
                condition: weather.conditionText,
                place: weather.cityName,
                units: "metric"
            )
        }

        let playing = NowPlayingService.shared.state
        if playing.title != nil || playing.isPlaying {
            data.nowPlaying = NowPlayingSnapshot(
                title: playing.title,
                artist: playing.artist,
                album: playing.album,
                isPlaying: playing.isPlaying,
                elapsed: playing.elapsed,
                duration: playing.duration
            )
        }

        data.calendarEvents = DockCalendarFeed.shared.upcoming.prefix(5).map { event in
            CalendarEventSnapshot(
                id: event.id,
                title: event.title,
                start: event.start.timeIntervalSince1970,
                end: event.end.timeIntervalSince1970,
                isAllDay: event.isAllDay,
                colorRGB: event.colorRGB
            )
        }
        return data
    }

    func publishLive() {
        let detail = Self.lockScreenDetail()
        let enabled = LockScreenMusicCardController.isEnabled
            || UserDefaults.standard.bool(forKey: LockScreenPrefs.calendarEnabledKey)
        publish(sharedData: liveSharedData(),
                lockScreen: LockScreenState(enabled: enabled, detail: detail))
    }

    static func lockScreenDetail() -> LockScreenDetail {
        let raw = UserDefaults.standard.string(forKey: LockScreenPrefs.calendarDetailKey) ?? ""
        let mode = LockScreenPrefs.detailMode(from: raw)
        return LockScreenDetail(rawValue: mode.rawValue) ?? .busyOnly
    }

    // MARK: - Delegation changes

    private var delegationObserver: NSObjectProtocol?

    func observeDelegation() {
        guard delegationObserver == nil else { return }
        delegationObserver = NotificationCenter.default.addObserver(
            forName: .surfaceDelegationChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileDelegation() }
        }
    }

    /// The one place that answers "who renders this surface now?". Cells, panels and cards are
    /// stopped and started here rather than in each settings row.
    func reconcileDelegation() {
        guard !CanvasOwnership.wijetiOwnsCanvas else {
            publishLive()
            return
        }
        if SurfaceDelegation.isDelegated(.wallpaper) {
            releaseWallpaper(from: WallpaperEngine.shared)
        } else {
            reclaimWallpaper(from: WallpaperEngine.shared)
        }

        if SurfaceDelegation.isDelegated(.lockScreen) {
            LockScreenMusicCardController.shared.stop()
        } else if LockScreenMusicCardController.isEnabled {
            LockScreenMusicCardController.shared.start()
        }

        publishLive()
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
            lockScreen: lock,
            dockBands: dockBandsForPlacement(),
            widgetLayout: layoutProvider?() ?? WidgetLayoutPublication(),
            clearanceBands: clearanceBandProvider?() ?? [],
            weatherPreferences: weatherPreferenceProvider?() ?? Self.liveWeatherPreferences()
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
