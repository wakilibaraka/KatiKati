import AppKit
import Combine
import CoreGraphics
import Foundation

/// KatiKati's side of the bridge: writes `katikati-state.json` and answers "is Wijeti there?".
///
/// Two rules are load-bearing and are enforced here rather than at the call sites:
/// * KatiKati never writes `wijeti-state.json`.
/// * A wallpaper release restores the user's pictures *before* it publishes, and publishes the
///   exact URLs that went back. Wijeti adopts those URLs and never captures the desktop itself.
@MainActor
final class WijetiBridgeService: ObservableObject {
    static let shared = WijetiBridgeService()

    private let paths = BridgePaths.standard()
    private let defaults = UserDefaults.standard
    private(set) var lastPublishedAt: Date?
    private var cancellables: Set<AnyCancellable> = []
    private var heartbeatTimer: Timer?
    private var screenLockObservers: [NSObjectProtocol] = []
    private var systemScreenLocked = false
    private var applyingRemoteWeather = false
    private let lastWijetiWeatherEditKey = "com.katikati.bridge.lastWijetiWeatherEdit"

    /// True while macOS is locked or a fresh Wijeti snapshot says the session is locked.
    /// Published so the notch, SideDeck, live feed and system monitor can all gate on one value.
    @Published private(set) var isScreenLocked = false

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

    private init() {}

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
        let state = rawWijetiState
        return BridgePeer.status(
            of: state?.peer,
            expectedBundleID: BridgeContract.wijetiBundleID,
            isAlive: Self.isRunning
        )
    }

    /// Connected (fresh + running), Degraded (running but stale snapshot), or Off.
    func connectionState(now: TimeInterval = Date().timeIntervalSince1970) -> BridgeConnectionState {
        BridgePeer.connectionState(
            of: rawWijetiState?.peer,
            expectedBundleID: BridgeContract.wijetiBundleID,
            isAlive: Self.isRunning,
            now: now
        )
    }

    static func isRunning(pid: Int32, bundleIdentifier: String) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleIdentifier
    }

    /// The file as written, used only for diagnostics and connection-state checks.
    private var rawWijetiState: WijetiBridgeState? {
        BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
    }

    /// Fresh snapshot from a running Wijeti. Dead pids and stale heartbeats read as nil, so old
    /// accents, lock flags, inline widgets and claimed surfaces stop affecting KatiKati.
    var wijetiState: WijetiBridgeState? {
        guard let state = rawWijetiState,
              BridgePeer.status(of: state.peer,
                                expectedBundleID: BridgeContract.wijetiBundleID,
                                isAlive: Self.isRunning) == .running,
              BridgeFreshness.isFresh(state.peer) else { return nil }
        return state
    }

    var inlineWidgets: [String: InlineWidgetKind] {
        NotchWidgetPages.wijetiCatalog(wijetiState, peerIsRunning: wijetiState != nil)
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

    // MARK: - Live shared data

    /// Publishes once and observes delegation. No polling timer and no calendar retain: each app
    /// now fetches its own weather, media and calendar feeds.
    func startSharedDataFeed() {
        installScreenLockObservers()
        startHeartbeat()
        publishLive()
        // Weather arrives after launch, and a units change lands in defaults: republish so Wijeti
        // gets the city and units that are actually on screen rather than the launch placeholder.
        WeatherService.shared.$currentState
            .removeDuplicates()
            .sink { [weak self] _ in self?.publishLive() }
            .store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                guard let self, !self.applyingRemoteWeather else { return }
                self.publishLive()
            }
            .store(in: &cancellables)
        DistributedNotificationCenter.default()
            .publisher(for: BridgeContract.wijetiChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshScreenLock()
                self.applyWijetiWeatherPreferencesIfNeeded()
            }
            .store(in: &cancellables)
    }

    // MARK: - Heartbeat and stale recovery

    private func startHeartbeat() {
        guard heartbeatTimer == nil else { return }
        let timer = Timer(timeInterval: BridgeContract.heartbeatInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.heartbeat() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    /// Keeps `peer.updatedAt` fresh without rewriting shared data or posting a change event.
    private func heartbeat() {
        if var state = BridgeFile(url: paths.katiKatiState).read(KatiKatiBridgeState.self) {
            state.peer = peer
            try? BridgeFile(url: paths.katiKatiState).write(state)
        } else {
            publishLive()
        }
        refreshScreenLock()
    }

    // MARK: - Screen lock (bridge flag + system fallback)

    private func installScreenLockObservers() {
        guard screenLockObservers.isEmpty else { return }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           let locked = session["CGSSessionScreenIsLocked"] as? Bool {
            systemScreenLocked = locked
        }
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            screenLockObservers.append(center.addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.systemScreenLocked = locked
                    self?.refreshScreenLock()
                }
            })
        }
        refreshScreenLock()
    }

    private func refreshScreenLock() {
        // The system lock wins even when Wijeti is closed or its file is stale.
        let locked = systemScreenLocked || (wijetiState?.isScreenLocked ?? false)
        if isScreenLocked != locked {
            isScreenLocked = locked
            NSLog("bridge: screen lock %@", locked ? "engaged" : "released")
        }
    }

    // MARK: - Weather preferences (two-way)

    /// Applies a user edit from Wijeti once, guarded by `editedAt`, then republishes KatiKati's
    /// authoritative snapshot so both apps settle on the same city and units.
    private func applyWijetiWeatherPreferencesIfNeeded() {
        guard !applyingRemoteWeather,
              let prefs = wijetiState?.weatherPreferences,
              let editedAt = prefs.editedAt,
              editedAt > defaults.double(forKey: lastWijetiWeatherEditKey) else { return }
        defaults.set(editedAt, forKey: lastWijetiWeatherEditKey)
        applyingRemoteWeather = true
        if let temp = prefs.temperatureUnit, TemperatureUnit(rawValue: temp) != nil {
            defaults.set(temp, forKey: WeatherUnits.temperatureKey)
        }
        if let wind = prefs.windUnit, WindSpeedUnit(rawValue: wind) != nil {
            defaults.set(wind, forKey: WeatherUnits.windKey)
        }
        if let latitude = prefs.latitude, let longitude = prefs.longitude {
            WeatherService.shared.adoptExternalLocation(
                cityName: prefs.cityName, latitude: latitude, longitude: longitude
            )
        }
        publishLive()
        applyingRemoteWeather = false
    }

    /// The city and units KatiKati reads from the same defaults its Weather UI writes.
    static func liveWeatherPreferences(defaults: UserDefaults = .standard) -> WeatherPreferenceSync? {
        let state = WeatherService.shared.currentState
        guard state.hasData, !state.cityName.isEmpty else { return nil }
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
        if weather.hasData, !weather.cityName.isEmpty {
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
        publish(sharedData: liveSharedData(),
                lockScreen: LockScreenState(enabled: false, detail: .busyOnly))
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
            delegatedSurfaces: [.wallpaper, .desktopWidgets, .lockScreen],
            wallpaperHandoff: WallpaperHandoff(phase: .ownedByWijeti),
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
