import AppKit
import Combine
import SwiftUI
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Phase 10b-2 / DW-2 — paints the real desktop from the sun phase, the weather and the environment pin.
/// The user's original wallpaper (per screen) is captured before the first change, persisted, and restored on
/// disable / quit. On by default since DW-2: the wallpaper follows the clock and the local forecast with no
/// location prompt, no extra network call (it reads `WeatherService`'s state) and no idle CPU spin — one timer
/// armed for the next phase boundary, plus debounced re-applies on Space change, wake and display topology.
@MainActor
final class WallpaperEngine: ObservableObject {
    static let shared = WallpaperEngine()

    private struct Saved: Codable {
        var screenKey: String
        var url: String
        var scaling: Int?
        var allowClipping: Bool?
    }

    private static let savedKey = "com.katikati.wallpaper.original.v1"
    private static let systemCachePruneLock = NSLock()
    private static var lastSystemCachePruneDate: Date?
    private static let systemCachePruneInterval: TimeInterval = 6 * 3600
    private let defaults = UserDefaults.standard
    private var settings: AppSettingsStore?
    private weak var weather: WeatherService?
    private var cancellables = Set<AnyCancellable>()
    private var stateCancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var boundaryTimer: Timer?
    private var pendingRefresh: DispatchWorkItem?
    private var refreshTask: Task<Void, Never>?
    private var refreshRevision = 0
    private var musicRenderTask: Task<Void, Never>?
    private var musicRenderRevision = 0
    private var overlayCheckTask: Task<Void, Never>?
    private var overlayCheckRevision = 0
    private var lastApplied: [String: String] = [:]
    /// Bumped whenever a *forced* re-apply has to hand macOS a different file URL for the same picture.
    private var generation = 0
    private(set) var isRunning = false
    /// DW-10: the plan that last painted, so the overlay follows the same sky without re-planning.
    private var lastAtmosphere: SkyAtmosphere?
    private(set) var screenLocked = false
    private(set) var isAsleep = false
    private(set) var desktopCovered = false
    /// ML-2: one capture of the user's original is shared by every writer (weather plan + album art).
    private var lease = WallpaperLease()
    /// The track currently painted by the music source, so a repeat publish never re-renders.
    private(set) var musicArtworkKey: String?
    private var musicSurfaceObserver: NSObjectProtocol?

    /// The three accent hues of the picture currently on screen, as hex — what the dock accent samples when
    /// the user chooses Wallpaper-Adaptive. Published so the strip repaints when the wallpaper moves on.
    @Published private(set) var accentHexes: [String] = []

    private init() {}

    func configure(settings: AppSettingsStore, weather: WeatherService) {
        guard self.settings == nil else { return }
        self.settings = settings
        self.weather = weather
        // Every switch that changes the picture restarts it: on/off, the mode, the folder, the environment, and the
        // mood (Auto vs a lock). A mood change must repaint immediately, not wait for the next weather update.
        Publishers.CombineLatest4(settings.$wallpaperEnabled, settings.$wallpaperMode,
                                  settings.$wallpaperFolder, settings.$wallpaperTerrain)
            .combineLatest(settings.$wallpaperMood)
            .removeDuplicates { lhs, rhs in
                lhs.0.0 == rhs.0.0 && lhs.0.1 == rhs.0.1 && lhs.0.2 == rhs.0.2
                    && lhs.0.3 == rhs.0.3 && lhs.1 == rhs.1
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] combined, _ in
                guard let self else { return }
                if combined.0 { self.start() } else { self.stop() }
            }
            .store(in: &cancellables)
        // DW-10: turning Small Animation on or off re-evaluates the overlay immediately, without repainting the frame.
        // ML-2: the album-art source runs without the weather plan and shares the same capture.
        if MusicSurfaceConfig.isWallpaperEnabled {
            MusicWallpaperController.shared.start(service: DesktopWidgetServices.nowPlaying)
            DiscordPresence.shared.start(service: DesktopWidgetServices.nowPlaying)
            MusicMenuBarLyricsBridge.shared.start(service: DesktopWidgetServices.nowPlaying)
        }
        if LockScreenMusicCardController.isEnabled {
            LockScreenMusicCardController.shared.start()
        }
        // Settings / menu-bar switches post this; start or stop the opt-in card without polling.
        musicSurfaceObserver = NotificationCenter.default.addObserver(
            forName: MusicSurfaceConfig.didChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                if LockScreenMusicCardController.isEnabled {
                    LockScreenMusicCardController.shared.start()
                } else {
                    LockScreenMusicCardController.shared.stop()
                }
            }
        }
        settings.$wallpaperAnimate
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshOverlay() }
            .store(in: &cancellables)
    }

    // MARK: - Lifecycle

    private func start() {
        // Phase 2 hand-off: when the wallpaper belongs to Wijeti, restore the user's pictures,
        // publish them and stay out of the way. Restoring first is the contract — Wijeti adopts
        // those URLs and never captures the desktop itself.
        if SurfaceDelegation.isDelegated(.wallpaper, defaults: defaults) {
            WijetiBridgeService.shared.releaseWallpaper(from: self)
            return
        }
        if !isRunning {
            isRunning = true
            _ = acquireWallpaperLease(.weather)
            let center = NSWorkspace.shared.notificationCenter
            // Space switches, sleep/wake and display changes all drop a Space's desktop picture on macOS; each
            // is re-applied after a short debounce so a burst (dock → display → wake) paints once, not three times.
            // The Space switch is the only one the user can opt out of (its own settings row); wake and topology
            // changes always re-apply, because a display that came back has no picture at all until they do.
            observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard self?.settings?.wallpaperReapplyOnSpaceChange != false else { return }
                    self?.scheduleRefresh()
                }
            })
            observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.isAsleep = false
                    if WallpaperRefreshPolicy.shouldRefresh(forWake: true, isSleep: false) {
                        self.scheduleRefresh()
                    }
                    self.refreshOverlay()
                }
            })
            observers.append(center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isAsleep = true
                    self?.refreshOverlay()
                }
            })
            observers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshOverlay() }
            })
            // DW-10 pause points, all push notifications — no polling. The covered-desktop test runs only when the
            // desktop could have changed (activation, Space change, resize), not on a timer.
            observers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshOverlay() }
            })
            observers.append(NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshOverlay() }
            })
            for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
                distributedObservers.append(DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.screenLocked = locked; self?.refreshOverlay() }
                })
            }
            weather?.$currentState
                .map { $0.conditionFamily }
                .removeDuplicates()
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh(force: false) }
                .store(in: &stateCancellables)
        }
        lastApplied = [:]
        refresh(force: true)
        scheduleSystemWallpaperCachePruneIfDue()
    }

    /// Disable: put the original wallpaper back and stop everything.
    private func stop() {
        guard isRunning else { return }
        isRunning = false
        screenLocked = false
        teardown()
        WallpaperOverlay.shared.hide()
        _ = releaseWallpaperLease(.weather)
        accentHexes = []
    }

    /// App quit: restore, but leave the setting on so the next launch resumes.
    /// The surface came back from Wijeti: paint again if the user's own settings still ask for it.
    /// The coordinator restores the pre-hand-off pictures first, so the first capture here records
    /// the user's wallpaper rather than Wijeti's frame.
    func resumeAfterReclaim() {
        guard !SurfaceDelegation.isDelegated(.wallpaper, defaults: .standard) else { return }
        start()
    }

    func restoreForQuit() {
        guard isRunning || lease.isCaptured || musicArtworkKey != nil else { return }
        isRunning = false
        screenLocked = false
        teardown()
        WallpaperOverlay.shared.hide()
        lease.reset()
        musicArtworkKey = nil
        restoreOriginal()
    }

    /// Menu/Settings "Restore Wallpaper" without turning the feature off.
    func restoreNow() {
        lease.reset()
        musicArtworkKey = nil
        restoreOriginal()
        lastApplied = [:]
    }

    private func teardown() {
        boundaryTimer?.invalidate(); boundaryTimer = nil
        pendingRefresh?.cancel(); pendingRefresh = nil
        refreshTask?.cancel(); refreshTask = nil
        musicRenderTask?.cancel(); musicRenderTask = nil
        overlayCheckTask?.cancel(); overlayCheckTask = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedObservers = []
        stateCancellables = []
    }

    /// Coalesces the burst of notifications a single Space switch or wake produces into one paint.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.refresh(force: true) }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: - ML-2: shared wallpaper lease

    /// Captures once per lease chain. Adopts a capture a previous run left behind, so a crash cannot make
    /// the next launch treat album art as the user's wallpaper.
    private func acquireWallpaperLease(_ source: WallpaperSource) -> Bool {
        let mustCapture = lease.acquire(source)
        captureOriginalIfNeeded()
        if defaults.data(forKey: Self.savedKey) != nil { lease.adoptCapture() }
        return mustCapture
    }

    /// Restores only when the last holder leaves; otherwise asks the weather plan to repaint so the desktop
    /// never falls back to the user's original while another surface is still painting.
    @discardableResult
    private func releaseWallpaperLease(_ source: WallpaperSource) -> Bool {
        guard lease.release(source) else {
            if isRunning {
                lastApplied = [:]
                refresh(force: true)
            }
            return false
        }
        restoreOriginal()
        return true
    }

    // MARK: - ML-2: album-art wallpaper

    private func screenTargets() -> [(id: String, size: CGSize)] {
        NSScreen.screens.map { screen in
            let scale = max(screen.backingScaleFactor, 1)
            return (
                Self.screenKey(screen),
                CGSize(width: min(screen.frame.width * scale, 5120),
                       height: min(screen.frame.height * scale, 2880))
            )
        }
    }

    @discardableResult
    private func applyRendered(_ rendered: [(id: String, url: URL)], appliedValue: String, label: String) -> Bool {
        let screensByKey = Dictionary(NSScreen.screens.map { (Self.screenKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        var applied = false
        var changedSystemPicture = false
        for item in rendered {
            guard let screen = screensByKey[item.id] else { continue }
            if let current = NSWorkspace.shared.desktopImageURL(for: screen),
               current.standardizedFileURL == item.url.standardizedFileURL {
                lastApplied[item.id] = appliedValue
                applied = true
                continue
            }
            do {
                try NSWorkspace.shared.setDesktopImageURL(item.url, for: screen, options: [:])
                lastApplied[item.id] = appliedValue
                applied = true
                changedSystemPicture = true
            } catch {
                NSLog("WallpaperEngine: \(label) failed: \(error)")
            }
        }
        if changedSystemPicture {
            scheduleSystemWallpaperCachePruneIfDue()
        }
        return applied
    }

    func scheduleSystemWallpaperCachePruneIfDue(now: Date = Date()) {
        let shouldRun = Self.systemCachePruneLock.withLock {
            if let last = Self.lastSystemCachePruneDate,
               now.timeIntervalSince(last) < Self.systemCachePruneInterval {
                return false
            }
            Self.lastSystemCachePruneDate = now
            return true
        }
        guard shouldRun else { return }
        DispatchQueue.global(qos: .utility).async {
            let result = SystemWallpaperCache.pruneIfNeeded(now: now)
            if result.removedCount > 0 {
                NSLog("WallpaperEngine: pruned %d stale macOS wallpaper bitmap(s), freed %lld MB",
                      result.removedCount, result.freedBytes / 1_048_576)
            }
        }
    }

    nonisolated static func cacheStats() -> (totalBytes: Int64, fileCount: Int, reclaimableBytes: Int64) {
        let sys = SystemWallpaperCache.stats()
        var genBytes: Int64 = 0
        var genCount = 0
        if let dir = TerrainWallpaperRenderer.directory(),
           let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: []
           ) {
            for url in urls where WallpaperCache.isOwnRender(named: url.lastPathComponent) {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true {
                    genCount += 1
                    genBytes += Int64(max(0, values?.fileSize ?? 0))
                }
            }
        }
        return (sys.totalBytes + genBytes, sys.fileCount + genCount, sys.reclaimableBytes + genBytes)
    }

    nonisolated static func clearWallpaperCaches(keeping activeURLs: Set<URL>) -> SystemWallpaperCache.PruneResult {
        var removedCount = 0
        var freedBytes: Int64 = 0
        if let dir = TerrainWallpaperRenderer.directory() {
            let pngs = WallpaperCache.prune(in: dir, maximumBytes: 0, keeping: activeURLs)
            removedCount += pngs.count
            freedBytes += pngs.reduce(Int64(0)) { sum, url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return sum + Int64(max(0, size))
            }
        }
        let sys = SystemWallpaperCache.clearStale()
        removedCount += sys.removedCount
        freedBytes += sys.freedBytes
        return SystemWallpaperCache.PruneResult(
            removedCount: removedCount,
            freedBytes: freedBytes,
            remainingBytes: sys.remainingBytes
        )
    }

    /// Paints the artwork as the desktop picture for every screen: one cached file per track, one
    /// `setDesktopImageURL` per screen, no timer and no overlay. Returns false when nothing was applied.
    @discardableResult
    func applyMusicArtwork(_ data: Data, trackKey: String) -> Bool {
        guard !data.isEmpty, !trackKey.isEmpty else { return false }
        if !lease.holders.contains(.music) { _ = acquireWallpaperLease(.music) }
        let classic = MusicSurfaceConfig.isClassicBackdrop
        let style = MusicSurfaceConfig.wallpaperStyle()
        let screenSpecs = screenTargets()
        guard !screenSpecs.isEmpty else { return false }
        musicRenderTask?.cancel()
        musicRenderRevision &+= 1
        let rev = musicRenderRevision
        musicRenderTask = Task.detached(priority: .utility) { [weak self] in
            let palette = MusicArtworkPaletteCache.shared.palette(for: data)
            var rendered: [(id: String, url: URL)] = []
            for spec in screenSpecs {
                if Task.isCancelled { return }
                if let url = MusicWallpaperRenderer.materialize(
                    artwork: data, trackKey: trackKey, size: spec.size, blur: !classic,
                    style: style, palette: palette
                ) {
                    rendered.append((spec.id, url))
                }
            }
            guard !Task.isCancelled else { return }
            let finalRendered = rendered
            TerrainWallpaperRenderer.prune(keeping: Set(finalRendered.map(\.url)))
            await MainActor.run { [weak self] in
                guard let self, self.musicRenderRevision == rev, self.lease.holders.contains(.music) else { return }
                if self.applyRendered(finalRendered, appliedValue: "music-\(trackKey)", label: "music artwork") {
                    self.musicArtworkKey = trackKey
                    MusicWallpaperController.shared.handleRenderedArtworkURLs(finalRendered, trackKey: trackKey)
                }
            }
        }
        return true
    }

    /// Pause / stop / disable / quit: hand the desktop back (only the last holder actually restores).
    func clearMusicArtwork() {
        musicRenderTask?.cancel()
        musicRenderTask = nil
        musicRenderRevision &+= 1
        MusicWallpaperOverlay.shared.hide()
        guard musicArtworkKey != nil || lease.holders.contains(.music) else { return }
        musicArtworkKey = nil
        lastApplied = lastApplied.filter { !$0.value.hasPrefix("music-") }
        _ = releaseWallpaperLease(.music)
    }

    // MARK: - Apply

    private func refresh(force: Bool) {
        guard isRunning, let settings else { return }
        let now = Date()
        let state = weather?.currentState ?? .empty
        let times = state.sunTimes(on: now) ?? SunTimes(sunrise: nil, sunset: nil, polar: state.isNight ? .night : .day)
        let forced = WallpaperDebugOverride.parse(DebugSwitch.wallpaperPhase.value())
        let daylight = SolarDaylightEvaluator.sample(at: now, times: times)
        let mode = WallpaperMode(rawValue: settings.wallpaperMode) ?? .both
        let liveSky = mode == .time ? WallpaperSky.clear : WallpaperSky(state.conditionFamily)
        let locked = settings.wallpaperMoodValue.resolve(weather: liveSky, phase: daylight.phase.solarPhase)
        let phase = forced?.phase ?? locked.phase
        let sky = forced?.sky ?? locked.sky
        armTimer(after: now, times: times)

        let screenSpecs = screenTargets()
        // DW-13: every display gets its own scene. Auto/Terrain rotate the nature list, so a multi-display desk
        // shows a forest next to a river next to a mountain without the user configuring anything.
        let primaryScene = TerrainMimicCatalog.resolve(settings.wallpaperTerrainValue,
                                                       latitude: state.latitude, cityName: state.cityName)
        let displayScenes = TerrainMimicCatalog.scenes(for: settings.wallpaperTerrainValue,
                                                       latitude: state.latitude, cityName: state.cityName,
                                                       displayCount: screenSpecs.count)
        let environment = TerrainMimicCatalog.environment(scene: primaryScene, phase: phase, sky: sky)
        let atmosphere = SkyAtmosphere.plan(phase: phase, sky: sky, date: now, seed: Self.meteorSeed(scene: primaryScene),
                                            latitude: state.latitude, longitude: state.longitude)
        accentHexes = environment.accent.map { DockAccentColor(r: CGFloat($0.r), g: CGFloat($0.g), b: CGFloat($0.b)).hex }
        lastAtmosphere = atmosphere
        refreshOverlay()

        guard !lease.holders.contains(.music) else { return }
        let terrainKey = "terrain-\(primaryScene.rawValue)-\(phase.rawValue)-\(sky.rawValue)"
        let lastAppliedSnapshot = lastApplied
        let folder = settings.wallpaperFolder
        let lowPower = settings.wallpaperRespectLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled
        let currentGen = generation
        let lat = state.latitude
        let lon = state.longitude
        let activeScreenURLs = Set(NSScreen.screens.compactMap { NSWorkspace.shared.desktopImageURL(for: $0) })
        refreshTask?.cancel()
        refreshRevision &+= 1
        let rev = refreshRevision
        refreshTask = Task.detached(priority: .utility) { [weak self] in
            let custom = Self.pack(folder: folder)
            // A custom pack is the user's own artwork: one key for every display, exactly as before.
            let sharedKey = custom.isEmpty ? nil
                : WallpaperSelector.pick(phase: phase, sky: sky, mode: mode, available: Set(custom.keys))
            let useGeneration = WallpaperRefreshPolicy.nextGeneration(
                current: currentGen, force: force,
                keyAlreadyApplied: lastAppliedSnapshot.values.contains(sharedKey ?? terrainKey),
                lowPower: lowPower
            )
            var rendered: [(id: String, url: URL, key: String)] = []
            for (index, spec) in screenSpecs.enumerated() {
                if Task.isCancelled { return }
                let scene = displayScenes.isEmpty ? primaryScene : displayScenes[min(index, displayScenes.count - 1)]
                let key = sharedKey ?? "terrain-\(scene.rawValue)-\(phase.rawValue)-\(sky.rawValue)"
                if !force, lastAppliedSnapshot[spec.id] == key { continue }
                let screenEnvironment = index == 0 && scene == primaryScene
                    ? environment
                    : TerrainMimicCatalog.environment(scene: scene, phase: phase, sky: sky)
                let url = custom[key]?()
                    ?? TerrainWallpaperRenderer.materialize(
                        environment: screenEnvironment, atmosphere: atmosphere, key: key,
                        size: spec.size, generation: useGeneration,
                        latitude: lat, longitude: lon, date: now
                    )
                if let url { rendered.append((spec.id, url, key)) }
            }
            let finalRendered = rendered
            if !Task.isCancelled {
                TerrainWallpaperRenderer.prune(keeping: activeScreenURLs.union(finalRendered.map(\.url)))
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.isRunning, self.refreshRevision == rev,
                      !self.lease.holders.contains(.music) else { return }
                self.generation = useGeneration
                self.applyRendered(finalRendered.map { ($0.id, $0.url) }, appliedValue: sharedKey ?? terrainKey,
                                   label: "setDesktopImageURL")
                // Each display keeps its own scene key, so a later refresh only repaints a screen that changed.
                for item in finalRendered { self.lastApplied[item.id] = item.key }
            }
        }
    }

    /// One timer for the next sun-phase boundary; re-armed on every refresh. Not created when stopped.
    private func armTimer(after now: Date, times: SunTimes) {
        boundaryTimer?.invalidate()
        let fire = SolarPhaseResolver.nextBoundary(after: now, times: times)
        let timer = Timer(fire: fire.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh(force: false) }
        }
        RunLoop.main.add(timer, forMode: .common)
        boundaryTimer = timer
    }

    // MARK: - Original wallpaper

    private func captureOriginalIfNeeded() {
        // A persisted capture means a previous run changed the wallpaper and never restored (crash): keep it.
        guard defaults.data(forKey: Self.savedKey) == nil else { return }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let generated = WallpaperCache.generatedDirectory(in: base)
        let originals = WallpaperCache.originalsDirectory(in: base)
        let saved: [Saved] = NSScreen.screens.compactMap { screen in
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
            let options = NSWorkspace.shared.desktopImageOptions(for: screen)
            let key = Self.screenKey(screen)
            let persistent = WallpaperOriginalArchive.preserve(
                url, screenKey: key, generatedDirectory: generated, originalsDirectory: originals
            )
            return Saved(screenKey: key, url: persistent.absoluteString,
                         scaling: (options?[.imageScaling] as? NSNumber)?.intValue,
                         allowClipping: (options?[.allowClipping] as? NSNumber)?.boolValue)
        }
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.savedKey)
    }

    private func restoreOriginal() {
        guard let data = defaults.data(forKey: Self.savedKey),
              let saved = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        var restoredKeys = Set<String>()
        for screen in NSScreen.screens {
            let key = Self.screenKey(screen)
            guard let item = saved.first(where: { $0.screenKey == key }),
                  let url = URL(string: item.url),
                  WallpaperOriginalArchive.isRestorable(url) else { continue }
            var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let s = item.scaling, let scaling = NSImageScaling(rawValue: UInt(s)) { options[.imageScaling] = scaling.rawValue }
            if let c = item.allowClipping { options[.allowClipping] = c }
            if (try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)) != nil {
                restoredKeys.insert(key)
            }
        }
        let remaining = saved.filter { !restoredKeys.contains($0.screenKey) }
        if remaining.isEmpty {
            defaults.removeObject(forKey: Self.savedKey)
        } else if let encoded = try? JSONEncoder().encode(remaining) {
            defaults.set(encoded, forKey: Self.savedKey)
        }
        if let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            WallpaperOriginalArchive.prune(
                keeping: Set(remaining.compactMap { URL(string: $0.url) }),
                in: WallpaperCache.originalsDirectory(in: base)
            )
        }
    }

    /// DW-10: one guard decision per event, never per frame. Inactive hides the window *and* removes its animations.
    private func refreshOverlay() {
        overlayCheckTask?.cancel()
        overlayCheckRevision &+= 1
        guard isRunning, let atmosphere = lastAtmosphere, let settings else {
            WallpaperOverlay.shared.hide()
            MusicWallpaperController.shared.syncOverlayMotion()
            return
        }
        // A probe pins the overlay so its presence is a fact of the build, not of the desk: no desktop-coverage
        // sampling, no Reduce Motion, no Low Power, no lingering lock state.
        switch DebugSwitch.wallpaperOverlay.value() {
        case "on":
            desktopCovered = false
            WallpaperOverlay.shared.update(atmosphere: atmosphere, active: true)
            MusicWallpaperController.shared.syncOverlayMotion()
            return
        case "off":
            desktopCovered = false
            WallpaperOverlay.shared.hide()
            MusicWallpaperController.shared.syncOverlayMotion()
            return
        default:
            break
        }
        let forcedPause = DebugSwitch.wallpaperAnimate.value() == "pause"
        let isEnabled = settings.wallpaperAnimate
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled || forcedPause
        let locked = screenLocked || isAsleep
        guard WallpaperMotionGuard.isActive(
            isEnabled: isEnabled,
            reduceMotion: reduceMotion,
            lowPower: lowPower,
            screenLocked: locked,
            desktopCovered: false
        ) else {
            desktopCovered = false
            WallpaperOverlay.shared.hide()
            MusicWallpaperController.shared.syncOverlayMotion()
            return
        }
        // MD-3: the overlay follows the display the pointer is on, not the menu-bar display.
        guard let screenFrame = CursorPopoverGeometry.screen()?.frame else {
            desktopCovered = false
            WallpaperOverlay.shared.update(atmosphere: atmosphere, active: true)
            MusicWallpaperController.shared.syncOverlayMotion()
            return
        }
        let rev = overlayCheckRevision
        overlayCheckTask = Task.detached(priority: .utility) { [weak self] in
            let covered = Self.isDesktopCovered(in: screenFrame)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.overlayCheckRevision == rev, self.isRunning,
                      let currentAtmosphere = self.lastAtmosphere else { return }
                self.desktopCovered = covered
                let active = WallpaperMotionGuard.isActive(
                    isEnabled: isEnabled, reduceMotion: reduceMotion,
                    lowPower: lowPower, screenLocked: self.screenLocked || self.isAsleep,
                    desktopCovered: covered
                )
                WallpaperOverlay.shared.update(atmosphere: currentAtmosphere, active: active)
                MusicWallpaperController.shared.syncOverlayMotion()
            }
        }
    }

    /// Is a normal app window covering ≥ 98 % of the main screen? Sampled on a 20×20 grid off `@MainActor`.
    nonisolated private static func isDesktopCovered(in screenFrame: CGRect) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        var rects: [CGRect] = []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            if rect.intersects(screenFrame) { rects.append(rect) }
        }
        guard !rects.isEmpty else { return false }
        var hits = 0
        for column in 0..<20 {
            for row in 0..<20 {
                let point = CGPoint(x: screenFrame.minX + screenFrame.width * (CGFloat(column) + 0.5) / 20,
                                    y: screenFrame.minY + screenFrame.height * (CGFloat(row) + 0.5) / 20)
                if rects.contains(where: { $0.contains(point) }) { hits += 1 }
            }
        }
        return Double(hits) / 400 >= WallpaperMotionGuard.coveredFraction
    }

    /// A fixed per-scene seed: the meteor is the only seeded part of the plan, and it must not change between two
    /// renders of the same night (the cache key would churn every refresh).
    private static func meteorSeed(scene: WallpaperScene) -> UInt64 {
        switch scene {
        case .city: return 0x51D3
        case .countryside, .grass: return 0x2A11
        case .alpine, .mountain: return 0x7E57
        case .coast, .river: return 0x0CE4
        case .forest: return 0x7E57_0F01
        case .hill: return 0x2A11_4C02
        case .plain: return 0x3B02_9A11
        case .flower: return 0x4F1A_2E03
        }
    }

    /// MD-2 / M5: per-display wallpaper identity is the EDID UUID, like every other per-display
    /// store. `CGDirectDisplayID` changes when the monitor comes back on another port, which used to
    /// repaint a display that had already been given its own picture. The numeric id stays as a
    /// fallback for a display with no UUID, and `lastApplied` is memory-only, so nothing stale is
    /// carried across a relaunch.
    private static func screenKey(_ screen: NSScreen) -> String {
        if let uuid = DisplayIdentity.uuidString(for: screen), !uuid.isEmpty { return uuid }
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? screen.localizedName
    }

    // MARK: - Packs

    /// key → lazily produced file URL, from a custom folder only. Empty when no folder is set (then the built-in
    /// scenes are painted by `TerrainWallpaperRenderer`), so a missing folder can never shadow the built-in look.
    nonisolated private static func pack(folder: String) -> [String: () -> URL?] {
        // If the user has set a custom folder, only show that folder's contents (existing behaviour).
        if !folder.isEmpty {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [:] }
            var result: [String: () -> URL?] = [:]
            for file in files where ["jpg", "jpeg", "png", "heic"].contains((file as NSString).pathExtension.lowercased()) {
                let key = ((file as NSString).deletingPathExtension).lowercased()
                result[key] = { URL(fileURLWithPath: folder).appendingPathComponent(file) }
            }
            for (alias, canonical) in WallpaperSelector.skyPackAliases where result[canonical] != nil {
                result[alias] = result[canonical]
            }
            return result
        }
        // No custom folder: check for built-in packs.
        // The Aesthetic pack lives alongside the Sky pack.
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return [:] }
        let aestheticDir = base.appendingPathComponent("KatiKati/Wallpapers/Aesthetic", isDirectory: true)
        var result: [String: () -> URL?] = [:]
        do {
            let files = try FileManager.default.contentsOfDirectory(atPath: aestheticDir.path)
            for file in files where ["jpg", "jpeg", "png", "heic"].contains((file as NSString).pathExtension.lowercased()) {
                let key = ((file as NSString).deletingPathExtension).lowercased()
                let url = aestheticDir.appendingPathComponent(file)
                result[key] = { url }
            }
            // Map aliases so phase/sky lookups find the aesthetic files
            for (alias, canonical) in WallpaperSelector.skyPackAliases where result[canonical] != nil {
                result[alias] = result[canonical]
            }
        } catch {
            // If we cannot read the aesthetic directory, fall through to terrain key only.
        }
        // Also add the Sky pack so the built-in scenes still work
        let skyDir = WallpaperCache.skyPackDirectory(in: base)
        do {
            let files = try FileManager.default.contentsOfDirectory(atPath: skyDir.path)
            for file in files where ["jpg", "jpeg", "png", "heic"].contains((file as NSString).pathExtension.lowercased()) {
                let key = ((file as NSString).deletingPathExtension).lowercased()
                let url = skyDir.appendingPathComponent(file)
                result[key] = { url }
            }
            for (alias, canonical) in WallpaperSelector.skyPackAliases where result[canonical] != nil {
                result[alias] = result[canonical]
            }
        } catch {
            // fall through
        }
        return result
    }
}

/// ML-2 — one cached, content-addressed blurred frame per track. The only per-track cost is this single
/// CoreImage pass; afterwards the file is reused, so an unchanging track costs nothing.
enum MusicWallpaperRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static func fittedImage(artwork: Data, target: CGRect, blur: Bool, blurRadius: Double) -> (blurred: CIImage, clear: CIImage)? {
        guard let source = CIImage(data: artwork), source.extent.width > 1, source.extent.height > 1 else { return nil }
        let scale = max(target.width / source.extent.width, target.height / source.extent.height)
        var image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = image.transformed(by: CGAffineTransform(
            translationX: (target.width - image.extent.width) / 2,
            y: (target.height - image.extent.height) / 2))
        let clear = image.cropped(to: target)
        let blurred = blur
            ? clear.clampedToExtent().applyingGaussianBlur(sigma: blurRadius).cropped(to: target)
            : clear
        return (blurred, clear)
    }

    static func directory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = WallpaperCache.generatedDirectory(in: base)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func materialize(artwork: Data, trackKey: String, size: CGSize,
                            blur: Bool = true, blurRadius: Double = 55,
                            style: MusicWallpaperStyle = .blurredAlbum,
                            palette: MusicArtworkPalette = .fallback) -> URL? {
        guard let dir = directory(), size.width >= 1, size.height >= 1 else { return nil }
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let name = "music-\(signature(trackKey))-\(width)x\(height)-\(blur ? "b" : "p")-\(style.rawValue)\(style.isAtmospheric ? "-" + paletteTag(palette) : "").png"
        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let target = CGRect(x: 0, y: 0, width: width, height: height)
        guard let fitted = fittedImage(artwork: artwork, target: target, blur: blur, blurRadius: blurRadius) else { return nil }
        let image = painted(blurred: fitted.blurred, clear: fitted.clear, target: target, style: style, palette: palette)
        guard let cgImage = ciContext.createCGImage(image, from: target),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    /// The Atmospheric paint pass: one CoreImage pass per track for the multi-stop mesh, the full-bleed fade,
    /// the crisp plate, the dim/brighten and the accent tint. Every style shares it, so there is still exactly
    /// one place that decides what a wallpaper looks like.
    static func painted(blurred image: CIImage, clear: CIImage, target: CGRect,
                        style: MusicWallpaperStyle, palette: MusicArtworkPalette) -> CIImage {
        var result = image
        if style == .atmosphericMesh {
            result = mesh(result, target: target, palette: palette)
        }
        if style == .fullBleedFade {
            let mask = CIImage(color: .white).cropped(to: target)
                .applyingFilter("CIGaussianGradient", parameters: [
                    "inputCenter": CIVector(x: target.midX, y: target.maxY - target.height * 0.28),
                    "inputRadius0": target.height * 0.10,
                    "inputRadius1": target.height * 0.62,
                    "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                    "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0)
                ])
                .cropped(to: target)
            let inset = target.insetBy(dx: target.width * 0.06, dy: target.height * 0.06)
            let factor = max(inset.width / max(clear.extent.width, 1), inset.height / max(clear.extent.height, 1))
            var plate = clear.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            plate = plate.transformed(by: CGAffineTransform(
                translationX: inset.midX - plate.extent.midX, y: inset.midY - plate.extent.midY))
            plate = plate.cropped(to: inset)
            let faded = plate.composited(over: result).applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: result,
                kCIInputMaskImageKey: mask.applyingFilter("CIMaskToAlpha")
            ])
            result = faded.cropped(to: target)
        }
        if style.keepsArtworkCrisp && style != .fullBleedFade {
            // The art stays readable: a crisp copy inset over the blurred base (no rounding: the card does that).
            let inset = target.insetBy(dx: target.width * 0.19, dy: target.height * 0.19)
            let factor = max(inset.width / max(clear.extent.width, 1), inset.height / max(clear.extent.height, 1))
            var plate = clear.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            plate = plate.transformed(by: CGAffineTransform(
                translationX: inset.midX - plate.extent.midX, y: inset.midY - plate.extent.midY))
            plate = plate.cropped(to: inset)
            result = plate.composited(over: result)
        }
        if style.dim > 0 || style.brighten > 0 {
            result = result.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: style.brighten - style.dim
            ]).cropped(to: target)
        }
        if style.tintMix > 0 {
            let tint = CIImage(color: CIColor(red: palette.accent.r, green: palette.accent.g, blue: palette.accent.b))
                .cropped(to: target)
            result = tint.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: style.tintMix)
            ]).composited(over: result)
        }
        return result.cropped(to: target)
    }

    /// Multi-stop adaptive mesh: one radial gradient per palette stop, over the blurred art, then a vignette so
    /// the corners sink instead of flattening. Five filters, once per track.
    private static func mesh(_ image: CIImage, target: CGRect, palette: MusicArtworkPalette) -> CIImage {
        var result = image
        let span = max(target.width, target.height)
        for stop in MusicMeshStops.stops(for: palette) {
            let center = CIVector(x: target.minX + target.width * stop.x, y: target.minY + target.height * stop.y)
            let radius = span * stop.radius
            guard let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": center,
                "inputRadius0": radius * 0.10,
                "inputRadius1": radius,
                "inputColor0": CIColor(red: stop.r, green: stop.g, blue: stop.b, alpha: 0.62),
                "inputColor1": CIColor(red: stop.r, green: stop.g, blue: stop.b, alpha: 0)
            ]), let field = gradient.outputImage else { continue }
            result = field.cropped(to: target).composited(over: result)
        }
        return result.applyingFilter("CIVignette", parameters: [
            kCIInputIntensityKey: 0.85,
            kCIInputRadiusKey: 1.9
        ]).cropped(to: target)
    }

    /// Stable palette tag so a mesh repaint happens when the colours change, not on every track tick.
    private static func paletteTag(_ palette: MusicArtworkPalette) -> String {
        func hex(_ value: Double) -> String {
            String(format: "%02x", Int((min(max(value, 0), 1) * 255).rounded()))
        }
        return hex(palette.accent.r) + hex(palette.accent.g) + hex(palette.accent.b)
            + hex(palette.secondary.r) + hex(palette.secondary.g) + hex(palette.secondary.b)
            + (palette.isDark ? "d" : "l")
    }

    /// Filename-safe, stable content key.
    private static func signature(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

/// ML-2 — the only observer of `NowPlayingService` for wallpaper purposes. Deduped by track and artwork
/// signature; animated playback uses a GPU desktop-level `CALayer` drift/zoom window over the single
/// cached track image rather than rotating 8 separate files through `setDesktopImageURL`.
@MainActor
final class MusicWallpaperController {
    static let shared = MusicWallpaperController()

    private var service: NowPlayingService?
    private var stateCancellable: AnyCancellable?
    private var changeObserver: NSObjectProtocol?
    private var staticKey: String?
    private var animatedKey: String?
    private var renderedByScreen: [(id: String, url: URL)] = []

    func start(service: NowPlayingService) {
        guard self.service == nil else { return }
        self.service = service
        stateCancellable = service.$state
            .removeDuplicates { lhs, rhs in
                // Play state is part of the key: pause must stop the animation and resume must start it
                // without waiting for a track change.
                lhs.title == rhs.title && lhs.artist == rhs.artist
                    && lhs.isPlaying == rhs.isPlaying
                    && MusicArtworkSignature.of(lhs.artworkData) == MusicArtworkSignature.of(rhs.artworkData)
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.apply(state) }
        changeObserver = NotificationCenter.default.addObserver(
            forName: MusicSurfaceConfig.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.apply(self?.service?.state ?? NowPlayingState(isPlaying: false)) }
        }
        apply(service.state)
    }

    func stop() {
        stopAnimation()
        stateCancellable = nil
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        service = nil
        staticKey = nil
        renderedByScreen = []
        WallpaperEngine.shared.clearMusicArtwork()
    }

    func handleRenderedArtworkURLs(_ rendered: [(id: String, url: URL)], trackKey: String) {
        guard staticKey == trackKey || animatedKey == trackKey else { return }
        renderedByScreen = rendered
        syncOverlayMotion()
    }

    func syncOverlayMotion() {
        let engine = WallpaperEngine.shared
        guard let animatedKey,
              !renderedByScreen.isEmpty,
              MusicSurfaceConfig.isWallpaperEnabled,
              MusicSurfaceConfig.isAnimatedBackdrop,
              service?.state.isPlaying == true,
              WallpaperMotionGuard.isMusicSwapAllowed(
                isEnabled: MusicSurfaceConfig.isWallpaperEnabled,
                isAnimated: MusicSurfaceConfig.isAnimatedBackdrop,
                isPlaying: service?.state.isPlaying == true,
                screenLocked: engine.screenLocked,
                isAsleep: engine.isAsleep,
                desktopCovered: engine.desktopCovered
              ) else {
            MusicWallpaperOverlay.shared.hide()
            return
        }
        MusicWallpaperOverlay.shared.update(rendered: renderedByScreen, trackKey: animatedKey)
    }

    private func apply(_ state: NowPlayingState) {
        guard MusicSurfaceConfig.isWallpaperEnabled,
              let data = state.artworkData, !data.isEmpty,
              let title = state.title, !title.isEmpty else {
            stopAnimation()
            staticKey = nil
            renderedByScreen = []
            WallpaperEngine.shared.clearMusicArtwork()
            return
        }
        // Content identity, not byte count: a re-send of the same art must not re-render frames.
        let key = "\(title)|\(state.artist ?? "")|\(MusicArtworkSignature.of(data))"
        if staticKey != key {
            renderedByScreen = []
            if WallpaperEngine.shared.applyMusicArtwork(data, trackKey: key) {
                staticKey = key
            }
        }
        guard MusicSurfaceConfig.isAnimatedBackdrop, state.isPlaying else {
            stopAnimation()
            return
        }
        animatedKey = key
        syncOverlayMotion()
    }

    private func stopAnimation() {
        animatedKey = nil
        MusicWallpaperOverlay.shared.hide()
    }
}

/// GPU-only desktop-level drift & gentle zoom layer above the static blurred album artwork.
/// Keeps WindowServer and `WallpaperImageExtension` free of repeated `setDesktopImageURL` swaps.
@MainActor
private final class MusicWallpaperOverlay {
    static let shared = MusicWallpaperOverlay()

    private var windowsByScreenID: [String: NSWindow] = [:]
    private var currentTrackKey: String?
    private var isShowing = false

    func hide() {
        guard isShowing || !windowsByScreenID.isEmpty else { return }
        for window in windowsByScreenID.values {
            window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations() }
            window.orderOut(nil)
        }
        isShowing = false
    }

    func update(rendered: [(id: String, url: URL)], trackKey: String) {
        let screensByKey = Dictionary(
            NSScreen.screens.map { (DisplayIdentity.uuidString(for: $0) ?? $0.localizedName, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let urlByScreenID = Dictionary(rendered.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        let validKeys = Set(screensByKey.keys).intersection(urlByScreenID.keys)

        for key in Array(windowsByScreenID.keys) where !validKeys.contains(key) {
            windowsByScreenID[key]?.orderOut(nil)
            windowsByScreenID.removeValue(forKey: key)
        }

        let trackChanged = currentTrackKey != trackKey
        currentTrackKey = trackKey

        for screenKey in validKeys {
            guard let screen = screensByKey[screenKey], let url = urlByScreenID[screenKey] else { continue }
            let window: NSWindow
            let newlyCreated: Bool
            if let existing = windowsByScreenID[screenKey] {
                window = existing
                newlyCreated = false
            } else {
                window = makeWindow(for: screen)
                windowsByScreenID[screenKey] = window
                newlyCreated = true
            }
            window.setFrame(screen.frame, display: false)
            if trackChanged || newlyCreated || !isShowing {
                if let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    applyMotion(to: window, image: image)
                }
            }
            window.orderFront(nil)
        }
        isShowing = !windowsByScreenID.isEmpty
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        window.contentView = view
        return window
    }

    private func applyMotion(to window: NSWindow, image: CGImage) {
        guard let root = window.contentView?.layer else { return }
        root.sublayers?.forEach { $0.removeFromSuperlayer() }

        let bounds = root.bounds
        let layer = CALayer()
        layer.frame = bounds
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.setAffineTransform(CGAffineTransform(scaleX: 1.05, y: 1.05))
        root.addSublayer(layer)

        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = 1.04
        zoom.toValue = 1.10
        zoom.duration = 22
        zoom.autoreverses = true
        zoom.repeatCount = .infinity
        zoom.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(zoom, forKey: "musicZoom")

        let driftX = CABasicAnimation(keyPath: "position.x")
        driftX.fromValue = bounds.midX - bounds.width * 0.008
        driftX.toValue = bounds.midX + bounds.width * 0.008
        driftX.duration = 17
        driftX.autoreverses = true
        driftX.repeatCount = .infinity
        driftX.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(driftX, forKey: "musicDriftX")
    }
}

/// DW-2 — paints one scene into a PNG per display resolution and hands macOS a stable URL for it.
/// Files are content-addressed (`key`, size and a palette signature in the name), so a palette change produces a
/// new file instead of macOS ignoring a URL it already shows, and `prune()` keeps disk use bounded.
enum TerrainWallpaperRenderer {
    /// DW-7: frames are generated files, so they live in their own cache — never beside the Sky pack
    /// (the simple wallpapers) and never in a folder the user or a custom pack owns.
    static func directory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = WallpaperCache.generatedDirectory(in: base)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The URL for the picture, rendering it when missing. `generation > 0` yields a *copy* under a different
    /// name: same pixels, new URL, so a forced re-apply is not silently ignored.
    static func materialize(environment: WallpaperEnvironment, atmosphere: SkyAtmosphere, key: String,
                            size: CGSize, generation: Int, latitude: Double? = nil, longitude: Double? = nil,
                            date: Date = Date()) -> URL? {
        guard let dir = directory() else { return nil }
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let coordinateKey = "\(Int((latitude ?? 0) * 1000))-\(Int((longitude ?? 0) * 1000))"
        let base = "\(key)-\(width)x\(height)-\(coordinateKey)-\(WallpaperFrameSignature.of(environment, atmosphere))"
        let source = dir.appendingPathComponent("\(base).png")
        if !FileManager.default.fileExists(atPath: source.path) {
            guard let image = render(environment: environment, atmosphere: atmosphere, width: width, height: height,
                                     latitude: latitude, longitude: longitude, date: date),
                  let dest = CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
        }
        cleanLegacyOnce()
        guard generation > 0 else { return source }
        let copy = dir.appendingPathComponent("\(base)-g\(generation).png")
        if !FileManager.default.fileExists(atPath: copy.path) {
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: source, to: copy)
        }
        return copy
    }

    /// Drops yesterday's pictures and keeps at most two generations per picture: the cache cannot grow without
    /// bound while Space switches keep asking for fresh URLs. Only KatiKati's own render names are candidates
    /// (DW-7) — a file the user dropped into the folder survives.
    static func prune(now: Date = Date(), keeping activeURLs: Set<URL> = []) {
        guard let dir = directory() else { return }
        WallpaperCache.prune(in: dir, now: now, keeping: activeURLs)
    }

    /// The pre-DW-7 renders are retired once, after a frame exists in the new cache, and only when they carry
    /// this renderer's own names — the Sky pack beside them is the user's simple wallpapers.
    private static let legacyLock = NSLock()
    private static var didCleanLegacy = false
    private static func cleanLegacyOnce() {
        let shouldClean = legacyLock.withLock {
            guard !didCleanLegacy else { return false }
            didCleanLegacy = true
            return true
        }
        guard shouldClean,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return }
        WallpaperCache.removeLegacyRenders(in: WallpaperCache.legacyDirectory(in: base))
    }

    static func render(environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                       width: Int, height: Int, latitude: Double? = nil, longitude: Double? = nil,
                       date: Date = Date()) -> CGImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        func color(_ c: SkyRGB, _ alpha: CGFloat = 1) -> CGColor { CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) }

        // DW-12 — the painted sky. CoreGraphics origin is bottom-left: the top stop is drawn at y = height. Four
        // stops, not two: a 5K frame is 2880 rows of the same gradient, and only a built gradient reads as air.
        let light = WallpaperArt.light(for: environment)
        let sun = SolarGlowPosition.at(date, latitude: latitude, longitude: longitude)
        if let sky = CGGradient(colorsSpace: space,
                                colors: [color(light.zenith), color(light.upper), color(light.lower), color(light.horizon)] as CFArray,
                                locations: [0, 0.44, 0.78, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: .zero, options: [])
        }
        // Sun / moon glow above the horizon, before anything solid, so a ridge cuts it cleanly.
        if environment.glowStrength > 0 || atmosphere.horizonGlow > 0,
           let glow = CGGradient(colorsSpace: space,
                                 colors: [color(environment.glow, CGFloat(max(environment.glowStrength, atmosphere.horizonGlow) * 0.42)),
                                          color(environment.glow, 0)] as CFArray, locations: [0, 1]) {
            let center = CGPoint(x: w * sun.x, y: h * sun.y)
            ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: h * 0.26, options: [])
        }
        // Stars before the land, so a night sky keeps them and a ridge can cover them. The atmosphere decides how
        // many and how bright; twinkle is baked into each star's static alpha, so a still frame never shimmers.
        drawStars(ctx, atmosphere: atmosphere, width: w, height: h, color: color(environment.glow))
        drawMeteor(ctx, meteor: atmosphere.meteor, width: w, height: h)
        // The moon sits in the glow band, before the land: its azimuth places it across the sky, its altitude
        // lifts it, and its phase decides which side stays dark.
        drawMoon(ctx, moon: atmosphere.moon, width: w, height: h, color: color(light.light))
        // The sun is the other horizon body, drawn only when the moon is not the light of the frame.
        drawSun(ctx, environment: environment, atmosphere: atmosphere, at: sun, width: w, height: h)
        // DW-9 commit B: cloud bands sit above the horizon glow and behind the silhouettes, so a ridge can cover
        // the bottom of a bank exactly as it covers the stars.
        drawClouds(ctx, atmosphere: atmosphere, width: w, height: h,
                   color: color(WallpaperArt.lifted(light.haze, 0.35)))
        // The land: farthest band first, each one laid in the air in front of the next.
        drawTerrain(ctx, environment: environment, atmosphere: atmosphere, light: light, sun: sun, width: w, height: h)
        // One grain pass over the whole frame: 8-bit gradients band across 2880 rows without it.
        drawGrain(ctx, width: w, height: h)
        return ctx.makeImage()
    }

    /// DW-9 commit A / DW-12: `starCount` stars at deterministic positions (index-seeded, not per-frame), each
    /// one's alpha `starOpacity` faded by its own share of `twinkleDepth` — static in the file, so no shimmer on a
    /// still frame. The count follows the frame's area, the radii follow its height, and the brightest few get a
    /// halo, so the same plan reads as a sky at 1440p and at 5K.
    private static func drawStars(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat, color: CGColor) {
        guard atmosphere.starOpacity > 0, atmosphere.starCount > 0 else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let density = min(max(Double(width * height) / (1_920.0 * 1_080.0), 1), 5) * 1.6
        let total = Int(Double(atmosphere.starCount) * density)
        let unit = height / 1_080
        var seed = Seeded(0x5741_2A11)
        drawMilkyWay(ctx, atmosphere: atmosphere, width: width, height: height, color: color, seed: &seed)
        for _ in 0..<total {
            let x = CGFloat(seed.unit()) * width
            let y = height * (0.42 + CGFloat(seed.unit()) * 0.56)
            let share = seed.unit()
            let magnitude = seed.unit()
            let warm = seed.unit() > 0.72
            let radius = unit * CGFloat(0.7 + 1.5 * magnitude)
            let alpha = atmosphere.starOpacity * (1 - atmosphere.twinkleDepth * (0.35 + 0.65 * share))
            // Three temperatures, as real stars read: white-blue, white, and the warm giants.
            let tint = warm
                ? (min(rgb[0] * 1.02 + 0.10, 1), rgb[1] * 0.93, max(rgb[2] * 0.72, 0.5))
                : (rgb[0] * 0.84, rgb[1] * 0.92, min(rgb[2] + 0.10, 1))
            ctx.setFillColor(CGColor(red: tint.0, green: tint.1, blue: tint.2, alpha: CGFloat(max(alpha, 0))))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: radius, height: radius))
            if magnitude > 0.965 {
                drawStarHalo(ctx, at: CGPoint(x: x + radius / 2, y: y + radius / 2),
                             radius: radius * 3.4, color: tint, alpha: alpha * 0.9)
            }
        }
    }

    /// The far side of the galaxy: a few hundred dim points along a diagonal instead of one flat band, which is what
    /// keeps it reading as dust rather than as a smear at 5K.
    private static func drawMilkyWay(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat,
                                     color: CGColor, seed: inout Seeded) {
        guard atmosphere.starOpacity > 0.45 else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let start = CGPoint(x: -width * 0.06, y: height * 0.58)
        let end = CGPoint(x: width * 1.06, y: height * 0.96)
        for _ in 0..<620 {
            let t = seed.unit()
            let offset = (seed.unit() + seed.unit() + seed.unit() - 1.5) * 0.09
            let x = start.x + (end.x - start.x) * CGFloat(t) - CGFloat(offset) * (end.y - start.y)
            let y = start.y + (end.y - start.y) * CGFloat(t) + CGFloat(offset) * (end.x - start.x)
            guard y > 0, y < height else { continue }
            let radius = CGFloat(height / 1_080) * CGFloat(0.9 + seed.unit() * 2.6)
            let alpha = (0.05 + 0.14 * seed.unit()) * atmosphere.starOpacity
            ctx.setFillColor(CGColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: CGFloat(alpha)))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: radius, height: radius))
        }
    }

    /// A bloom and a soft cross on the brightest stars — the detail that reads as brightness at a glance.
    private static func drawStarHalo(_ ctx: CGContext, at center: CGPoint, radius: CGFloat,
                                     color: (CGFloat, CGFloat, CGFloat), alpha: Double) {
        let strength = CGFloat(min(max(alpha, 0), 1))
        if let bloom = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: strength * 0.55),
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(bloom, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: strength * 0.45))
        ctx.setLineWidth(max(radius * 0.10, 1))
        ctx.move(to: CGPoint(x: center.x - radius * 0.8, y: center.y))
        ctx.addLine(to: CGPoint(x: center.x + radius * 0.8, y: center.y))
        ctx.move(to: CGPoint(x: center.x, y: center.y - radius * 0.8))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y + radius * 0.8))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// DW-12 — the sun as a body, not only a glow: a warm core inside two blooms. Skipped when the moon is the light
    /// of the frame, so a night never carries two horizon bodies.
    private static func drawSun(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                at sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        guard atmosphere.moon.visibility < 0.35, environment.glowStrength > 0.05 else { return }
        let center = CGPoint(x: width * CGFloat(sun.x), y: height * CGFloat(sun.y))
        let radius = height * 0.016
        let glow = environment.glow
        let space = CGColorSpaceCreateDeviceRGB()
        if let bloom = CGGradient(colorsSpace: space, colors: [
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: CGFloat(0.10 + 0.24 * environment.glowStrength)),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(bloom, startCenter: center, startRadius: radius * 0.8, endCenter: center,
                                   endRadius: radius * 9, options: [])
        }
        let core = WallpaperArt.lifted(glow, 0.55)
        if let disc = CGGradient(colorsSpace: space, colors: [
            CGColor(red: core.r, green: core.g, blue: core.b, alpha: 1),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0.85),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0)
        ] as CFArray, locations: [0, 0.55, 1]) {
            ctx.drawRadialGradient(disc, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: radius * 2.2, options: [])
        }
    }

    /// A deterministic xorshift stream: the same index paints the same star, blade or grain on every machine.
    private struct Seeded {
        private var state: UInt64
        init(_ seed: UInt64) { state = seed == 0 ? 0x9E37_79B9 : seed }
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state &* 0x2545_F491_4F6C_DD1D
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    /// One seeded streak for the night, never by day (`SkyAtmosphere` already returns `.none` then).
    private static func drawMeteor(_ ctx: CGContext, meteor: Meteor, width: CGFloat, height: CGFloat) {
        guard meteor != .none else { return }
        let bright = meteor == .bright
        let head = CGPoint(x: width * 0.27, y: height * 0.79)
        let tail = CGPoint(x: width * 0.19, y: height * 0.87)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: bright ? 0.85 : 0.45))
        ctx.setLineWidth(bright ? 2.4 : 1.2)
        ctx.move(to: tail); ctx.addLine(to: head)
        ctx.strokePath()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: bright ? 0.95 : 0.55))
        ctx.fillEllipse(in: CGRect(x: head.x - 1.5, y: head.y - 1.5, width: 3, height: 3))
        ctx.restoreGState()
    }

    /// Two-circle phase: a faint full disc, the lit limb, then a lit core once the moon is more than half full.
    /// Halo and haze come straight from the plan, and the moon is skipped when it is below the horizon.
    private static func drawMoon(_ ctx: CGContext, moon: MoonAppearance, width: CGFloat, height: CGFloat, color: CGColor) {
        guard moon.visibility > 0.01 else { return }
        let radius = min(width, height) * 0.022
        let center = CGPoint(x: width * CGFloat(moon.azimuth / 360),
                             y: height * (0.62 + 0.26 * CGFloat(max(min(moon.altitude, 90), -10) / 90)))
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let rgb = color.components ?? [1, 1, 1, 1]
        func fill(_ alpha: Double) -> CGColor { CGColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: CGFloat(alpha)) }

        if moon.halo > 0.01, let halo = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                  colors: [fill(moon.halo * 0.28), fill(0)] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(halo, startCenter: center, startRadius: radius, endCenter: center,
                                   endRadius: radius * (2.4 + moon.haze * 1.6), options: [])
        }
        ctx.setFillColor(fill(moon.visibility * 0.18))
        ctx.fillEllipse(in: disc)
        ctx.saveGState()
        ctx.addEllipse(in: disc)
        ctx.clip()
        let waxing = moon.waxing
        let litHalf = CGRect(x: waxing ? center.x : center.x - radius, y: center.y - radius,
                             width: radius, height: radius * 2)
        ctx.clip(to: litHalf)
        ctx.setFillColor(fill(moon.visibility))
        ctx.fill(disc)
        ctx.restoreGState()
        if moon.illumination > 0.5 {
            let core = radius * 2 * CGFloat(2 * moon.illumination - 1)
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.setFillColor(fill(moon.visibility))
            ctx.fillEllipse(in: CGRect(x: center.x - core / 2, y: center.y - radius, width: core, height: radius * 2))
            ctx.restoreGState()
        }
    }

    /// DW-9 commit B / DW-12: one band per plan entry — `cirrus` thin wisps, `wisp` drifting puffs, `bank` stacked
    /// heavy puffs — at the band's own opacity, drifting from `CloudBand.drift`. Each lobe is a soft radial puff with
    /// no border, so a band reads as water vapour and not as a row of ellipses. A four-bank storm adds a dark veil.
    private static func drawClouds(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat, color: CGColor) {
        guard !atmosphere.clouds.isEmpty else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let space = CGColorSpaceCreateDeviceRGB()
        // A storm's banks are shadow, not white: the same plan, read as cloud with no light behind it.
        let shadow: Double = atmosphere.clouds.count >= 4 ? 0.42 : 1
        let cr = min(rgb[0] * shadow + (1 - shadow) * 0.03, 1)
        let cg = min(rgb[1] * shadow + (1 - shadow) * 0.04, 1)
        let cb = min(rgb[2] * shadow + (1 - shadow) * 0.07, 1)
        if atmosphere.clouds.count >= 4 {
            ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 0.22))
            ctx.fill(CGRect(x: 0, y: height * 0.30, width: width, height: height * 0.70))
        }
        // A night's cloud is unlit: the same band, at half the weight, or it reads as a grey smudge on the stars.
        let night = atmosphere.starOpacity > 0.35
        for (index, band) in atmosphere.clouds.enumerated() {
            let span = width * CGFloat(0.40 + 0.60 * band.coverage)
            let centerX = width * CGFloat(band.drift) * 0.55 + width * (index.isMultiple(of: 2) ? 0.24 : 0.70)
            let baseY = height * (0.47 + 0.055 * CGFloat(index) + 0.05 * CGFloat(band.thickness))
            let puff = height * (0.030 + 0.070 * band.thickness)
            let alpha = CGFloat(band.opacity * 0.55 * (night ? 0.45 : 1))
            let lobes = band.family == .cirrus ? 3 : (band.family == .wisp ? 4 : 6)
            for lobe in 0..<lobes {
                let share = CGFloat(lobe) / CGFloat(max(lobes - 1, 1))
                let x = centerX - span * 0.5 + span * share
                let lift = CGFloat(abs(sin(Double(lobe) * 2.1))) * puff * 0.55
                let radius = puff * (band.family == .bank ? 1.55 : 1.15)
                    * CGFloat(0.80 + 0.35 * abs(sin(Double(lobe) * 1.7)))
                guard let gradient = CGGradient(colorsSpace: space, colors: [
                    CGColor(red: cr, green: cg, blue: cb, alpha: alpha),
                    CGColor(red: cr, green: cg, blue: cb, alpha: alpha * 0.45),
                    CGColor(red: cr, green: cg, blue: cb, alpha: 0)
                ] as CFArray, locations: [0, 0.55, 1]) else { continue }
                let center = CGPoint(x: x, y: baseY + lift)
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius, options: [])
            }
        }
    }

    /// DW-12 — the land, painted rather than filled: one gradient body per band (crest lit, foot sunk), the air's
    /// haze in front of the farther bands, a hairline of sky light on every crest, and the detail that makes a scene a
    /// place — snow above the snowline, water with a glitter path, grass on the near hill, windows in the city.
    private static func drawTerrain(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                    light: WallpaperSkyLight, sun: SolarGlowPosition,
                                    width: CGFloat, height: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        let count = max(environment.layers.count, 1)
        let dark = atmosphere.starOpacity > 0.30
        func color(_ c: SkyRGB, _ alpha: CGFloat = 1) -> CGColor { CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) }

        for (index, skyLayer) in environment.layers.enumerated() {
            let nearest = index == count - 1
            let sea = environment.scene == .coast && nearest
            let layer = WallpaperArt.material(skyLayer, scene: environment.scene)
            let base = height * (0.10 + 0.08 * CGFloat(count - index - 1))
            // DW-13: each nature scene has its own horizon — mountains tower, hills roll, plains lie almost flat.
            let amplitude: CGFloat
            switch environment.scene {
            case .alpine, .mountain: amplitude = 0.55
            case .forest: amplitude = 0.34
            case .river: amplitude = 0.30
            case .countryside, .hill: amplitude = 0.28
            case .grass, .flower: amplitude = 0.20
            case .plain: amplitude = 0.12
            case .coast, .city: amplitude = 0.42
            }
            let crest = WallpaperArt.crestStrength(index: index, of: count, glow: environment.glowStrength)
            let crestColour = layer.mixed(with: light.light, 0.08 + 0.26 * crest)
            let peakX = WallpaperArt.peakX(scene: environment.scene, layer: index, of: count)
            func ridgeY(_ t: Double) -> CGFloat {
                let ridge = SceneGeometry.ridge(x: t, layer: index, peakX: peakX)
                let detail = WallpaperArt.crag(x: t, layer: index)
                return base + height * amplitude * (CGFloat(ridge) + 0.16 * CGFloat(detail))
            }

            let path = CGMutablePath()
            if sea {
                path.addRect(CGRect(x: 0, y: 0, width: width, height: height * 0.30))
            } else if environment.scene == .city {
                // Pseudo-random skyline: block widths and heights derived, never random per frame.
                let blocks = 14
                var x: CGFloat = 0
                for block in 0..<blocks where x < width {
                    let seed = (block &* 73 &+ index &* 31) % 97
                    let blockWidth = width / CGFloat(blocks) * (0.7 + CGFloat(seed % 6) / 10)
                    let blockHeight = height * (0.10 + CGFloat(seed % 9) / 100) + base
                    path.addRect(CGRect(x: x, y: 0, width: min(blockWidth, width - x), height: blockHeight))
                    x += blockWidth
                }
            } else {
                path.move(to: CGPoint(x: 0, y: 0))
                let steps = 180
                for step in 0...steps {
                    let t = Double(step) / Double(steps)
                    path.addLine(to: CGPoint(x: CGFloat(t) * width, y: ridgeY(t)))
                }
                path.addLine(to: CGPoint(x: width, y: 0))
                path.closeSubpath()
            }

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            // Body: the crest takes the light, the middle keeps the band's own colour, the foot sinks.
            let body = layer.mixed(with: light.haze, 0.10)
            if let gradient = CGGradient(colorsSpace: space,
                                         colors: [color(crestColour), color(body),
                                                  color(WallpaperArt.deepened(layer, 0.55))] as CFArray,
                                         locations: [0, 0.45, 1]) {
                let top = sea ? height * 0.30
                    : (environment.scene == .city ? base + height * 0.20 : ridgeY(0.5) + height * 0.10)
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top), end: .zero,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            // Volume: the light comes from the sun's side, so the far flank of every band falls into shadow.
            if !sea,
               let shade = CGGradient(colorsSpace: space, colors: [
                   CGColor(red: 0, green: 0, blue: 0, alpha: 0),
                   CGColor(red: 0, green: 0.01, blue: 0.03, alpha: 0.30)
               ] as CFArray, locations: [0, 1]) {
                let litFromRight = sun.x > 0.5
                ctx.drawLinearGradient(shade,
                                       start: CGPoint(x: litFromRight ? width : 0, y: height),
                                       end: CGPoint(x: litFromRight ? 0 : width, y: 0), options: [])
            }
            switch environment.scene {
            case .alpine, .mountain:
                // Snow only where the range is high enough to carry it: the farthest band's summits.
                if index == 0 { drawSnow(ctx, dark: dark, height: height) }
            case .coast where sea:
                drawWater(ctx, atmosphere: atmosphere, light: light, sun: sun, width: width, height: height)
            case .city:
                drawCityLights(ctx, dark: dark, width: width, height: height, base: base, layer: index)
            default:
                break
            }
            ctx.restoreGState()

            // Trees on the crest: the texture that turns a ridge into a landscape. The near band carries a dense
            // treeline, the band behind it a thinner one, so the hills gain depth without gaining detail noise.
            let denseForest = environment.scene == .forest
            if !sea && environment.scene != .city && (index >= count - 2 || denseForest) {
                drawForest(ctx, ridgeY: ridgeY, colour: WallpaperArt.deepened(layer, denseForest ? 0.42 : 0.32),
                           width: width, height: height,
                           density: denseForest ? (index == count - 1 ? 1.6 : 1.0)
                                                : (index == count - 1 ? 1.0 : 0.45))
            }

            // Air in front of the band: the horizon colour pooling on its crest, heaviest on the farthest ridge.
            // Clipped to the band and faded in from nothing, so it can never draw a straight seam across the sky.
            if !nearest {
                let haze = WallpaperArt.hazeStrength(index: index, of: count)
                let topY = sea ? height * 0.30 : base + height * amplitude
                if let band = CGGradient(colorsSpace: space,
                                         colors: [color(light.haze, 0), color(light.haze, CGFloat(haze)),
                                                  color(light.haze, 0)] as CFArray,
                                         locations: [0, 0.55, 1]) {
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip()
                    ctx.drawLinearGradient(band, start: CGPoint(x: 0, y: topY + height * 0.16),
                                           end: CGPoint(x: 0, y: topY - height * 0.20), options: [])
                    ctx.restoreGState()
                }
            }

            // Rim light along the ridge: a hairline of the sky's own light, so the silhouette has an edge.
            if !sea && environment.scene != .city {
                ctx.saveGState()
                ctx.setLineCap(.round)
                ctx.setLineWidth(max(height * 0.0018, 1.2))
                ctx.setStrokeColor(color(light.light, CGFloat(0.05 + 0.32 * crest)))
                let rim = CGMutablePath()
                rim.move(to: CGPoint(x: 0, y: ridgeY(0)))
                let steps = 180
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    rim.addLine(to: CGPoint(x: CGFloat(t) * width, y: ridgeY(t)))
                }
                ctx.addPath(rim)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        switch environment.scene {
        case .countryside, .forest, .hill, .plain, .grass, .flower, .river:
            drawMeadow(ctx, environment: environment, width: width, height: height,
                       density: environment.scene == .grass ? 2.2 : (environment.scene == .flower ? 1.6 : 1.0))
        default:
            break
        }
        if environment.scene == .flower {
            drawFlowers(ctx, environment: environment, atmosphere: atmosphere, width: width, height: height)
        }
        if environment.scene == .river {
            drawRiver(ctx, atmosphere: atmosphere, light: light, sun: sun, width: width, height: height)
        }
    }

    /// Snow on the summits. The ridge is already clipped, so one gradient that fades out just below the snowline
    /// only lands on the peaks that reach it — caps that follow the shape, not a white band across it.
    private static func drawSnow(_ ctx: CGContext, dark: Bool, height: CGFloat) {
        let snowline = height * 0.40
        let snow = dark ? SkyRGB(r: 0.60, g: 0.66, b: 0.84) : SkyRGB(r: 0.98, g: 0.99, b: 1.0)
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: dark ? 0.85 : 0.96),
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: dark ? 0.55 : 0.72),
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: 0)
        ] as CFArray, locations: [0, 0.55, 1]) else { return }
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: snowline + height * 0.24),
                               end: CGPoint(x: 0, y: snowline - height * 0.03),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Water: a mirror with a colder, deeper memory of the sky, one bright horizon hairline where it meets the air,
    /// and the glitter path the sun or moon lays down toward the viewer.
    private static func drawWater(_ ctx: CGContext, atmosphere: SkyAtmosphere, light: WallpaperSkyLight,
                                  sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        let seaTop = height * 0.30
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.horizon.r, green: light.horizon.g, blue: light.horizon.b, alpha: 0.92),
            CGColor(red: light.lower.r, green: light.lower.g, blue: light.lower.b, alpha: 0.80),
            CGColor(red: light.zenith.r, green: light.zenith.g, blue: light.zenith.b, alpha: 0.95)
        ] as CFArray, locations: [0, 0.30, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: seaTop), end: .zero, options: [])
        }
        // The light's own column on the water, before the dashes: a wide, soft reflection under the sun/moon.
        let column = CGPoint(x: width * CGFloat(sun.x), y: seaTop)
        if let reflection = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.42),
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(reflection, startCenter: column, startRadius: 0, endCenter: column,
                                   endRadius: height * 0.30, options: [])
        }
        ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.55))
        ctx.fill(CGRect(x: 0, y: seaTop - height * 0.0018, width: width, height: max(height * 0.0018, 1)))

        // Swell lines: thin horizontal strokes whose spacing opens up toward the viewer, so the water reads as a
        // surface with distance on it rather than a flat slab of colour.
        var swell = Seeded(0x51A7_33C1)
        for _ in 0..<90 {
            let depth = CGFloat(swell.unit())
            let y = seaTop * (1 - depth)
            let startX = CGFloat(swell.unit()) * width
            let length = width * (0.05 + 0.35 * swell.unit()) * (0.4 + depth)
            let alpha = (0.08 + 0.20 * swell.unit()) * (0.35 + 0.65 * Double(depth))
            ctx.setFillColor(CGColor(red: light.haze.r, green: light.haze.g, blue: light.haze.b, alpha: CGFloat(alpha)))
            ctx.fill(CGRect(x: startX, y: y, width: min(length, width - startX), height: max(height * 0.0012, 1.2)))
        }

        // Dashes under the light, widening and fading as they come toward the viewer.
        let shimmer = max(atmosphere.horizonGlow, atmosphere.moon.halo * 0.7)
        var seed = Seeded(0x0CE4_5A17)
        let pathX = width * CGFloat(sun.x)
        for _ in 0..<260 {
            let depth = CGFloat(seed.unit())
            let spread = (CGFloat(seed.unit()) - 0.5) * (0.02 + 0.26 * depth)
            let x = pathX + spread * width
            let y = seaTop - depth * seaTop
            let dashWidth = width * (0.004 + 0.028 * depth) * CGFloat(0.5 + seed.unit())
            let alpha = (1 - depth * 0.72) * 0.60 * shimmer
            ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b,
                                     alpha: CGFloat(max(alpha, 0))))
            ctx.fill(CGRect(x: x - dashWidth / 2, y: y, width: dashWidth, height: max(height * 0.0014, 1.5)))
        }
    }

    /// Warm windows on the skyline once the sky is dark enough for them to read: a sparse, seeded grid inside the
    /// same blocks the silhouette is built from, so the city stays a silhouette with life in it.
    private static func drawCityLights(_ ctx: CGContext, dark: Bool, width: CGFloat, height: CGFloat,
                                       base: CGFloat, layer: Int) {
        guard dark else { return }
        let blocks = 14
        let blockWidth = width / CGFloat(blocks)
        var seed = Seeded(0x51D3_0000 &+ UInt64(max(layer, 0)))
        for block in 0..<blocks {
            let stamp = (block &* 73 &+ layer &* 31) % 97
            let blockHeight = height * (0.10 + CGFloat(stamp % 9) / 100) + base
            let columns = 4
            let rows = max(2, Int(blockHeight / (height * 0.026)))
            for column in 0..<columns {
                for row in 0..<rows {
                    guard seed.unit() > 0.80 else { continue }
                    let x = blockWidth * CGFloat(block) + blockWidth * (0.20 + 0.60 * CGFloat(column) / CGFloat(max(columns - 1, 1)))
                    // Lit floors sit in the upper half of a block; the street stays dark.
                    let y = blockHeight * (0.34 + 0.60 * CGFloat(row) / CGFloat(rows))
                    guard y < blockHeight else { continue }
                    let warm = seed.unit()
                    ctx.setFillColor(CGColor(red: 1.0, green: 0.80 + 0.14 * warm, blue: 0.42 + 0.26 * warm,
                                             alpha: 0.30 + 0.35 * warm))
                    ctx.fill(CGRect(x: x, y: y, width: blockWidth * 0.038, height: max(height * 0.0026, 1.2)))
                }
            }
        }
    }

    /// A conifer treeline along a ridge: seeded triangles of a few sizes, batched into one path and filled once.
    private static func drawForest(_ ctx: CGContext, ridgeY: (Double) -> CGFloat, colour: SkyRGB,
                                   width: CGFloat, height: CGFloat, density: Double) {
        var seed = Seeded(0x7E57_2C19 &+ UInt64(max(Int(density * 10), 1)))
        let trees = Int(520 * density)
        let path = CGMutablePath()
        for _ in 0..<trees {
            let t = seed.unit()
            let baseY = ridgeY(t) - height * 0.003
            let treeHeight = height * (0.006 + 0.020 * seed.unit() * seed.unit())
            let halfWidth = treeHeight * (0.24 + 0.14 * seed.unit())
            let x = CGFloat(t) * width
            path.move(to: CGPoint(x: x, y: baseY + treeHeight))
            path.addLine(to: CGPoint(x: x - halfWidth, y: baseY))
            path.addLine(to: CGPoint(x: x + halfWidth, y: baseY))
            path.closeSubpath()
        }
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: colour.r, green: colour.g, blue: colour.b, alpha: 0.88))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// The near hill's grass: a few hundred seeded blades along the bottom edge, so the closest band has a texture
    /// the eye can hold on to instead of a flat colour.
    private static func drawMeadow(_ ctx: CGContext, environment: WallpaperEnvironment, width: CGFloat, height: CGFloat,
                                   density: Double = 1.0) {
        let near = environment.layers.last ?? environment.skyBottom
        let blade = near.mixed(with: SkyRGB(r: 0.02, g: 0.03, b: 0.05), 0.55)
        var seed = Seeded(0x2A11_9F3D)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(max(height * 0.0009, 1.2))
        ctx.setStrokeColor(CGColor(red: blade.r, green: blade.g, blue: blade.b, alpha: 0.75))
        for _ in 0..<Int(420 * density) {
            let x = CGFloat(seed.unit()) * width
            let baseY = CGFloat(seed.unit()) * height * 0.05
            let bladeHeight = height * (0.012 + 0.045 * CGFloat(seed.unit() * seed.unit()))
            let lean = width * (CGFloat(seed.unit()) - 0.5) * 0.006
            ctx.move(to: CGPoint(x: x, y: baseY))
            ctx.addQuadCurve(to: CGPoint(x: x + lean, y: baseY + bladeHeight),
                             control: CGPoint(x: x + lean * 0.3, y: baseY + bladeHeight * 0.6))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// DW-13 · a wildflower meadow: seeded colour heads on the near band's grass, warmer where the light falls.
    /// Deterministic, so a re-render of the same frame is pixel-identical.
    private static func drawFlowers(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                    width: CGFloat, height: CGFloat) {
        let near = environment.layers.last ?? environment.skyBottom
        let palette: [SkyRGB] = [
            SkyRGB(r: 0.95, g: 0.82, b: 0.30), // buttercup
            SkyRGB(r: 0.92, g: 0.44, b: 0.55), // poppy
            SkyRGB(r: 0.72, g: 0.55, b: 0.95), // lavender
            SkyRGB(r: 0.96, g: 0.96, b: 0.92), // daisy
            SkyRGB(r: 0.40, g: 0.62, b: 0.95)  // cornflower
        ]
        var seed = Seeded(0x4F1A_2E03)
        let night = atmosphere.starOpacity > 0.35
        ctx.saveGState()
        for _ in 0..<520 {
            let x = CGFloat(seed.unit()) * width
            let depth = CGFloat(seed.unit() * seed.unit())
            let y = depth * height * 0.16 + height * 0.01
            let radius = height * (0.0012 + 0.0026 * seed.unit()) * (1.4 - depth)
            let colour = palette[Int(seed.unit() * Double(palette.count)) % palette.count]
                .mixed(with: near, 0.25)
            let alpha = night ? 0.35 : 0.72
            ctx.setFillColor(CGColor(red: colour.r, green: colour.g, blue: colour.b, alpha: CGFloat(alpha)))
            ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        ctx.restoreGState()
    }

    /// DW-13 · a river coming toward the viewer: a meandering channel clipped out of the near land, the sky's
    /// colder mirror inside it, a bright horizon-to-bank highlight and a shimmering path under the sun or moon.
    private static func drawRiver(_ ctx: CGContext, atmosphere: SkyAtmosphere, light: WallpaperSkyLight,
                                  sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        let topY = height * 0.17
        let path = CGMutablePath()
        path.move(to: CGPoint(x: width * 0.44, y: topY))
        path.addCurve(to: CGPoint(x: width * 0.02, y: 0),
                      control1: CGPoint(x: width * 0.30, y: topY * 0.62),
                      control2: CGPoint(x: width * 0.24, y: height * 0.10))
        path.addLine(to: CGPoint(x: width * 0.98, y: 0))
        path.addCurve(to: CGPoint(x: width * 0.56, y: topY),
                      control1: CGPoint(x: width * 0.78, y: height * 0.10),
                      control2: CGPoint(x: width * 0.68, y: topY * 0.62))
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.horizon.r, green: light.horizon.g, blue: light.horizon.b, alpha: 0.95),
            CGColor(red: light.lower.r, green: light.lower.g, blue: light.lower.b, alpha: 0.88),
            CGColor(red: light.zenith.r, green: light.zenith.g, blue: light.zenith.b, alpha: 0.92)
        ] as CFArray, locations: [0, 0.42, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: topY), end: .zero,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let column = CGPoint(x: width * CGFloat(sun.x), y: topY)
        if let reflection = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.40),
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(reflection, startCenter: column, startRadius: 0, endCenter: column,
                                   endRadius: height * 0.26, options: [])
        }
        let shimmer = max(atmosphere.horizonGlow, atmosphere.moon.halo * 0.7)
        var seed = Seeded(0x0CE4_5A18)
        let pathX = width * CGFloat(sun.x)
        for _ in 0..<220 {
            let depth = CGFloat(seed.unit())
            let spread = (CGFloat(seed.unit()) - 0.5) * (0.03 + 0.30 * depth)
            let x = pathX + spread * width
            let y = depth * height * 0.17
            let dashWidth = width * (0.004 + 0.026 * depth) * CGFloat(0.5 + seed.unit())
            let alpha = (1 - depth * 0.75) * 0.55 * shimmer
            ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b,
                                     alpha: CGFloat(max(alpha, 0))))
            ctx.fill(CGRect(x: x - dashWidth / 2, y: y, width: dashWidth, height: max(height * 0.0014, 1.5)))
        }
        ctx.restoreGState()
        // The waterline catches the sky on both banks, so the channel has an edge instead of a cut-out.
        ctx.saveGState()
        ctx.setLineWidth(max(height * 0.0018, 1.4))
        ctx.setStrokeColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.32))
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// One grain pass over the whole frame. A 5K sky is 2880 rows of one gradient and 8-bit RGB steps it into bands;
    /// a whisper of seeded grain is what turns those steps back into air.
    private static let grainTile: CGImage? = makeGrainTile()

    private static func makeGrainTile() -> CGImage? {
        let side = 256
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var seed = Seeded(0x6A17_2E93)
        for y in 0..<side {
            for x in 0..<side {
                let value = seed.unit()
                let tone = value > 0.5 ? 1.0 : 0.0
                let alpha = abs(value - 0.5) * 2 * 0.5
                ctx.setFillColor(CGColor(red: tone, green: tone, blue: tone, alpha: alpha))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return ctx.makeImage()
    }

    private static func drawGrain(_ ctx: CGContext, width: CGFloat, height: CGFloat) {
        guard let tile = grainTile else { return }
        ctx.saveGState()
        ctx.setAlpha(0.07)
        var y: CGFloat = 0
        while y < height {
            var x: CGFloat = 0
            while x < width {
                ctx.draw(tile, in: CGRect(x: x, y: y, width: 256, height: 256))
                x += 256
            }
            y += 256
        }
        ctx.restoreGState()
    }
}

/// DW-10 — Small Animation: a borderless, click-through, non-activating window one level above the desktop picture.
/// Clouds drift there, behind every normal window, so the desktop image is never rewritten and there is no swap
/// traffic: measured 0.03 % of one core for three layers, against 52.3 ms of CPU per image swap for the rejected
/// frame-swap design. `hide()` also removes the animations, so a paused overlay composites nothing at all.
@MainActor
final class WallpaperOverlay {
    static let shared = WallpaperOverlay()

    private var windows: [NSWindow] = []
    private var isShowing = false
    private var drawnPlan: SkyAtmosphere?
    private static let sprite: CGImage? = makeSprite()

    func hide() {
        guard isShowing || !windows.isEmpty else { return }
        for window in windows {
            window.contentView?.layer?.removeAllAnimations()
            window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations() }
            window.orderOut(nil)
        }
        isShowing = false
    }

    func update(atmosphere: SkyAtmosphere, active: Bool) {
        guard active else { hide(); return }
        if windows.count != NSScreen.screens.count {
            windows.forEach { $0.orderOut(nil) }
            windows = NSScreen.screens.map { makeWindow(for: $0) }
            isShowing = false
        }
        for (index, window) in windows.enumerated() where index < NSScreen.screens.count {
            window.setFrame(NSScreen.screens[index].frame, display: false)
        }
        if drawnPlan != atmosphere { draw(atmosphere) }
        if !isShowing {
            windows.forEach { $0.orderFront(nil) }
            isShowing = true
        }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        window.contentView = view
        return window
    }

    private func draw(_ atmosphere: SkyAtmosphere) {
        drawnPlan = atmosphere
        for window in windows {
            guard let root = window.contentView?.layer else { continue }
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            let size = root.bounds.size
            for (index, band) in atmosphere.clouds.enumerated() {
                let layer = CALayer()
                let width = size.width * CGFloat(0.30 + 0.35 * band.coverage)
                let height = width * 0.30
                layer.frame = CGRect(x: -width, y: size.height * (0.58 + 0.06 * CGFloat(index)),
                                     width: width, height: height)
                layer.contents = Self.sprite
                layer.opacity = Float(min(band.opacity * 0.42, 1))
                root.addSublayer(layer)

                let drift = CABasicAnimation(keyPath: "position.x")
                drift.fromValue = -width * 0.5
                drift.toValue = size.width + width * 0.5
                drift.duration = 120 / max(band.speed, 0.2)
                drift.repeatCount = .infinity
                layer.add(drift, forKey: "drift")

                let shimmer = CABasicAnimation(keyPath: "opacity")
                shimmer.fromValue = layer.opacity
                shimmer.toValue = layer.opacity * 0.78
                shimmer.duration = 9 + Double(index) * 2
                shimmer.autoreverses = true
                shimmer.repeatCount = .infinity
                layer.add(shimmer, forKey: "shimmer")
            }
        }
    }

    /// A soft white blob, drawn once; the layers only move it, so the GPU does the work.
    private static func makeSprite() -> CGImage? {
        let size = 256
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size / 2, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        guard let gradient = CGGradient(colorsSpace: space,
                                        colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.85),
                                                 CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                                        locations: [0, 1]) else { return nil }
        let center = CGPoint(x: size / 2, y: size / 4)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(size / 2), options: [])
        return ctx.makeImage()
    }
}

/// §5.7 — one CoreImage downsample per artwork hash, then the pure `MusicArtworkPalette` maths. Cached so a
/// card, the lock screen and the wallpaper all read the same accent without recomputing anything.
final class MusicArtworkPaletteCache {
    static let shared = MusicArtworkPaletteCache()

    private let lock = NSLock()
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var cache: [Int: MusicArtworkPalette] = [:]

    func palette(for data: Data?) -> MusicArtworkPalette {
        guard let data, !data.isEmpty else { return .fallback }
        let key = MusicArtworkSignature.of(data)
        if let cached = lock.withLock({ cache[key] }) { return cached }
        let palette = Self.extract(data) ?? .fallback
        lock.withLock {
            if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
            cache[key] = palette
        }
        return palette
    }

    private static func extract(_ data: Data) -> MusicArtworkPalette? {
        guard let source = CIImage(data: data), source.extent.width > 1, source.extent.height > 1 else { return nil }
        let side: CGFloat = 24
        let scale = side / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        var pixels = [UInt8](repeating: 0, count: Int(side * side) * 4)
        ciContext.render(small, toBitmap: &pixels, rowBytes: Int(side) * 4, bounds: bounds,
                         format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return MusicArtworkPalette(pixels: pixels)
    }
}

/// ML-5 — menu-bar synced lyrics. The status item lives in a file the test target also compiles, so it only
/// listens to this notification; the app-side bridge owns the Now Playing and lyrics reads.
@MainActor
final class MusicMenuBarLyricsBridge {
    static let shared = MusicMenuBarLyricsBridge()
    static let didChange = Notification.Name("com.katikati.music.menuBarLyric")
    static let enabledKey = "com.katikati.music.menuBarLyrics"

    private var cancellable: AnyCancellable?
    private var lastLine: String?

    func start(service: NowPlayingService) {
        guard cancellable == nil else { return }
        cancellable = service.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.update(state) }
        NotificationCenter.default.addObserver(
            forName: MusicSurfaceConfig.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.update(service.state) }
        }
    }

    private func update(_ state: NowPlayingState) {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else {
            publish(nil)
            return
        }
        guard let title = state.title, !title.isEmpty else {
            publish(nil)
            return
        }
        LyricsStore.shared.loadIfNeeded(for: state)
        let lines = LyricsStore.shared.lines(for: state)
        let elapsed = NowPlayingProgress.elapsed(
            at: Date(), elapsed: state.elapsed, asOf: state.elapsedAsOf, rate: state.rate, duration: state.duration
        ) ?? 0
        publish(lines.last { $0.time <= elapsed + 0.1 }?.text)
    }

    private func publish(_ line: String?) {
        guard line != lastLine else { return }
        lastLine = line
        NotificationCenter.default.post(name: Self.didChange, object: line)
    }
}

// MARK: - DW-13 · layered wallpaper clock

/// The lock-screen clock face. Nothing here is ever composited into the wallpaper image: the picture is painted by
/// the CoreGraphics renderers alone, and the time is drawn by this view over the lock screen only.
struct WallpaperClockFace: View {
    let config: WallpaperWidgetConfig
    let date: Date
    var alignment: HorizontalAlignment = .trailing

    private var textAlignment: TextAlignment {
        switch alignment {
        case .leading: return .leading
        case .center: return .center
        default: return .trailing
        }
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: WallpaperClockFormatter.time(date, uses24Hour: config.uses24Hour))
                    .font(.system(size: 92, weight: config.style == .bold ? .bold : .thin, design: .rounded))
                if !config.uses24Hour {
                    Text(verbatim: WallpaperClockFormatter.meridiem(date, uses24Hour: config.uses24Hour))
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .opacity(0.85)
                        .padding(.bottom, 14)
                }
            }
            if config.showsDate {
                Text(verbatim: WallpaperClockFormatter.day(date))
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .opacity(0.92)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(config.style == .glass ? 0.24 : 0.42), radius: 14, y: 3)
        .padding(.horizontal, config.style == .glass ? 22 : 0)
        .padding(.vertical, config.style == .glass ? 14 : 0)
        .background {
            if config.style == .glass {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                    )
            }
        }
        .multilineTextAlignment(textAlignment)
    }
}

/// The lock-screen face: centred at the top, larger, no weather card — the glance row already carries the forecast.
struct WallpaperLockClockView: View {
    let config: WallpaperWidgetConfig

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            WallpaperClockFace(config: config, date: context.date, alignment: .center)
                .frame(maxWidth: .infinity)
        }
    }
}
