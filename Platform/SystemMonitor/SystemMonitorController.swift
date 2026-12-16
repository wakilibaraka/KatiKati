import AppKit
import Combine
import Foundation

/// Drives the System monitor flyout. Lazy and ref-counted like `SystemStatusService`: the 1 s timer exists only
/// while at least one view is on screen, so a closed flyout costs nothing.
@MainActor
final class SystemMonitorController: ObservableObject {
    static let shared = SystemMonitorController()

    @Published private(set) var snapshot = SystemSnapshot()
    /// OW-4: read once when the controller is created; the Rig card only formats it after that.
    @Published private(set) var rigSpec = MacRigSpecSnapshot.current()
    /// OW-2: true while a full-screen app or Low Power Mode has the sampler on its slow cadence.
    @Published private(set) var isThrottled = false
    private var timer: Timer?
    private var currentInterval: TimeInterval = 1
    private(set) var holders = 0
    var isSampling: Bool { timer != nil }
    /// A short chain after a real signal, never a standing pulse: a few one-second samples let a
    /// moving number settle, then the controller sleeps until the next signal.
    private var remainingBurst = 0
    private var signals: [NSObjectProtocol] = []
    private var notchObserver: AnyCancellable?
    private var screenLockObserver: AnyCancellable?
    private var screenLocked = false
    private var lastCPU: CPUTicks?
    private var lastNet: NetCounters?
    private var lastDisk: DiskCounters?
    private var lastTime = Date()
    private var ticksSinceDiskStat = 0
    private static let diskStatIntervalTicks = 15

    func acquire() {
        holders += 1
        guard holders == 1 else { return }
        installSignals()
        installScreenLockObserver()
        lastCPU = SystemMonitorSampler.cpuTicks()
        lastNet = SystemMonitorSampler.network()
        lastDisk = SystemMonitorSampler.diskCounters()
        lastTime = Date()
        ticksSinceDiskStat = Self.diskStatIntervalTicks
        refresh()
        kick()
    }

    /// The real moments when a displayed number can move: an app appears, goes away or comes to the
    /// front, a display changes, the Mac wakes, or the notch opens and closes. Between them a static
    /// screen is not worth a wake.
    private func installSignals() {
        guard signals.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification] {
            signals.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.kick() }
            })
        }
        signals.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.kick() }
        })
        notchObserver = LiveActivityFeed.shared.$isNotchExpanded
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.kick() }
    }

    /// A signal: sample now, then keep a one-second chain for a short burst so a moving number is
    /// drawn live. When the burst ends the controller sleeps — no standing timer.
    func kick() {
        guard holders > 0, !screenLocked else { return }
        remainingBurst = 3
        refresh()
        if timer == nil { arm() }
    }

    private func installScreenLockObserver() {
        screenLocked = WijetiBridgeService.shared.isScreenLocked
        if screenLocked {
            timer?.invalidate()
            timer = nil
            remainingBurst = 0
        }
        guard screenLockObserver == nil else { return }
        screenLockObserver = DistributedNotificationCenter.default()
            .publisher(for: BridgeContract.wijetiChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncScreenLock() }
    }

    private func syncScreenLock() {
        let locked = WijetiBridgeService.shared.isScreenLocked
        guard locked != screenLocked else { return }
        screenLocked = locked
        NSLog("system monitor: %@ while the screen is locked", locked ? "paused" : "resumed")
        if locked {
            timer?.invalidate()
            timer = nil
            remainingBurst = 0
        } else if holders > 0 {
            kick()
        }
    }

    private func arm() {
        timer?.invalidate()
        let next = Timer.scheduledTimer(withTimeInterval: currentInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        next.tolerance = min(0.2, currentInterval * 0.1)
        timer = next
    }

    private func tick() {
        timer = nil
        guard !screenLocked else { remainingBurst = 0; return }
        refresh()
        let decision = TelemetryPollingPolicy.decision(
            isFullscreenGame: TelemetryEnvironment.isFullscreenGame(),
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        isThrottled = decision.isThrottled
        if let interval = decision.interval, abs(interval - currentInterval) > 0.05 {
            currentInterval = interval
        }
        remainingBurst -= 1
        if remainingBurst > 0 { arm() }
    }

    func release() {
        holders = max(0, holders - 1)
        guard holders == 0 else { return }
        timer?.invalidate()
        timer = nil
        remainingBurst = 0
        for signal in signals { NSWorkspace.shared.notificationCenter.removeObserver(signal) }
        signals = []
        notchObserver?.cancel()
        notchObserver = nil
        screenLockObserver?.cancel()
        screenLockObserver = nil
        screenLocked = false
    }

    private func refresh() {
        let now = Date()
        var next = snapshot
        if let ticks = SystemMonitorSampler.cpuTicks() {
            if let last = lastCPU { next.cpu = CPUTicks.usage(from: last, to: ticks) }
            lastCPU = ticks
        }
        let net = SystemMonitorSampler.network()
        if let last = lastNet {
            let r = NetCounters.rate(from: last, to: net, seconds: now.timeIntervalSince(lastTime))
            next.down = r.down; next.up = r.up
        }
        lastNet = net
        let disk = SystemMonitorSampler.diskCounters()
        if let last = lastDisk {
            let r = DiskCounters.rate(from: last, to: disk, seconds: now.timeIntervalSince(lastTime))
            next.diskRead = r.read; next.diskWrite = r.write
        }
        lastDisk = disk
        lastTime = now
        next.memory = SystemMonitorSampler.memory()
        if ticksSinceDiskStat >= Self.diskStatIntervalTicks || next.disk == nil {
            next.disk = SystemMonitorSampler.disk()
            ticksSinceDiskStat = 0
        } else {
            ticksSinceDiskStat += 1
        }
        // Reading and publishing are different jobs: a sample that matches what is already on screen
        // must not invalidate every chip that shows it.
        if next != snapshot { snapshot = next }
    }

    deinit { timer?.invalidate() }
}

extension MacRigSpecSnapshot {
    /// OW-4: one read of the machine (sysctl + ProcessInfo + the boot volume's size), never polled.
    static func current() -> MacRigSpecSnapshot {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let storage = (try? FileManager.default.attributesOfFileSystem(forPath: "/"))?[.systemSize] as? NSNumber
        return MacRigSpecSnapshot(
            chip: sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
            physicalCores: sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount,
            efficiencyCores: sysctlInt("hw.perflevel1.physicalcpu") ?? 0,
            performanceCores: sysctlInt("hw.perflevel0.physicalcpu") ?? 0,
            gpuCores: sysctlInt("hw.gpu.corecount").flatMap { $0 > 0 ? $0 : nil },
            unifiedMemoryGB: memoryGB(ProcessInfo.processInfo.physicalMemory),
            storageGB: storageGB(storage?.int64Value ?? 0),
            macOSVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            macOSBuild: sysctlString("kern.osversion") ?? "-"
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}

/// OW-2: the cheap "another app owns the screen" test, read once per polling tick — a frontmost regular app
/// with a layer-0 window as tall as a screen. KatiKati itself never counts, so the badge only appears for a
/// real game or full-screen app in front.
enum TelemetryEnvironment {
    static func isFullscreenGame() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              front.activationPolicy == .regular,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let screenHeights = NSScreen.screens.map(\.frame.height)
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  width > 600
            else { continue }
            if screenHeights.contains(where: { abs($0 - CGFloat(height)) < 2 }) { return true }
        }
        return false
    }
}
