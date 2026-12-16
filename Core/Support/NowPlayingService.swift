import AppKit
import AVFoundation
import Combine
import Darwin
import Foundation

// MARK: - MediaRemote Declarations

typealias MRMediaRemoteRegisterForNowPlayingNotificationsFunction = @convention(c) (DispatchQueue) -> Void
typealias MRMediaRemoteGetNowPlayingInfoFunction = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
typealias MRMediaRemoteSendCommandFunction = @convention(c) (UInt, Any?) -> Bool
typealias MRMediaRemoteSetElapsedTimeFunction = @convention(c) (Double) -> Void
typealias MRMediaRemoteGetNowPlayingApplicationPIDFunction = @convention(c) (DispatchQueue, @escaping (pid_t) -> Void) -> Void
typealias MRMediaRemoteGetNowPlayingApplicationIsPlayingFunction = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void

let kMRMediaRemoteNowPlayingInfoTitle = "kMRMediaRemoteNowPlayingInfoTitle"
let kMRMediaRemoteNowPlayingInfoArtist = "kMRMediaRemoteNowPlayingInfoArtist"
let kMRMediaRemoteNowPlayingInfoAlbum = "kMRMediaRemoteNowPlayingInfoAlbum"
let kMRMediaRemoteNowPlayingInfoPlaybackRate = "kMRMediaRemoteNowPlayingInfoPlaybackRate"
let kMRMediaRemoteNowPlayingInfoDuration = "kMRMediaRemoteNowPlayingInfoDuration"
let kMRMediaRemoteNowPlayingInfoElapsedTime = "kMRMediaRemoteNowPlayingInfoElapsedTime"
let kMRMediaRemoteNowPlayingInfoTimestamp = "kMRMediaRemoteNowPlayingInfoTimestamp"
let kMRMediaRemoteNowPlayingInfoArtworkData = "kMRMediaRemoteNowPlayingInfoArtworkData"

// MARK: - NowPlayingState

public struct NowPlayingState: Equatable {
    public var isPlaying: Bool
    public var title: String?
    public var artist: String?
    public var album: String?
    public var bundleIdentifier: String?
    public var appName: String?
    /// Track length, elapsed time as of `elapsedAsOf`, and the playback rate (0 = paused). Use
    /// `progress(at:)` for a live fraction.
    public var duration: TimeInterval?
    public var elapsed: TimeInterval?
    public var elapsedAsOf: Date?
    public var rate: Double = 0
    public var artworkData: Data?
    public var shuffleMode: Bool? = nil
    public var repeatMode: MusicRepeatMode? = nil

    public init(
        isPlaying: Bool,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        bundleIdentifier: String? = nil,
        appName: String? = nil,
        duration: TimeInterval? = nil,
        elapsed: TimeInterval? = nil,
        elapsedAsOf: Date? = nil,
        rate: Double = 0,
        artworkData: Data? = nil,
        shuffleMode: Bool? = nil,
        repeatMode: MusicRepeatMode? = nil
    ) {
        self.isPlaying = isPlaying
        self.title = title
        self.artist = artist
        self.album = album
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.duration = duration
        self.elapsed = elapsed
        self.elapsedAsOf = elapsedAsOf
        self.rate = rate
        self.artworkData = artworkData
        self.shuffleMode = shuffleMode
        self.repeatMode = repeatMode
    }

    /// 0...1 playback progress right now, or nil when unknown (live stream / missing data).
    public func progress(at now: Date) -> Double? {
        NowPlayingProgress.fraction(at: now, elapsed: elapsed, asOf: elapsedAsOf, rate: rate, duration: duration)
    }
}

// The scriptable-player fallback (`AppleScriptNowPlaying`) lives in its own dual-compiled file,
// `Core/Support/AppleScriptNowPlaying.swift`, so its parsing and its script syntax are unit-tested.

// MARK: - System helper

/// MediaRemote answers only a platform-signed process (measured 2026-10-19: the same call is empty from
/// an ad-hoc build and complete from a signed Apple binary). Uses `ungive/mediaremote-adapter` (BSD-3)
/// via `/usr/bin/perl` (preinstalled and platform-signed on every macOS version, ~5 MB RSS, zero Xcode CLT
/// dependency) loading `MediaRemoteAdapter.framework`. Without it or if MediaRemote APIs change, the service
/// falls back seamlessly to in-process MediaRemote and `AppleScriptNowPlaying`.
/// The commands a media card sends to the adapter. The notch card's shuffle and repeat buttons reach
/// the player through this; a test hands in a recorder to read what was dispatched.
protocol NowPlayingCommandSink: AnyObject {
    func setShuffle(_ enabled: Bool)
    func setRepeat(_ mode: MusicRepeatMode)
}

final class NowPlayingHelper: NowPlayingCommandSink {
    private var process: Process?
    private var buffer = Data()
    private var streamParser = MediaRemoteAdapterStream()
    private var resolvedPaths: (script: String, framework: String)?

    /// Called on the main queue with each parsed update; `onExit` when the helper terminates.
    var onUpdate: ((MediaRemoteAdapterStream.Update) -> Void)?
    var onExit: (() -> Void)?

    deinit {
        stop()
    }

    func start() {
        let perl = "/usr/bin/perl"
        guard process == nil, FileManager.default.isExecutableFile(atPath: perl),
              let paths = Self.locateAdapter() else { return }

        resolvedPaths = paths
        streamParser.reset()
        buffer.removeAll(keepingCapacity: false)

        let task = Process()
        let out = Pipe()
        task.executableURL = URL(fileURLWithPath: perl)
        task.arguments = MediaRemoteAdapterStream.streamArguments(
            scriptPath: paths.script,
            frameworkPath: paths.framework
        )
        task.standardOutput = out
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice

        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !Self.shouldClearReadabilityHandler(for: chunk) else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async { self?.consume(chunk) }
        }

        task.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                out.fileHandleForReading.readabilityHandler = nil
                self?.process = nil
                self?.streamParser.reset()
                self?.buffer.removeAll(keepingCapacity: false)
                self?.onExit?()
            }
        }

        guard (try? task.run()) != nil else {
            out.fileHandleForReading.readabilityHandler = nil
            return
        }
        process = task
    }

    func stop() {
        guard let task = process else { return }
        if let out = task.standardOutput as? Pipe {
            out.fileHandleForReading.readabilityHandler = nil
        }
        if task.isRunning { task.terminate() }
        process = nil
    }

    func sendCommand(_ code: UInt) {
        guard let paths = resolvedPaths ?? Self.locateAdapter() else { return }
        Self.runShortCommand(MediaRemoteAdapterStream.sendArguments(
            scriptPath: paths.script,
            frameworkPath: paths.framework,
            command: code
        ))
    }

    func seek(to seconds: Double) {
        guard let paths = resolvedPaths ?? Self.locateAdapter() else { return }
        Self.runShortCommand(MediaRemoteAdapterStream.seekArguments(
            scriptPath: paths.script,
            frameworkPath: paths.framework,
            seconds: seconds
        ))
    }

    func setShuffle(_ enabled: Bool) {
        guard let paths = resolvedPaths ?? Self.locateAdapter() else { return }
        Self.runShortCommand(MediaRemoteAdapterStream.shuffleArguments(
            scriptPath: paths.script,
            frameworkPath: paths.framework,
            enabled: enabled
        ))
    }

    func setRepeat(_ mode: MusicRepeatMode) {
        guard let paths = resolvedPaths ?? Self.locateAdapter() else { return }
        Self.runShortCommand(MediaRemoteAdapterStream.repeatArguments(
            scriptPath: paths.script,
            frameworkPath: paths.framework,
            mode: mode
        ))
    }

    static func shouldClearReadabilityHandler(for chunk: Data) -> Bool {
        chunk.isEmpty
    }

    private func consume(_ chunk: Data) {
        if buffer.count + chunk.count > 4_194_304 {
            buffer.removeAll(keepingCapacity: false)
        }
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer.removeSubrange(buffer.startIndex...end)
            if let update = streamParser.consume(jsonLine: line) {
                onUpdate?(update)
            }
        }
    }

    private static func locateAdapter() -> (script: String, framework: String)? {
        let fm = FileManager.default
        if let scriptPath = Bundle.main.path(forResource: "mediaremote-adapter", ofType: "pl"),
           let frameworksDir = Bundle.main.privateFrameworksPath {
            let frameworkPath = (frameworksDir as NSString).appendingPathComponent("MediaRemoteAdapter.framework")
            let binaryPath = (frameworkPath as NSString).appendingPathComponent("MediaRemoteAdapter")
            if fm.fileExists(atPath: scriptPath), fm.fileExists(atPath: binaryPath) {
                return (scriptPath, frameworkPath)
            }
        }
        return nil
    }

    private static func runShortCommand(_ arguments: [String]) {
        let perl = "/usr/bin/perl"
        guard FileManager.default.isExecutableFile(atPath: perl) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: perl)
            task.arguments = arguments
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
        }
    }
}

// MARK: - NowPlayingService

@MainActor
public final class NowPlayingService: ObservableObject {
    public static let shared = NowPlayingService()

    @Published public private(set) var state: NowPlayingState = NowPlayingState(isPlaying: false)
    /// Whether a player can actually be read right now (Phase 45). `.refused` is the case the surfaces
    /// used to hide: a running Spotify/Music whose Automation grant is missing returned an error that was
    /// thrown away, so the widget said "Not Playing" while the player was playing.
    @Published private(set) var playerAccess: PlayerAccess = .unknown
    /// OW-5a: every running scriptable player with a track, pinned one first. One entry means nothing to
    /// switch between, so the surfaces hide the switcher.
    @Published private(set) var sessions: [MediaSession] = []
    /// The player the surfaces follow once the user has cycled; nil = follow the system-wide reading.
    @Published private(set) var pinnedSessionApp: String?
    
    private var mrGetNowPlayingInfo: MRMediaRemoteGetNowPlayingInfoFunction?
    private var mrSendCommand: MRMediaRemoteSendCommandFunction?
    private var mrSetElapsedTime: MRMediaRemoteSetElapsedTimeFunction?
    private var mrGetPID: MRMediaRemoteGetNowPlayingApplicationPIDFunction?
    private var mrGetIsPlaying: MRMediaRemoteGetNowPlayingApplicationIsPlayingFunction?

    private var activePID: pid_t = 0
    private var cachedAppName: String?
    private var cachedBundleId: String?
    /// Set while the reading comes from the AppleScript fallback, so transport and seek go to that player.
    private var fallbackApp: String?
    private var isReadingFallback = false
    private var lastFallbackRead = Date.distantPast
    private var switcher = MediaSessionSwitcher()
    private var isReadingSessions = false
    private var lastSessionsRead = Date.distantPast
    private var artworkCache: [String: Data] = [:]
    /// NP-R6: last modes each player reported, so a helper reading without modes does not take the
    /// shuffle and repeat buttons away.
    private var modeMemory = MusicModeMemory()
    private var isProbingModes = false
    private var lastModeProbe = Date.distantPast
    private static let modeProbeInterval: TimeInterval = 30
    private let helper = NowPlayingHelper()
    /// Set by `init(forTestingWith:...)`: the adapter is replaced by a recorder, no player process
    /// starts, and AppleScript is never asked which player answers.
    private var commandSinkOverride: NowPlayingCommandSink?
    private var scriptablePlayerOverride: (() -> String?)?

    /// Shuffle and repeat go here: the adapter in the app, the recorder in a test.
    var commandRoute: NowPlayingCommandSink { commandSinkOverride ?? helper }

    /// Ends the `perl` helper before the app goes away. It is a child process of this one, so nothing
    /// reaps it on quit: without this call every launch leaves a `mediaremote-adapter.pl` streaming for
    /// the rest of the login session. `applicationWillTerminate` is the one place that runs on every
    /// normal quit, including the limited-mode and permission-recovery exits.
    public func stopHelper() { helper.stop() }
    /// True while the helper's system-wide reading is what the state shows: it then outranks the
    /// scriptable fallback, and transport goes through the helper so nothing is sent twice.
    private var helperHasTrack = false
    /// AppleScript blocks the thread it runs on, so the fallback is throttled to this interval.
    private static let fallbackInterval: TimeInterval = 2
    /// Reading every player costs an AppleScript run each; the switcher only needs to know who is alive.
    private static let sessionsInterval: TimeInterval = 5
    private static let artworkCacheLimit = 8
    
    public init() {
        helper.onUpdate = { [weak self] in self?.apply(helperUpdate: $0) }
        helper.onExit = { [weak self] in
            guard let self, self.helperHasTrack else { return }
            self.helperHasTrack = false
            self.state = NowPlayingState(isPlaying: false)
        }
        helper.start()
        // Dynamically load MediaRemote
        let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
        guard handle != nil else { return }
        
        if let registerFunc = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let register = unsafeBitCast(registerFunc, to: MRMediaRemoteRegisterForNowPlayingNotificationsFunction.self)
            register(DispatchQueue.main)
        }
        
        if let getInfoFunc = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
            mrGetNowPlayingInfo = unsafeBitCast(getInfoFunc, to: MRMediaRemoteGetNowPlayingInfoFunction.self)
        }
        
        if let sendCommandFunc = dlsym(handle, "MRMediaRemoteSendCommand") {
            mrSendCommand = unsafeBitCast(sendCommandFunc, to: MRMediaRemoteSendCommandFunction.self)
        }

        if let setElapsedFunc = dlsym(handle, "MRMediaRemoteSetElapsedTime") {
            mrSetElapsedTime = unsafeBitCast(setElapsedFunc, to: MRMediaRemoteSetElapsedTimeFunction.self)
        }

        if let getPIDFunc = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID") {
            mrGetPID = unsafeBitCast(getPIDFunc, to: MRMediaRemoteGetNowPlayingApplicationPIDFunction.self)
        }

        if let getIsPlayingFunc = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") {
            mrGetIsPlaying = unsafeBitCast(getIsPlayingFunc, to: MRMediaRemoteGetNowPlayingApplicationIsPlayingFunction.self)
        }
        
        // Listen to all relevant MediaRemote notifications across macOS
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(nowPlayingInfoDidChange), name: NSNotification.Name("kMRMediaRemoteNowPlayingInfoDidChangeNotification"), object: nil)
        nc.addObserver(self, selector: #selector(nowPlayingInfoDidChange), name: NSNotification.Name("kMRMediaRemoteNowPlayingApplicationDidChangeNotification"), object: nil)
        nc.addObserver(self, selector: #selector(nowPlayingInfoDidChange), name: NSNotification.Name("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"), object: nil)
        nc.addObserver(self, selector: #selector(nowPlayingInfoDidChange), name: NSNotification.Name("kMRMediaRemoteNowPlayingPlaybackQueueDidChangeNotification"), object: nil)
        
        refresh()
        refreshSessions()
    }
    
    @objc private func nowPlayingInfoDidChange() {
        refresh()
    }
    
    /// A write that changes nothing must not wake SwiftUI: MediaRemote sends a now-playing change about
    /// once a second even while a player is paused, and an equal assignment republishes every surface.
    private func publish(_ next: NowPlayingState) {
        let changed = state != next
        if changed { state = next }
        if ProcessInfo.processInfo.environment["KATI_TRACE_NOWPLAYING"] != nil {
            FileHandle.standardError.write(Data((changed ? "nowplaying publish\n" : "nowplaying skip\n").utf8))
        }
    }

    public func refresh() {
        // First resolve the active playing application PID if possible
        if let getPID = mrGetPID {
            getPID(DispatchQueue.main) { [weak self] pid in
                guard let self else { return }
                self.activePID = pid
                if pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
                    self.cachedAppName = app.localizedName
                    self.cachedBundleId = app.bundleIdentifier
                } else {
                    self.cachedAppName = nil
                    self.cachedBundleId = nil
                }
                self.queryNowPlayingInfo()
            }
        } else {
            queryNowPlayingInfo()
        }
        readFallbackIfIdle()
        refreshSessions()
    }

    // MARK: - OW-5a: several sessions

    private static func runningScriptablePlayers() -> (spotify: Bool, music: Bool) {
        (!NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty,
         !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty)
    }

    /// Re-reads the running players, at most once per `sessionsInterval` unless forced. A pinned player that
    /// has gone away clears the pin, so the surfaces fall back to the system-wide reading instead of freezing.
    public func refreshSessions(force: Bool = false) {
        guard !isReadingSessions,
              force || Date().timeIntervalSince(lastSessionsRead) >= Self.sessionsInterval else { return }
        let running = Self.runningScriptablePlayers()
        guard running.spotify || running.music else {
            lastSessionsRead = Date()
            if switcher.pinnedBundleID != nil {
                switcher.clearPin()
                pinnedSessionApp = nil
            }
            if !sessions.isEmpty { sessions = [] }
            return
        }
        isReadingSessions = true
        lastSessionsRead = Date()
        let script = MediaSessions.source(includeSpotify: running.spotify, includeMusic: running.music)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let raw = Self.runAppleScript(script)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isReadingSessions = false
                let found = MediaSessions.parse(raw)
                if let pinned = self.switcher.pinnedBundleID, !found.contains(where: { $0.bundleID == pinned }) {
                    self.switcher.clearPin()
                    self.pinnedSessionApp = nil
                }
                self.sessions = MediaSessions.ordered(found, pinned: self.switcher.pinnedBundleID)
            }
        }
    }

    /// Cycles the surfaces through the open players, wrapping. The chosen player is read immediately, so the
    /// card swaps on the press instead of waiting out the fallback interval.
    public func cycleSession(forward: Bool = true) {
        guard sessions.count > 1 else { return }
        guard let bundleID = switcher.cycle(among: sessions, forward: forward) else { return }
        pinnedSessionApp = MediaSessions.app(forBundleID: bundleID)
        sessions = MediaSessions.ordered(sessions, pinned: bundleID)
        lastFallbackRead = .distantPast
        isReadingFallback = false
        readFallback()
    }

    /// MediaRemote can stay completely silent for an ad-hoc-signed process — measured 2026-10-16 with a
    /// minimal `dlopen` probe, none of the three callbacks above fires at all (the earlier measurement
    /// saw an empty dictionary instead). `queryNowPlayingInfo()` then never runs, so the scriptable
    /// players are read from here instead, at most once per `fallbackInterval`.
    ///
    /// Phase 47: that read no longer stops at the first track. Reading only while the state was empty
    /// froze the surfaces on it — a track changed in the player, or skipped by the surfaces' own Next,
    /// never appeared, so those buttons read as dead. The rule is now
    /// `AppleScriptNowPlaying.fallbackIsLive`, and MediaRemote's own answer still wins and ends the
    /// polling the moment it arrives.
    private func readFallbackIfIdle() {
        guard AppleScriptNowPlaying.fallbackIsLive(fallbackApp: fallbackApp, title: state.title) else { return }
        readFallback()
    }

    private func queryNowPlayingInfo() {
        guard let getInfo = mrGetNowPlayingInfo else {
            readFallback()          // framework missing: the scriptable players are the only route left
            return
        }
        getInfo(DispatchQueue.main) { [weak self] info in
            guard let self else { return }
            let title = info[kMRMediaRemoteNowPlayingInfoTitle] as? String
            guard let title, !title.isEmpty else {
                // MediaRemote answered nothing (an unsigned process gets an empty dictionary, measured
                // 2026-10-16): read the scriptable players and leave the transport to them.
                readFallback()
                return
            }
            self.fallbackApp = nil
            let artist = info[kMRMediaRemoteNowPlayingInfoArtist] as? String
            let album = info[kMRMediaRemoteNowPlayingInfoAlbum] as? String
            let rate = info[kMRMediaRemoteNowPlayingInfoPlaybackRate] as? Double ?? 0.0

            let duration = info[kMRMediaRemoteNowPlayingInfoDuration] as? Double
            let elapsed = info[kMRMediaRemoteNowPlayingInfoElapsedTime] as? Double
            let elapsedAsOf = info[kMRMediaRemoteNowPlayingInfoTimestamp] as? Date
            let artworkData = info[kMRMediaRemoteNowPlayingInfoArtworkData] as? Data

            // Also check MRMediaRemoteGetNowPlayingApplicationIsPlaying for extra confirmation
            if let getIsPlaying = self.mrGetIsPlaying {
                getIsPlaying(DispatchQueue.main) { [weak self] isAppPlaying in
                    guard let self else { return }
                    let playing = isAppPlaying || rate > 0.0
                    if self.playerAccess != .readable { self.playerAccess = .readable }
                    self.publish(NowPlayingState(
                        isPlaying: playing,
                        title: title,
                        artist: artist,
                        album: album,
                        bundleIdentifier: self.cachedBundleId,
                        appName: self.cachedAppName,
                        duration: duration,
                        elapsed: elapsed,
                        elapsedAsOf: elapsedAsOf,
                        rate: rate > 0.0 ? rate : (playing ? 1.0 : 0.0),
                        artworkData: artworkData
                    ))
                }
            } else {
                let playing = rate > 0.0
                if self.playerAccess != .readable { self.playerAccess = .readable }
                self.publish(NowPlayingState(
                    isPlaying: playing,
                    title: title,
                    artist: artist,
                    album: album,
                    bundleIdentifier: self.cachedBundleId,
                    appName: self.cachedAppName,
                    duration: duration,
                    elapsed: elapsed,
                    elapsedAsOf: elapsedAsOf,
                    rate: rate,
                    artworkData: artworkData
                ))
            }
        }
    }
    
    // MARK: AppleScript fallback

    /// Runs the script on a background queue and hops back to publish. Called only when MediaRemote
    /// gave nothing, at most once per `fallbackInterval` and never twice at a time.
    private func readFallback() {
        let now = Date()
        guard !isReadingFallback, now.timeIntervalSince(lastFallbackRead) >= Self.fallbackInterval else { return }
        let running = Self.runningScriptablePlayers()
        let pinned = pinnedSessionApp
        let script: String = {
            if let pinned {
                let isRunning = (pinned == "Spotify" && running.spotify) || (pinned == "Music" && running.music)
                return isRunning ? MediaSessions.readingSource(for: pinned) : ""
            }
            return AppleScriptNowPlaying.source(includeSpotify: running.spotify, includeMusic: running.music)
        }()
        guard !script.isEmpty else {
            lastFallbackRead = now
            playerAccess = .unknown
            if fallbackApp != nil {
                fallbackApp = nil
                state = NowPlayingState(isPlaying: false)
            }
            return
        }
        isReadingFallback = true
        lastFallbackRead = now
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // OW-5a: a pinned player is read directly, so the switch is not undone by the next system reading.
            let raw = Self.runAppleScript(script)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isReadingFallback = false
                guard !self.helperHasTrack else { return }
                guard let reading = AppleScriptNowPlaying.parse(raw) else {
                    // Nothing scriptable is playing — or a running player refused the ask. The refusal is
                    // the one case the surfaces must speak up about instead of showing "Not Playing"
                    // (Phase 45); with no player running there is nothing to explain.
                    self.playerAccess = PlayerAccess.probe(scriptOutput: raw)
                    // Drop a stale reading instead of showing a dead track.
                    guard self.fallbackApp != nil else { return }
                    self.fallbackApp = nil
                    self.state = NowPlayingState(isPlaying: false)
                    return
                }
                self.apply(reading)
            }
        }
    }

    private func apply(helperUpdate update: MediaRemoteAdapterStream.Update) {
        guard update.hasTrack, let title = update.title, !title.isEmpty else {
            // Nothing playing system-wide: hand the surfaces back to the scriptable players.
            guard helperHasTrack else { return }
            helperHasTrack = false
            state = NowPlayingState(isPlaying: false)
            return
        }
        let artist = update.artist
        let sameTrack = helperHasTrack && state.title == title && state.artist == artist
            && state.album == update.album && state.duration == update.duration
            && state.bundleIdentifier == update.bundleIdentifier
        let resolvedAppName: String? = {
            if let bid = update.bundleIdentifier,
               let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first,
               let name = app.localizedName, !name.isEmpty {
                return name
            }
            if let pid = update.processIdentifier, pid > 0,
               let app = NSRunningApplication(processIdentifier: pid),
               let name = app.localizedName, !name.isEmpty {
                return name
            }
            return nil
        }()
        let modes = modeMemory.resolving(
            bundleIdentifier: update.bundleIdentifier,
            shuffle: update.shuffleMode,
            repeat: update.repeatMode
        )
        modeMemory.record(bundleIdentifier: update.bundleIdentifier,
                          shuffle: update.shuffleMode,
                          repeat: update.repeatMode)
        let next = NowPlayingState(
            isPlaying: update.isPlaying,
            title: title,
            artist: artist,
            album: update.album,
            bundleIdentifier: update.bundleIdentifier,
            appName: resolvedAppName,
            duration: update.duration,
            elapsed: update.elapsed,
            elapsedAsOf: update.timestamp ?? Date(),
            rate: update.rate,
            artworkData: update.artworkData ?? (sameTrack ? state.artworkData : nil),
            shuffleMode: modes.shuffle,
            repeatMode: modes.repeatMode
        )
        var quiet = next
        quiet.elapsed = state.elapsed
        quiet.elapsedAsOf = state.elapsedAsOf
        // The surfaces extrapolate the position themselves, so a one-second tick that merely agrees with
        // that extrapolation is not worth a publish (every surface would re-render each second).
        if sameTrack, quiet == state,
           let expected = NowPlayingProgress.elapsed(at: next.elapsedAsOf ?? Date(), elapsed: state.elapsed, asOf: state.elapsedAsOf, rate: state.rate, duration: state.duration),
           let actual = next.elapsed, abs(expected - actual) < 1.5 { return }
        helperHasTrack = true
        fallbackApp = nil
        playerAccess = .readable
        state = next
        probeModesIfNeeded()
    }

    /// NP-R6: MediaRemote answers no shuffle/repeat for Music, and the AppleScript fallback only runs while
    /// the helper has no track. This reads the modes once when a new track has none, at most once per
    /// `modeProbeInterval`, so the controls appear without polling the player on a timer.
    private func probeModesIfNeeded() {
        guard state.shuffleMode == nil, state.repeatMode == nil, !isProbingModes,
              Date().timeIntervalSince(lastModeProbe) >= Self.modeProbeInterval,
              let bundle = state.bundleIdentifier,
              bundle == "com.apple.Music" || bundle == "com.spotify.client" else { return }
        let running = Self.runningScriptablePlayers()
        guard running.spotify || running.music else { return }
        isProbingModes = true
        lastModeProbe = Date()
        let script = MediaSessions.readingSource(for: bundle == "com.spotify.client" ? "Spotify" : "Music")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let raw = Self.runAppleScript(script)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isProbingModes = false
                guard let reading = AppleScriptNowPlaying.parse(raw),
                      reading.bundleIdentifier == bundle else { return }
                self.modeMemory.record(bundleIdentifier: bundle,
                                       shuffle: reading.shuffleMode,
                                       repeat: reading.repeatMode)
                guard self.state.bundleIdentifier == bundle else { return }
                var next = self.state
                next.shuffleMode = next.shuffleMode ?? reading.shuffleMode
                next.repeatMode = next.repeatMode ?? reading.repeatMode
                if next != self.state { self.state = next }
            }
        }
    }

    private func apply(_ reading: AppleScriptNowPlaying.Reading) {
        let sameTrack = matchesArtworkRecording(reading)
        playerAccess = .readable
        modeMemory.record(bundleIdentifier: reading.bundleIdentifier,
                          shuffle: reading.shuffleMode,
                          repeat: reading.repeatMode)
        fallbackApp = reading.app
        state = NowPlayingState(
            isPlaying: reading.isPlaying,
            title: reading.title,
            artist: reading.artist,
            album: reading.album,
            bundleIdentifier: reading.bundleIdentifier,
            appName: reading.app,
            duration: reading.duration > 0 ? reading.duration : nil,
            elapsed: reading.position,
            elapsedAsOf: Date(),
            rate: reading.isPlaying ? 1 : 0,
            artworkData: sameTrack ? state.artworkData : artworkCache[artworkKey(reading)],
            shuffleMode: reading.shuffleMode,
            repeatMode: reading.repeatMode
        )
        if !sameTrack { loadArtwork(for: reading) }
    }

    private func matchesArtworkRecording(_ reading: AppleScriptNowPlaying.Reading) -> Bool {
        state.bundleIdentifier == reading.bundleIdentifier && state.title == reading.title
            && state.artist == reading.artist && state.album == reading.album
            && state.duration == (reading.duration > 0 ? reading.duration : nil)
    }

    /// Artwork is cached per track, so the 2 s re-read never re-downloads (Spotify) or re-reads (Music).
    private func artworkKey(_ reading: AppleScriptNowPlaying.Reading) -> String {
        reading.artworkURL?.absoluteString ?? "\(reading.app)|\(reading.artist)|\(reading.album)|\(reading.title)|\(reading.duration)"
    }

    private func loadArtwork(for reading: AppleScriptNowPlaying.Reading) {
        let key = artworkKey(reading)
        defer {
            while artworkCache.count > Self.artworkCacheLimit, let oldest = artworkCache.keys.first(where: { $0 != key }) {
                artworkCache.removeValue(forKey: oldest)
            }
        }
        guard artworkCache[key] == nil else { return }
        if let url = reading.artworkURL {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data, !data.isEmpty else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.artworkCache[key] = data
                    if self.matchesArtworkRecording(reading) { self.state.artworkData = data }
                }
            }.resume()
        } else if let file = reading.artworkFile {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let data = try? Data(contentsOf: file)
                try? FileManager.default.removeItem(at: file)
                guard let data, !data.isEmpty else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.artworkCache[key] = data
                    if self.matchesArtworkRecording(reading) { self.state.artworkData = data }
                }
            }
        }
    }

    /// The player a transport command addresses, or nil when nothing scriptable can be commanded.
    private var scriptablePlayer: String? {
        if let scriptablePlayerOverride { return scriptablePlayerOverride() }
        return AppleScriptNowPlaying.transportTarget(fallbackApp: fallbackApp, bundleIdentifier: state.bundleIdentifier)
    }

    /// Builds a service that sends shuffle and repeat to `sink`, starts no adapter process and runs no
    /// AppleScript. `state` arrives as given, so a player that reports no mode can be posed exactly.
    init(forTestingWith sink: NowPlayingCommandSink,
         scriptablePlayer: @escaping () -> String?,
         state: NowPlayingState) {
        commandSinkOverride = sink
        scriptablePlayerOverride = scriptablePlayer
        self.state = state
    }

    /// Transport for the fallback player: the private framework command goes nowhere in an unsigned
    /// build, so this is the one that has to work — through the player the *reading* named. Phase 47: it
    /// used to be sent only when the state carried Spotify's or Music's bundle id, which is the value the
    /// fallback reading is what sets and the silent MediaRemote never set at all.
    private func fallbackTransport(_ command: String) {
        guard !helperHasTrack, let app = scriptablePlayer else { return }
        executeAppleScript("tell application \"" + app + "\" to " + command)
        reRead(after: 0.4)
    }

    /// The player applies a transport command a beat after it returns, so the surfaces ask again instead
    /// of waiting out the 2 s poll — otherwise a press reads as dead (Phase 47).
    private func reRead(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lastFallbackRead = .distantPast
            self.readFallback()
        }
    }

    /// The surface must not wait for the player to confirm a press. Only applied when a scriptable player
    /// actually took the command: with none, nothing moved and the state must not claim it did.
    private func optimistically(_ mutate: (inout NowPlayingState) -> Void) {
        guard scriptablePlayer != nil || helperHasTrack else { return }
        var next = state
        mutate(&next)
        state = next
    }

    /// Shuffle and repeat move the drawn state even when the player reports no mode and no scriptable
    /// player answers: the adapter route still takes the command. The next read corrects a refusal.
    private func optimisticModeChange(_ mutate: (inout NowPlayingState) -> Void) {
        var next = state
        mutate(&next)
        state = next
    }

    /// Play/pause is the one command whose own state the surfaces draw (the glyph, the ring), and the
    /// player reports it back a beat later: flip it now, moving the position's reference to the flip so
    /// the bar does not jump when the re-read lands (Phase 47).
    private func optimisticPlay(_ isPlaying: Bool) {
        optimistically { state in
            guard state.isPlaying != isPlaying else { return }
            state.elapsedAsOf = Date()
            state.isPlaying = isPlaying
            state.rate = isPlaying ? 1 : 0
        }
    }

    /// Synchronous script run on a background queue via `osascript` so AppleEvents never invoke
    /// non-thread-safe `NSAppleScript` off the main thread. Empty string on any failure.
    nonisolated private static func runAppleScript(_ source: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ""
        }
        input.fileHandleForWriting.write(Data(source.utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// One route per press: the helper when it is the live source, the in-process framework otherwise.
    private func sendCommand(_ code: UInt) {
        if helperHasTrack { helper.sendCommand(code) } else if let send = mrSendCommand { _ = send(code, nil) }
    }

    public func play() {
        sendCommand(0)
        optimisticPlay(true)
        fallbackTransport("play")
    }

    public func pause() {
        sendCommand(1)
        optimisticPlay(false)
        fallbackTransport("pause")
    }

    public func togglePlayPause() {
        sendCommand(2)
        optimisticPlay(!state.isPlaying)
        fallbackTransport("playpause")
    }

    /// MRMediaRemoteCommandNextTrack = 4, PreviousTrack = 5. The skip itself is the player's; the new
    /// track comes back on the forced re-read, so the surfaces follow the button (Phase 47).
    public func nextTrack() {
        sendCommand(4)
        fallbackTransport("next track")
    }

    public func previousTrack() {
        sendCommand(5)
        fallbackTransport("previous track")
    }

    public func seek(to seconds: Double) {
        if helperHasTrack { helper.seek(to: seconds) } else { mrSetElapsedTime?(seconds) }
        optimistically { state in
            state.elapsed = Swift.max(0, seconds)
            state.elapsedAsOf = Date()
        }
        fallbackTransport("set player position to " + String(Swift.max(0, seconds)))
    }

    /// AUD-2: pauses one named scriptable player. Auto-pause uses it on the stream it displaces; a
    /// player the fallback cannot address is left alone rather than guessed at.
    @discardableResult
    func pausePlayer(named app: String) -> Bool {
        guard MediaSessions.known.contains(where: { $0.app == app }) else { return false }
        executeAppleScript("tell application \"" + app + "\" to pause")
        return true
    }

    public func setShuffle(_ enabled: Bool) {
        // A player that reports no mode still takes the command (Spotify, browsers). At least one
        // adapter route must accept it; when none does, the optimistic state simply reads back.
        optimisticModeChange { $0.shuffleMode = enabled }
        // The adapter's own shuffle command reaches the system player even when the helper holds no
        // track (a browser, a player that reports nothing). A scriptable player keeps its single
        // AppleScript route so the toggle is never sent twice.
        if helperHasTrack || scriptablePlayer == nil {
            commandRoute.setShuffle(enabled)
        } else if let app = scriptablePlayer {
            fallbackTransport(app == "Spotify" ? "set shuffling to \(enabled)" : "set shuffle enabled to \(enabled)")
        }
    }

    public func toggleShuffle() {
        // Unreported means off, which is what the button draws.
        setShuffle(!(state.shuffleMode ?? false))
    }

    public func cycleRepeat() {
        let current = state.repeatMode ?? .off
        let next: MusicRepeatMode = (!helperHasTrack && scriptablePlayer == "Spotify")
            ? (current == .off ? .all : .off)
            : current.next
        optimisticModeChange { $0.repeatMode = next }
        if helperHasTrack || scriptablePlayer == nil {
            commandRoute.setRepeat(next)
        } else if let app = scriptablePlayer {
            fallbackTransport(app == "Spotify" ? "set repeating to \(next != .off)" : "set song repeat to \(next.rawValue)")
        }
    }

    private func executeAppleScript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Self.runAppleScript(source)
        }
    }
}

// MARK: - Phase 50g: Opt-in Synced Lyrics Store (lrclib.net)

@MainActor
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()
    @Published private var results: [LyricsRecording: LyricsLookupResult] = [:]
    private var inFlight: Set<LyricsRecording> = []

    func lines(for state: NowPlayingState) -> [LyricsLine] {
        LyricsRecording(state).flatMap { results[$0]?.lines } ?? []
    }

    func state(for state: NowPlayingState) -> LyricsLookupState {
        LyricsRecording(state).flatMap { results[$0]?.state } ?? .idle
    }

    func loadIfNeeded(for state: NowPlayingState) {
        guard UserDefaults.standard.bool(forKey: LyricsTrack.enabledKey),
              let recording = LyricsRecording(state), let url = recording.requestURL,
              results[recording] == nil, inFlight.insert(recording).inserted else { return }
        results[recording] = .searching
        var request = URLRequest(url: url)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        request.setValue("KatiKati/\(version) (https://github.com/wakilibaraka/KatiKati)", forHTTPHeaderField: "User-Agent")
        Task { [request] in
            let result: LyricsLookupResult
            if let (data, response) = try? await URLSession.shared.data(for: request) {
                result = LyricsLookup.classify(
                    status: (response as? HTTPURLResponse)?.statusCode ?? 0,
                    data: data, recording: recording
                )
            } else {
                result = .unavailable
            }
            inFlight.remove(recording)
            results[recording] = result
        }
    }
}

// MARK: - ML-6: local audio player (§5.9)

/// A local file player that feeds the music surfaces **without** becoming the system Now Playing app
/// (§2.4). It publishes the same `NowPlayingState` shape, so the card, the lock screen and the wallpaper
/// read it exactly like a system player — there is no second UI path.
@MainActor
final class LocalAudioPlayer: NSObject, ObservableObject {
    static let shared = LocalAudioPlayer()

    @Published private(set) var state = NowPlayingState(isPlaying: false)
    @Published private(set) var isActive = false

    private var player: AVAudioPlayer?

    func play(url: URL) {
        player?.stop()
        guard let next = try? AVAudioPlayer(contentsOf: url) else { return }
        next.prepareToPlay()
        next.play()
        player = next
        isActive = true
        state = NowPlayingState(
            isPlaying: true,
            title: url.deletingPathExtension().lastPathComponent,
            artist: String(localized: "Local File"),
            bundleIdentifier: "com.katikati.local",
            appName: "KatiKati",
            duration: next.duration,
            elapsed: 0,
            elapsedAsOf: Date(),
            rate: 1
        )
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            state.isPlaying = false
            state.rate = 0
            state.elapsed = player.currentTime
            state.elapsedAsOf = Date()
        } else {
            player.play()
            state.isPlaying = true
            state.rate = 1
            state.elapsed = player.currentTime
            state.elapsedAsOf = Date()
        }
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let clamped = min(max(time, 0), player.duration)
        player.currentTime = clamped
        state.elapsed = clamped
        state.elapsedAsOf = Date()
    }

    func stop() {
        player?.stop()
        player = nil
        isActive = false
        state = NowPlayingState(isPlaying: false)
    }
}

// MARK: - ML-5: Discord Rich Presence over the local IPC socket

/// Opt-in, event-driven, dependency-free. It connects to `discord-ipc-N` only when a track changes and an
/// application id is configured, sends one SET_ACTIVITY frame, and closes. No polling, no reconnect loop, and
/// a missing Discord is a silent no-op — never an error path the user has to see.
@MainActor
final class DiscordPresence {
    static let shared = DiscordPresence()

    private let queue = DispatchQueue(label: "com.katikati.discord-ipc", qos: .utility)
    private var lastKey: String?
    private var cancellable: AnyCancellable?

    func start(service: NowPlayingService) {
        guard cancellable == nil else { return }
        cancellable = service.$state
            .removeDuplicates { lhs, rhs in
                lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.isPlaying == rhs.isPlaying
            }
            .sink { [weak self] state in self?.publish(state) }
    }

    private func publish(_ state: NowPlayingState) {
        guard MusicSurfaceConfig.isDiscordPresenceEnabled, let clientID = MusicSurfaceConfig.discordClientID else { return }
        let key = "\(state.title ?? "")|\(state.artist ?? "")|\(state.isPlaying)"
        guard key != lastKey else { return }
        lastKey = key
        let title = state.title
        let artist = state.artist
        let isPlaying = state.isPlaying
        let elapsed = state.elapsed
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        queue.async {
            Self.deliver(clientID: clientID, title: title, artist: artist, isPlaying: isPlaying, elapsed: elapsed, pid: pid)
        }
    }

    nonisolated private static func deliver(clientID: String, title: String?, artist: String?,
                                            isPlaying: Bool, elapsed: TimeInterval?, pid: Int) {
        guard let fd = connect() else { return }
        defer { close(fd) }
        send(opcode: 0, payload: ["v": 1, "client_id": clientID], to: fd)
        var activity: [String: Any] = ["instance": false]
        if let title, !title.isEmpty {
            activity["details"] = title
            if let artist, !artist.isEmpty { activity["state"] = artist }
            activity["timestamps"] = isPlaying ? ["start": Int(Date().timeIntervalSince1970 - (elapsed ?? 0))] : [:]
            activity["assets"] = ["large_text": title]
            send(opcode: 1, payload: ["cmd": "SET_ACTIVITY",
                                      "args": ["pid": pid, "activity": activity],
                                      "nonce": UUID().uuidString], to: fd)
        } else {
            send(opcode: 1, payload: ["cmd": "SET_ACTIVITY",
                                      "args": ["pid": pid],
                                      "nonce": UUID().uuidString], to: fd)
        }
    }

    /// Discord exposes `discord-ipc-0…9` in the per-user temp directory; uses non-blocking `O_NONBLOCK` + `SO_NOSIGPIPE`.
    nonisolated private static func connect() -> Int32? {
        let base = NSTemporaryDirectory()
        for index in 0..<10 {
            let path = (base as NSString).appendingPathComponent("discord-ipc-\(index)")
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            var nosigpipe: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(fd, F_GETFL, 0)
            if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let capacity = MemoryLayout.size(ofValue: address.sun_path)
            guard path.utf8.count < capacity else { close(fd); continue }
            withUnsafeMutablePointer(to: &address.sun_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { dest in
                    _ = path.withCString { strncpy(dest, $0, capacity - 1) }
                }
            }
            let size = socklen_t(MemoryLayout<sockaddr_un>.size)
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, size) }
            }
            if result == 0 { return fd }
            if errno == EINPROGRESS {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                if Darwin.poll(&pfd, 1, 50) > 0, (pfd.revents & Int16(POLLOUT)) != 0 {
                    var sockErr: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    if getsockopt(fd, SOL_SOCKET, SO_ERROR, &sockErr, &len) == 0, sockErr == 0 { return fd }
                }
            }
            close(fd)
        }
        return nil
    }

    nonisolated private static func send(opcode: Int, payload: [String: Any], to fd: Int32) {
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var frame = Data()
        var header = (UInt32(opcode) | (UInt32(body.count) << 8)).littleEndian
        withUnsafeBytes(of: &header) { frame.append(contentsOf: $0) }
        frame.append(body)
        frame.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if n > 0 { sent += n; continue }
                if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    guard Darwin.poll(&pfd, 1, 50) > 0 else { break }
                    continue
                }
                break
            }
        }
    }
}

/// A cheap, stable identity for artwork bytes. MediaRemote re-sends the same image with different sizes and
/// framing, so `data.count` is not an identity — hashing a prefix is. Used for the wallpaper cache key and
/// the palette cache, so neither re-renders while the track is unchanged.
enum MusicArtworkSignature {
    static func of(_ data: Data?) -> Int {
        guard let data, !data.isEmpty else { return 0 }
        var hash: UInt64 = 0xcbf29ce484222325
        let prefix = data.prefix(8192)
        for byte in prefix {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        hash ^= UInt64(data.count)
        hash = hash &* 0x100000001b3
        return Int(truncatingIfNeeded: hash)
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

/// One shared system-wide now-playing reader for every music surface (created on first use).
@MainActor
enum DesktopWidgetServices {
    static let nowPlaying = NowPlayingService.shared
}
