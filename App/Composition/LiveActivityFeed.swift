import AppKit
import Combine
import CoreAudio
import Foundation

// Phase 8b-2 — the app-layer ticker for the Live Island (app target only).
//
// `LiveActivityPolicy` + `LiveActivitySources` (both pure, Core/Support) decide *which* activity wins
// and how to fold raw values into a snapshot. This type is the only impure part: it reads the real app
// services on a steady tick and publishes the resolved `LiveActivity` for the island UI to render. It
// is the single source of truth for "what the island shows now".
//
// Design:
// - All reads happen on the main actor (every source controller is `@MainActor ObservableObject`).
// - A 1 Hz `Timer` keeps the island *live*: the clock ticks, focus/timer remaining counts down,
//   stopwatch elapsed climbs. The timer runs only while the island is active (`start()`/`stop()`),
//   so idle CPU stays flat when the surface is hidden (§4 proof: idle-CPU gate).
// - The snapshot fold itself lives in the pure `LiveActivitySources` (unit-tested separately); this
//   file only maps the live controllers into those plain values.
//
// Because it touches `NowPlayingService` / `ProductivityServices`, this file is compiled into the app
// target only (like `NowPlayingService.swift`); tests reach it via `@testable import`.

// MARK: - Feed

/// Assembles a `LiveActivitySnapshot` from the real services each tick and publishes the resolved
/// `LiveActivity`. Lives on the main actor; the 1 Hz timer runs only between `start()` and `stop()`.
@MainActor
final class LiveActivityFeed: ObservableObject {
    @Published public private(set) var activity: LiveActivity
    /// The runner-up live activity, shown as a second glyph in the closed notch (Phase 34g).
    @Published public private(set) var secondaryActivity: LiveActivity?
    /// Cached meeting-platform detection updated on app launch/termination rather than inside `View.body`.
    @Published public private(set) var detectedMeetingPlatform: MeetingCallPlatform?
    @Published public var isNotchExpanded = false

    private let nowPlaying: NowPlayingService
    private let focus: FocusTimerController
    private let timer: CountdownTimerController
    private let stopwatch: StopwatchController
    private let countdowns: EventCountdownStore

    private var ticker: Timer?
    /// How many rendering surfaces (dock capsule per display, notch) currently need the tick.
    private var tickGate = LiveTickGate()
    private var cancellables = Set<AnyCancellable>()
    private var screenLockObserver: AnyCancellable?
    private var screenLocked = false

    /// The one app-wide feed (8b-5). The dock capsule on every display and the notch all read this,
    /// so there is a single 1 Hz timer and a single source of truth no matter how many surfaces are
    /// on. `ProductivityServices.shared` is the precedent for an app-wide `@MainActor` registry.
    static let shared = LiveActivityFeed()

    /// Injected for tests; defaults to the shared registry so the island wiring needs no arguments.
    init(
        nowPlaying: NowPlayingService? = nil,
        focus: FocusTimerController = ProductivityServices.shared.focus,
        timer: CountdownTimerController = ProductivityServices.shared.timer,
        stopwatch: StopwatchController = ProductivityServices.shared.stopwatch,
        countdowns: EventCountdownStore = ProductivityServices.shared.countdowns
    ) {
        self.nowPlaying = nowPlaying ?? .shared
        self.focus = focus
        self.timer = timer
        self.stopwatch = stopwatch
        self.countdowns = countdowns
        self.activity = LiveActivityPolicy.resolve(LiveActivitySnapshot(now: Date()))
        refreshMeetingPlatform()

        let wsCenter = NSWorkspace.shared.notificationCenter
        Publishers.Merge(
            wsCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification),
            wsCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.refreshMeetingPlatform()
        }
        .store(in: &cancellables)

        // Phase 33 addition: Wire instant reactive updates when nowPlaying or any productivity source changes
        sourceChanges()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refresh()
            }
            .store(in: &cancellables)

        screenLocked = WijetiBridgeService.shared.isScreenLocked
        screenLockObserver = WijetiBridgeService.shared.$isScreenLocked
            .receive(on: DispatchQueue.main)
            .sink { [weak self] locked in self?.applyScreenLock(locked) }
    }

    deinit { ticker?.invalidate() }

    /// Begin the live tick. Safe to call twice (idempotent).
    func start() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // A paused player and no running clock leave nothing to recompute; the tick still
                // exists (a surface holds it) but it must not rebuild the feed or relayout the notch.
                guard let self else { return }
                guard !self.screenLocked else { self.stop(); return }
                guard self.needsSecondTick else { self.stop(); return }
                self.refresh()
            }
        }
        // Common run-loop mode so the island keeps ticking while menus/tracking are open.
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        // After the timer exists: `refresh()` re-syncs the ticker, and syncing before the timer is
        // assigned would start it again for ever.
        refresh()
    }

    /// Stop the live tick (idle-CPU gate: no timer while the surface is hidden).
    func stop() {
        ticker?.invalidate(); ticker = nil
    }

    /// A surface appeared and needs the tick. The timer runs while at least one surface holds the
    /// feed, so two displays or the dock plus the notch share one timer, and none runs when all are off.
    func retain() {
        if tickGate.retain() { syncTicker() }
    }

    /// Holds the 1 Hz timer only while a second can actually change something. A paused player with no
    /// running clock produces the same picture every second, so the timer stops; `sourceChanges()` and
    /// `refresh()` bring it back the moment a value moves.
    private func syncTicker() {
        if tickGate.isActive && needsSecondTick && !screenLocked { start() } else { stop() }
    }

    /// Wijeti owns the live lock state; while the session is locked there is no visible surface to
    /// update, so the Notch and SideDeck feeds pause until the bridge reports the unlock.
    private func applyScreenLock(_ locked: Bool) {
        guard locked != screenLocked else { return }
        screenLocked = locked
        NSLog("live feed: %@ while the screen is locked", locked ? "paused" : "resumed")
        syncTicker()
        if !locked { refresh() }
    }

    /// A surface went away. Pairs with `retain()`; extra releases are ignored.
    func release() {
        if tickGate.release() { stop() }
    }

    /// Whether the tick is running (diagnostics).
    var isTicking: Bool { ticker != nil }

    /// True when a value in the feed moves from one second to the next: playing music (progress),
    /// a running focus/break, a running countdown, a running stopwatch. Event countdowns move once a
    /// day, so they arrive through `sourceChanges()`. Read straight from the controllers so the check
    /// is cheaper than building a snapshot.
    var needsSecondTick: Bool {
        nowPlaying.state.isPlaying
            || focus.model.isRunning
            || timer.model.isRunning
            || stopwatch.model.isRunning
    }

    /// Re-read every source and republish only when resolved values change.
    func refresh() {
        guard !screenLocked else { syncTicker(); return }
        let snapshot = sources(at: Date()).snapshot(now: Date())
        let nextActivity = LiveActivityPolicy.resolve(snapshot)
        if activity != nextActivity { activity = nextActivity }
        let nextSecondary = LiveActivityPolicy.secondary(snapshot, after: nextActivity.kind)
        if secondaryActivity != nextSecondary { secondaryActivity = nextSecondary }
        syncTicker()
    }

    private func refreshMeetingPlatform() {
        let bundleIDs = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        let next = MeetingDetectionPolicy.detectPlatform(fromRunningBundleIDs: bundleIDs)
        if detectedMeetingPlatform != next { detectedMeetingPlatform = next }
    }

    // MARK: - Transport (island capsule affordance)

    /// The raw Now-Playing state, for the island's music popup (theme, album art, transport). The
    /// capsule itself renders the resolved `activity`; this is only for the popup's richer view.
    var nowPlayingState: NowPlayingState { nowPlaying.state }

    /// Why the music surfaces may have nothing to show (Phase 45): a running player whose Automation
    /// grant is missing reads as `.refused`, which the surfaces turn into a line and a door to fix it.
    var playerAccess: PlayerAccess { nowPlaying.playerAccess }

    /// OW-5a: the open players, the pinned one first. More than one means the surfaces offer a switch.
    var mediaSessions: [MediaSession] { nowPlaying.sessions }

    /// Switches which player the surfaces follow, wrapping through the open ones.
    func cycleMediaSession(forward: Bool = true) {
        nowPlaying.cycleSession(forward: forward)
        refresh()
    }

    /// Play/pause pass-through for the capsule's one affordance (music only). Refreshes immediately
    /// so the popup/capsule can flip without waiting a full tick; MediaRemote's own async update
    /// settles the final state on the next tick.
    func nextTrack() { nowPlaying.nextTrack(); refresh() }
    func previousTrack() { nowPlaying.previousTrack(); refresh() }

    func togglePlayPause() {
        nowPlaying.togglePlayPause()
        refresh()
    }

    func play() {
        nowPlaying.play()
        refresh()
    }

    func pause() {
        nowPlaying.pause()
        refresh()
    }

    func seek(to seconds: Double) {
        nowPlaying.seek(to: seconds)
        refresh()
    }

    func toggleShuffle() {
        nowPlaying.toggleShuffle()
        refresh()
    }

    func cycleRepeat() {
        nowPlaying.cycleRepeat()
        refresh()
    }

    // MARK: - Change notification (for the event feed)

    /// Fires whenever any source controller publishes a change. The app-level `LiveEventCenter`
    /// subscribes to this instead of polling, so the Live Island's event feed costs zero idle CPU
    /// (the §4 idle-CPU posture: no timer, no wakeups when nothing moves).
    ///
    /// Emissions are *will*-change, so an observer must read the sources on a later run-loop turn —
    /// the centre does exactly that with `.receive(on: DispatchQueue.main)`.
    func sourceChanges() -> AnyPublisher<Void, Never> {
        Publishers.MergeMany(
            nowPlaying.objectWillChange,
            focus.objectWillChange,
            timer.objectWillChange,
            stopwatch.objectWillChange,
            countdowns.objectWillChange
        )
        .map { _ in () }
        .eraseToAnyPublisher()
    }

    // MARK: - Source mapping (pure, testable)

    /// Translate the live controllers into `LiveActivitySources`. Reads only; no mutation.
    func sources(at now: Date) -> LiveActivitySources {
        // Music
        let state = nowPlaying.state

        // Focus / Pomodoro
        let focusModel = focus.model

        // Event countdown: soonest upcoming (>= 0 days).
        var countdownLabel: String?
        var countdownDays: Int?
        let upcoming = countdowns.events
            .map { (label: $0.label, days: $0.daysRemaining(from: now)) }
            .filter { $0.days >= 0 }
            .min { $0.days < $1.days }
        if let u = upcoming { countdownLabel = u.label; countdownDays = u.days }

        // Countdown timer
        let timerModel = timer.model

        // Stopwatch (elapsed computed against `now` so the feed is live between controller ticks).
        let stopwatchModel = stopwatch.model

        return LiveActivitySources(
            musicTitle: state.title,
            musicArtist: state.artist,
            musicIsPlaying: state.isPlaying,
            focusPhase: focusModel.isRunning ? focusModel.phase : nil,
            focusRemaining: focusModel.remaining,
            focusIsRunning: focusModel.isRunning,
            focusCompletedInCycle: focusModel.completedInCycle,
            countdownLabel: countdownLabel,
            countdownDaysRemaining: countdownDays,
            timerRemaining: timerModel.remaining,
            timerTotal: timerModel.total,
            timerIsRunning: timerModel.isRunning && !timerModel.isFinished,
            stopwatchElapsed: stopwatchModel.elapsed(at: now),
            stopwatchIsRunning: stopwatchModel.isRunning
        )
    }
}

// MARK: - AUD-2: two streams at once (discovery & mix)

/// Which apps are making sound right now, and what each level should be. Discovery is event driven:
/// one listener on the CoreAudio process list, one on every process's running-output flag, and the
/// MediaRemote notifications. No timer is created here, so an idle Mac runs none of this.
///
/// The engine is `PerAppAudioEngine.shared`, leased while a surface is mounted, so the notch and the
/// SideDeck can drive the same taps without owning them.
@MainActor
final class AudioSessionsCoordinator: ObservableObject {
    static let shared = AudioSessionsCoordinator()

    @Published private(set) var registry = AudioSessionRegistry()
    /// A level that could not be applied to a process, for the surface to show once.
    @Published private(set) var failure: String?

    private let engine: PerAppAudioEngine
    private let nowPlaying: NowPlayingService
    private var leases = 0
    private var processBlock: AudioObjectPropertyListenerBlock?
    private var runningBlocks: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var mediaObservers: [NSObjectProtocol] = []
    private var duck = AudioDuckState()
    private var duckDeadlineWork: DispatchWorkItem?
    /// Streams whose level is being ramped: the ramp owns them until it ends, so a refresh cannot
    /// overwrite the sliding value with the target.
    private var ramping: Set<String> = []
    private var soloSnapshot: [String: Bool]?
    private var playing: Set<String> = []

    init(engine: PerAppAudioEngine = .shared, nowPlaying: NowPlayingService = .shared) {
        self.engine = engine
        self.nowPlaying = nowPlaying
        registry.mode = .stored
    }

    var mode: AudioArbitrationMode {
        get { registry.mode }
        set {
            registry.mode = newValue
            AudioArbitrationMode.stored = newValue
            refresh()
        }
    }

    // MARK: Lifetime

    /// Mount for a surface. The first mount installs the listeners and reads the current streams.
    func acquire() {
        leases += 1
        guard leases == 1 else { return }
        engine.acquire()
        installListeners()
        refresh()
    }

    /// Unmount. The last surface removes every listener and drops the engine lease; nothing keeps
    /// running in the background.
    func release() {
        leases = max(0, leases - 1)
        guard leases == 0 else { return }
        removeListeners()
        engine.release()
    }

    // MARK: Discovery

    private func installListeners() {
        guard processBlock == nil else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
            processBlock = block
        }
        // MediaRemote tells the story for players; the process list covers browser tabs and calls.
        for name in ["kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                     "kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                     "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"] {
            mediaObservers.append(NotificationCenter.default.addObserver(
                forName: NSNotification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    private func removeListeners() {
        if let processBlock {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                    mScope: kAudioObjectPropertyScopeGlobal,
                                                    mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, processBlock)
            self.processBlock = nil
        }
        for (id, var address, block) in runningBlocks {
            AudioObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, block)
        }
        runningBlocks = []
        for observer in mediaObservers { NotificationCenter.default.removeObserver(observer) }
        mediaObservers = []
    }

    /// Watches one process's running-output flag, so a stream that stops fires the same refresh a
    /// start does. Idempotent per object.
    private func watch(_ process: AppAudioProcess) {
        guard !runningBlocks.contains(where: { $0.0 == process.id }) else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        if AudioObjectAddPropertyListenerBlock(process.id, &address, DispatchQueue.main, block) == noErr {
            runningBlocks.append((process.id, address, block))
        }
    }

    /// Rebuilds the list from the two sources and applies the mix. Cheap enough to call on every
    /// event: it reads the process list once and touches no audio when nothing changed.
    func refresh() {
        guard leases > 0 else { return }
        engine.refresh()
        let sessions = mergedSessions()
        let before = playing
        registry.update(sessions)
        playing = Set(registry.sessions.filter(\.isPlaying).map(\.id))
        for process in engine.processes where process.isRunningOutput { watch(process) }
        applyDucking()
        detectStarts(previous: before)
        applyMix()
    }

    /// Media players from MediaRemote first (they own the card), then every CoreAudio output process
    /// that is not one of them. One row per app: the bundle id is the identity.
    private func mergedSessions() -> [AudioSession] {
        var media: [AudioSessionMerge.Stream] = []
        for session in nowPlaying.sessions where !session.bundleID.isEmpty {
            media.append(AudioSessionMerge.Stream(id: session.bundleID, bundleID: session.bundleID,
                                                  name: session.app, title: session.title,
                                                  artist: session.artist, isPlaying: session.isPlaying,
                                                  isMediaPlayer: true))
        }
        let state = nowPlaying.state
        if let title = state.title, !title.isEmpty {
            let id = state.bundleIdentifier ?? state.appName ?? "system.nowPlaying"
            media.append(AudioSessionMerge.Stream(id: id, bundleID: state.bundleIdentifier,
                                                  name: state.appName ?? id, title: title,
                                                  artist: state.artist, isPlaying: state.isPlaying,
                                                  isMediaPlayer: true))
        }
        let processes = engine.processes.filter(\.isRunningOutput).map {
            AudioSessionMerge.Stream(id: $0.storageKey, bundleID: $0.bundleID, name: $0.name,
                                     isMediaPlayer: false)
        }
        var rows = AudioSessionMerge.rows(media: media, processes: processes, at: Date())
        for index in rows.indices {
            guard let old = registry.session(rows[index].id) else { continue }
            rows[index].volume = old.volume
            rows[index].isMuted = old.isMuted
            rows[index].isPinnedPrimary = old.isPinnedPrimary
        }
        return rows
    }

    // MARK: Actions

    func setVolume(_ value: Double, for id: String) {
        registry.setVolume(Float(value), for: id)
        applyMix()
    }

    func toggleMute(_ id: String) {
        guard let session = registry.session(id) else { return }
        registry.setMuted(!session.isMuted, for: id)
        applyMix()
    }

    /// Solo: every other stream goes silent and the chosen one stays audible. The prior mute state is
    /// kept so `clearSolo` can put it back exactly.
    func solo(_ id: String) {
        soloSnapshot = Dictionary(uniqueKeysWithValues: registry.sessions.map { ($0.id, $0.isMuted) })
        registry.solo(id)
        applyMix()
    }

    func clearSolo() {
        guard let snapshot = soloSnapshot else { return }
        for (id, muted) in snapshot where registry.session(id) != nil {
            registry.setMuted(muted, for: id)
        }
        soloSnapshot = nil
        applyMix()
    }

    func cyclePrimary() { registry.cyclePrimary() }

    /// AUD-3: the strip's name button makes that stream the card's primary directly.
    func pin(_ id: String) { registry.pin(id) }

    var soloedID: String? {
        guard soloSnapshot != nil else { return nil }
        return registry.sessions.first(where: { !$0.isMuted })?.id
    }

    // MARK: Wiring

    /// A second playing stream holds the primary music down. The duck ends as soon as a refresh shows
    /// the second stream gone, which the per-process listener and the MediaRemote notice both cause.
    private func applyDucking() {
        let now = Date()
        let active = Set(registry.sessions.filter(\.isPlaying).map(\.id))
        if duck.isDucking {
            guard !duck.refresh(active: active, at: now) else { return }
            endDuck()
        }
        guard registry.mode == .smartDucking, let primary = registry.primary,
              primary.isPlaying, primary.isMediaPlayer,
              let reason = registry.ranked.first(where: { $0.id != primary.id && $0.isPlaying }) else { return }
        duck.begin(ducked: primary.id, reason: reason.id, at: now)
        ramp(primary.id, to: AudioSessionRegistry.duckedGain)
        scheduleDuckDeadline()
    }

    /// The duck ends: the ramp slides the music back to the user's own level and the deadline is
    /// cancelled. Called when the reason stops, and when the deadline fires with no event at all.
    private func endDuck() {
        let id = duck.duckedID
        duck.clear()
        duckDeadlineWork?.cancel()
        duckDeadlineWork = nil
        if let id { ramp(id, to: nil) }
    }

    /// One animation of a stream's gain, in `AudioDuckRamp.steps` writes. Each is a single queued
    /// callback: nothing repeats, and a cancelled duck leaves no timer behind.
    private func ramp(_ id: String, to target: Float?) {
        guard let process = engine.process(for: id) else { return }
        let from = Float(engine.gain(for: process))
        let to = target ?? registry.session(id).map(\.volume) ?? 1
        ramping.insert(id)
        for step in 1...AudioDuckRamp.steps {
            let value = AudioDuckRamp.gain(from: from, to: to, step: step)
            DispatchQueue.main.asyncAfter(deadline: .now() + AudioDuckRamp.stepDelay * Double(step)) { [weak self] in
                guard let self else { return }
                if step == AudioDuckRamp.steps { self.ramping.remove(id) }
                self.engine.setGain(Double(value), for: process)
            }
        }
    }

    /// The bounded safety release: a ducked primary cannot outlive `AudioDuckState.maximumDuration`
    /// even if the secondary dies without any notification reaching us.
    private func scheduleDuckDeadline() {
        duckDeadlineWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        duckDeadlineWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AudioDuckState.maximumDuration + 0.1, execute: work)
    }

    /// A stream that started since the last refresh: in auto-pause mode the player it displaced is
    /// paused through the adapter, not modelled.
    private func detectStarts(previous: Set<String>) {
        guard registry.mode == .autoPausePrevious else { return }
        for id in playing.subtracting(previous) {
            guard let target = registry.autoPauseTarget(starting: id) else { continue }
            nowPlaying.pausePlayer(named: target.appName)
        }
    }

    /// Writes the decided level to the engine, and only when it differs: a no-op refresh must not
    /// rebuild a tap.
    private func applyMix() {
        for session in registry.sessions {
            guard let process = engine.process(for: session.id) else { continue }
            let target = session.isMuted ? 0.0
                : (duck.duckedID == session.id ? Double(AudioSessionRegistry.duckedGain) : Double(session.volume))
            let current = engine.gain(for: process)
            guard !ramping.contains(session.id) else { continue }
            let muted = engine.isMuted(process)
            if muted != (target == 0) {
                engine.setMuted(target == 0, for: process)
            }
            if abs(current - target) > 0.001 {
                engine.setGain(target, for: process)
            }
            failure = engine.failure(for: process).map { _ in session.appName }
        }
    }
}
