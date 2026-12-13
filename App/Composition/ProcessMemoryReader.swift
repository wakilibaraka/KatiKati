import AppKit
import Combine
import Darwin
import Foundation

/// Reads every visible process's physical footprint + parent pid (same-user processes only; others fail and are
/// skipped, so an app we can't measure shows nothing rather than 0).
enum ProcessMemoryReader {
    static let nanosecondsPerCPUTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom)
    }()

    static func snapshot() -> [ProcessMemory.Proc] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return [] }
        var result: [ProcessMemory.Proc] = []
        result.reserveCapacity(count)
        for pid in pids.prefix(count) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard status == 0 else { continue }
            result.append(.init(pid: pid, ppid: Int32(info.pbi_ppid), bytes: usage.ri_phys_footprint,
                                cpuTime: usage.ri_user_time &+ usage.ri_system_time,
                                started: usage.ri_proc_start_abstime))
        }
        return result
    }

    static func processName(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let name = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// Zero-idle-CPU off-main-thread process & RAM sampler, active strictly while the `Processes & RAM` tab is open.
@MainActor
final class ActivityProcessMonitor: ObservableObject {
    @Published private(set) var entries: [ProcessMemory.ProcessEntry] = []
    @Published private(set) var totalBytes: UInt64 = 0
    @Published private(set) var hasSampled = false

    private var pollTask: Task<Void, Never>?

    func start(backgroundIDsProvider: @escaping () -> Set<String>) {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let bgIDs = backgroundIDsProvider()
                let runningApps = NSWorkspace.shared.runningApplications
                    .filter { !$0.isTerminated }
                    .map { app in
                        let bid = app.bundleIdentifier
                        return ProcessMemory.AppIdentity(
                            pid: app.processIdentifier,
                            bundleID: bid,
                            name: app.localizedName ?? bid ?? "PID \(app.processIdentifier)",
                            isBackgroundApp: bid.map { bgIDs.contains($0) } ?? false,
                            isRegularApp: app.activationPolicy == .regular
                        )
                    }
                let appPids = Set(runningApps.map(\.pid))
                let ranked = await Task.detached(priority: .utility) {
                    let procs = ProcessMemoryReader.snapshot()
                    var fallbackNames: [Int32: String] = [:]
                    let minBytes: UInt64 = 30 * 1_048_576
                    for proc in procs where proc.bytes >= minBytes && !appPids.contains(proc.pid) {
                        if let name = ProcessMemoryReader.processName(pid: proc.pid) {
                            fallbackNames[proc.pid] = name
                        }
                    }
                    return ProcessMemory.rankedUsage(procs: procs, apps: runningApps, fallbackNames: fallbackNames, limit: 24)
                }.value
                guard !Task.isCancelled else { break }
                self.entries = ranked
                self.totalBytes = ProcessMemory.totalBytes(entries: ranked)
                self.hasSampled = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    deinit {
        pollTask?.cancel()
    }
}

@MainActor
final class DockResourceFeed: ObservableObject {
    static let shared = DockResourceFeed()

    @Published private(set) var usage: [String: DockResourceUsage] = [:]
    private var gate = LiveTickGate()
    private var task: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// A launch or a quit needs a fresh reading now, not at the next idle wake.
    private func rescan() {
        guard task != nil else { return }
        task?.cancel()
        task = Task { await poll() }
    }

    func retain() {
        guard gate.retain() else { return }
        if observers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.rescan() }
                })
            }
        }
        task = Task { await poll() }
    }

    func release() {
        guard gate.release() else { return }
        task?.cancel()
        task = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        usage = [:]
    }

    private func poll() async {
        var previous: [Int32: ProcessMemory.Proc] = [:]
        var lastTime: TimeInterval?
        let physicalMemory = ProcessInfo.processInfo.physicalMemory
        while !Task.isCancelled {
            let roots = Dictionary(NSWorkspace.shared.runningApplications.compactMap { app -> (String, Int32)? in
                guard let id = app.bundleIdentifier, !app.isTerminated else { return nil }
                return (id, app.processIdentifier)
            }, uniquingKeysWith: { first, _ in first })
            let previousSample = previous
            let sample = await Task.detached(priority: .utility) {
                let current = ProcessMemoryReader.snapshot()
                let time = ProcessInfo.processInfo.systemUptime
                let memory = ProcessMemory.aggregate(procs: current, roots: roots)
                let deltas = DockResourceUsage.cpuDeltas(current, previous: previousSample)
                let cpu = ProcessMemory.aggregate(procs: deltas, roots: roots)
                return (current, time, memory, cpu)
            }.value
            guard !Task.isCancelled else { return }
            let current = Dictionary(sample.0.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            let elapsed = lastTime.map { sample.1 - $0 } ?? 0
            var next: [String: DockResourceUsage] = [:]
            for (id, memory) in sample.2 {
                guard let pid = roots[id] else { continue }
                let sameProcess = previous[pid]?.started == current[pid]?.started
                var reading = sameProcess ? usage[id] ?? .init() : .init()
                let cpu = sameProcess && elapsed > 0 ? Double(sample.3[id] ?? 0) * ProcessMemoryReader.nanosecondsPerCPUTick / (elapsed * 1e9) : nil
                reading.update(cpu: cpu, memory: memory, physicalMemory: physicalMemory)
                next[id] = reading
            }
            if usage != next { usage = next }
            // Only a badge is worth a scan: while no app is near a high-CPU or high-memory mark, the
            // numbers cannot change what the chips draw, so stop reading every process table. A hot
            // CPU badge moves every couple of seconds; a memory badge drifts over seconds, so it can
            // be read ten times less often.
            let hotCPU = next.values.contains { $0.highCPU }
            let hotMemory = next.values.contains { $0.highMemory }
            previous = current
            lastTime = sample.1
            // A launch or a quit calls `rescan()` at once, so the slow cadences never hide an event.
            try? await Task.sleep(for: .seconds(hotCPU ? 2 : (hotMemory ? 10 : 60)))
        }
    }
}
