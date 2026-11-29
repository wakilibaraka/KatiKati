import AppKit
import CoreGraphics
import OSLog

/// Phase 9e — Caps Lock as Hyper (⌃⌥⇧⌘). **Off by default.**
///
/// How it works: while on, `hidutil` remaps Caps Lock → F18 (restoring the user's own remaps on turn-off
/// and on quit), and a key-events-only `CGEventTap` on its own thread feeds `HyperkeyEngine`; a bound
/// Hyper+key is consumed and fired on the main thread. This is the one deliberate exception to the
/// "no resident global event monitors" rule (documented in HYBRID_PLAN): it listens to **keyboard**
/// events only — never mouse — exists only while the feature is on, and its callback is O(1).
/// Needs the Input Monitoring permission, requested with an explanation, never silently.
@MainActor
final class HyperkeyService {
    var onAction: (ShortcutAction) -> Void = { _ in }
    private let log = Logger(subsystem: "com.katikati.app", category: "hyperkey")

    private var enabled = false
    private var sourceKey: HyperkeySourceKey = .capsLock
    private var config = HyperkeyConfig(forwardToSystem: true)
    private var excludedBundleIDs: Set<String> = []
    private var bindings: [UInt16: ShortcutAction] = [:]
    private var tapThread: Thread?
    private let shared = HyperkeyShared()
    private var frontmostObserver: NSObjectProtocol?

    static var hasPermission: Bool { CGPreflightListenEventAccess() }
    @discardableResult static func requestPermission() -> Bool { CGRequestListenEventAccess() }

    func configure(
        enabled: Bool,
        bindings: [UInt16: ShortcutAction],
        sourceKey: HyperkeySourceKey = .capsLock,
        config: HyperkeyConfig = HyperkeyConfig(forwardToSystem: true),
        excludedBundleIDs: Set<String> = []
    ) {
        self.bindings = bindings
        self.config = config
        self.excludedBundleIDs = excludedBundleIDs
        let sourceChanged = self.sourceKey != sourceKey
        self.sourceKey = sourceKey

        shared.setBindings(bindings)
        shared.setConfig(config)
        shared.setFrontmostExcluded(excludedBundleIDs.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""))

        if !checkedStaleRemap {
            checkedStaleRemap = true
            restoreRemap()
        }

        if enabled, self.enabled, sourceChanged {
            stop()
            start()
        }

        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled { start() } else { stop() }
    }

    private var checkedStaleRemap = false
    private let hidutilQueue = DispatchQueue(label: "com.katikati.hyperkey.hidutil", qos: .userInitiated)
    nonisolated private static let remapKey = "com.katikati.hyperkey.ownedMapping"

    func tearDown() {
        enabled = false
        stop()
    }

    func awaitRemapCleanup() async {
        await withCheckedContinuation { continuation in
            hidutilQueue.async { continuation.resume() }
        }
    }

    // MARK: start / stop

    private func start() {
        guard Self.hasPermission else {
            log.warning("Hyperkey needs Input Monitoring; not starting")
            enabled = false
            return
        }
        observeFrontmostApp()
        shared.onFire = { [weak self] code in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.fire(code) } }
        }
        shared.onTapAlone = { [weak self] action in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.emitTapAction(action) } }
        }
        shared.onDisable = { [weak self] in
            DispatchQueue.main.async { self?.tearDown() }
        }
        let generation = shared.lifetime.start()
        let thread = Thread { [shared, weak self] in
            let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            let refcon = Unmanaged.passUnretained(shared).toOpaque()
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                               options: .defaultTap, eventsOfInterest: mask,
                                               callback: hyperkeyTapCallback, userInfo: refcon) else {
                DispatchQueue.main.async {
                    guard shared.lifetime.isCurrent(generation) else { return }
                    self?.tapFailed()
                }
                return
            }
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            guard let loop = CFRunLoopGetCurrent(), let source else {
                CFMachPortInvalidate(port)
                return
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            if shared.lifetime.register(port, on: loop, generation: generation) {
                DispatchQueue.main.async {
                    guard shared.lifetime.isCurrent(generation) else { return }
                    self?.applyRemap(generation: generation)
                }
                CFRunLoopRun()
            }
            CFMachPortInvalidate(port)
        }
        thread.name = "com.katikati.hyperkey"
        thread.qualityOfService = .userInteractive
        tapThread = thread
        thread.start()
    }

    private func stop() {
        if let obs = frontmostObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            frontmostObserver = nil
        }
        shared.lifetime.stop()
        tapThread = nil
        shared.reset()
        restoreRemap()
    }

    private func tapFailed() {
        log.error("Could not create the keyboard event tap")
        enabled = false
        restoreRemap()
    }

    private func fire(_ code: UInt16) {
        guard enabled, let action = bindings[code] else { return }
        onAction(action)
    }

    private func emitTapAction(_ action: HyperkeyTapAction) {
        guard enabled, CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCode: CGKeyCode
        switch action {
        case .off: return
        case .escape: keyCode = 53
        case .capsLock: keyCode = 57
        }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        for event in [down, up] {
            event.setIntegerValueField(.eventSourceUserData, value: KeyGuardShared.syntheticTag)
            event.post(tap: .cghidEventTap)
        }
    }

    private func observeFrontmostApp() {
        guard frontmostObserver == nil else { return }
        frontmostObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                self.shared.setFrontmostExcluded(bundleID.map { self.excludedBundleIDs.contains($0) } ?? false)
            }
        }
    }

    // MARK: Source key → F18 (`hidutil`), reversible

    private func applyRemap(generation: UInt64) {
        let source = sourceKey.hidUsage
        let lifetime = shared.lifetime
        hidutilQueue.async {
            let defaults = UserDefaults.standard
            guard lifetime.isCurrent(generation), !InputSuspension.shared.isSuspended,
                  defaults.object(forKey: Self.remapKey) == nil,
                  let current = Self.currentMapping(),
                  let next = HyperkeyRemap.installingIfUnmapped(source: source, in: current),
                  lifetime.isCurrent(generation), !InputSuspension.shared.isSuspended else { return }
            defaults.set(NSNumber(value: source), forKey: Self.remapKey)
            if !Self.setMapping(next) {
                PermissionBootstrap.log.error("Hyperkey apply failed; retaining ownership record")
            }
        }
    }

    private func restoreRemap() {
        hidutilQueue.async {
            let defaults = UserDefaults.standard
            guard let owned = defaults.object(forKey: Self.remapKey) as? NSNumber,
                  let current = Self.currentMapping() else { return }
            let cleaned = HyperkeyRemap.removingOwned(source: owned.uint64Value, from: current)
            guard current == cleaned || Self.setMapping(cleaned) else {
                PermissionBootstrap.log.error("Hyperkey restore failed; retaining ownership record")
                return
            }
            defaults.removeObject(forKey: Self.remapKey)
        }
    }

    nonisolated private static func currentMapping() -> [HyperkeyRemap.Mapping]? {
        guard let data = BoundedSystemCommand.run("/usr/bin/hidutil", ["property", "--get", "UserKeyMapping"]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        guard let mappings = HyperkeyRemap.mappingForGlobalWrite(text) else {
            PermissionBootstrap.log.notice("Hyperkey left an ambiguous or per-device mapping untouched")
            return nil
        }
        return mappings
    }

    nonisolated private static func setMapping(_ mappings: [HyperkeyRemap.Mapping]) -> Bool {
        BoundedSystemCommand.run("/usr/bin/hidutil", ["property", "--set", HyperkeyRemap.json(mappings)]) != nil
    }

}

/// State shared with the tap thread. Everything the callback touches is lock-protected and O(1).
final class HyperkeyShared: @unchecked Sendable {
    private let lock = NSLock()
    private var engine = HyperkeyEngine()
    private var boundKeys = Set<UInt16>()
    private var config = HyperkeyConfig(forwardToSystem: true)
    private var frontmostExcluded = false
    let lifetime = InputTapLifetime()
    var onDisable: (() -> Void)?
    var onFire: (UInt16) -> Void = { _ in }
    var onTapAlone: (HyperkeyTapAction) -> Void = { _ in }

    func setBindings(_ b: [UInt16: ShortcutAction]) {
        lock.lock(); boundKeys = Set(b.keys); lock.unlock()
    }
    func setConfig(_ c: HyperkeyConfig) {
        lock.lock(); config = c; lock.unlock()
    }
    func setFrontmostExcluded(_ excluded: Bool) {
        lock.lock()
        frontmostExcluded = excluded
        if excluded { engine.reset() }
        lock.unlock()
    }
    func reset() { lock.lock(); engine.reset(); lock.unlock() }

    func decide(keyCode: UInt16, isDown: Bool, isRepeat: Bool) -> HyperkeyEngine.Decision {
        lock.lock(); defer { lock.unlock() }
        guard !frontmostExcluded else { return .passThrough }
        let keys = boundKeys
        return engine.handle(keyCode: keyCode, isDown: isDown, isRepeat: isRepeat, config: config) { keys.contains($0) }
    }
}

private func hyperkeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let shared = Unmanaged<HyperkeyShared>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        shared.lifetime.disable()
        shared.onDisable?()
        PermissionBootstrap.log.fault("hyperkey tap disabled type=\(type.rawValue)")
        return Unmanaged.passUnretained(event)
    }
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    guard !InputSuspension.shared.isSuspended,
          !InputRecoveryChord.isForceQuit(keyCode: keyCode, flags: event.flags) else {
        return Unmanaged.passUnretained(event)
    }
    guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }
    if event.getIntegerValueField(.eventSourceUserData) == KeyGuardShared.syntheticTag {
        return Unmanaged.passUnretained(event)
    }
    let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    switch shared.decide(keyCode: code, isDown: type == .keyDown, isRepeat: isRepeat) {
    case .passThrough: return Unmanaged.passUnretained(event)
    case .swallow: return nil
    case let .fire(key):
        shared.onFire(key)
        return nil
    case let .forwardWithModifiers(mode):
        var extra: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
        if mode == .hyper { extra.insert(.maskShift) }
        event.flags = event.flags.union(extra)
        return Unmanaged.passUnretained(event)
    case let .tapIfAlone(action):
        shared.onTapAlone(action)
        return nil
    }
}
