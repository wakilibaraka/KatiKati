import AppKit
import IOKit.ps
import IOKit.pwr_mgt

struct KeepAwakeAgentRow: Identifiable, Equatable {
    var name: String
    var count: Int
    var working: Bool
    var background: Bool
    var id: String { name }
}

/// Hybrid keep-awake: the owner's manual switch plus AI-agent activity, with a battery floor. Agent activity is
/// the union of a process scan (any agent CLI, one-shot runs, tool-call CPU) and `AgentUsageService`'s
/// hook/log signal, so Claude keeps its precise "turn started/stopped" hook and other agents are still seen.
@MainActor
final class KeepAwakeService: ObservableObject {
    static let shared = KeepAwakeService()

    private enum Key {
        static let agents = "com.katikati.keepawake.agents"
        static let lid = "com.katikati.keepawake.lid"
        static let floor = "com.katikati.keepawake.floor"
        static let grace = "com.katikati.keepawake.grace"
        static let custom = "com.katikati.keepawake.customAgents"
    }

    @Published private(set) var manualOn = false
    @Published private(set) var manualEnd: Date?
    @Published private(set) var decision = KeepAwakeDecision(hold: false, reason: .off, lidGuard: false)
    @Published private(set) var agents: [KeepAwakeAgentRow] = []
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var onBattery = false
    @Published var agentsEnabled: Bool { didSet { UserDefaults.standard.set(agentsEnabled, forKey: Key.agents); evaluate(); syncAgentDemand() } }
    @Published var lidClosedEnabled: Bool { didSet { UserDefaults.standard.set(lidClosedEnabled, forKey: Key.lid); evaluate() } }
    @Published var floorPercent: Int { didSet { UserDefaults.standard.set(floorPercent, forKey: Key.floor); evaluate() } }

    var graceSeconds: TimeInterval { TimeInterval(UserDefaults.standard.object(forKey: Key.grace) as? Int ?? 180) }
    /// Comma-separated command names the owner added (matched like the built-in agents).
    var customAgentNames: [String] {
        (UserDefaults.standard.string(forKey: Key.custom) ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var policy = KeepAwakePolicy()
    private var assertion: IOPMAssertionID = 0
    private var assertionType: String?
    private var processWorking = false
    private var previousCPU: [Int: Double] = [:]
    private var timer: Timer?
    /// When the last `ps` scan ran. The 10 s timer is a clock, not a scan rate: a full process scan
    /// every 10 s was the app's entire idle CPU cost, and nothing needs a fresh answer that often
    /// while no agent is working.
    private var lastScan = Date.distantPast
    private var scanning = false
    private var lidEngaged = false
    private var lidGeneration: UInt64 = 0
    private let lidQueue = DispatchQueue(label: "com.katikati.lid-sleep", qos: .utility)
    @Published private(set) var lidGuardInstalled = false

    private init() {
        let d = UserDefaults.standard
        agentsEnabled = d.object(forKey: Key.agents) as? Bool ?? true
        lidClosedEnabled = d.bool(forKey: Key.lid)
        floorPercent = d.object(forKey: Key.floor) as? Int ?? 20
    }

    /// Starts the 10-second poll. Safe to call twice.
    func start() {
        guard timer == nil else { return }
        syncAgentDemand()
        lidQueue.async {
            LidSleepGuard.revertLeftover()
            let installed = LidSleepGuard.isInstalled()
            Task { @MainActor in KeepAwakeService.shared.lidGuardInstalled = installed }
        }
        schedule(after: 10)
        tick()
    }

    /// Manual switch. `duration` nil = until switched off.
    func setManual(_ on: Bool, duration: TimeInterval? = nil) {
        manualOn = on
        manualEnd = on ? duration.map { Date().addingTimeInterval($0) } : nil
        evaluate()
    }

    /// Turns lid-closed mode on or off. Turning it on the first time asks for the admin password once.
    func setLidClosed(_ on: Bool) async -> Bool {
        if on, !lidGuardInstalled {
            let ok = await Task.detached(priority: .userInitiated) { LidSleepGuard.install() }.value
            lidGuardInstalled = ok
            guard ok else { return false }
        }
        lidClosedEnabled = on
        return true
    }

    /// The agent log tracker is shared; keep its demand only while agent detection is on.
    private func syncAgentDemand() {
        if agentsEnabled { AgentUsageService.shared.startMonitoring() }
        else { AgentUsageService.shared.stopMonitoring() }
    }

    /// Releases everything (quit): the assertion dies with the process anyway, this keeps the state honest.
    func shutdown() async {
        if agentsEnabled { AgentUsageService.shared.stopMonitoring() }
        timer?.invalidate(); timer = nil
        apply(nil)
        lidGeneration &+= 1
        lidEngaged = false
        await withCheckedContinuation { continuation in
            lidQueue.async {
                if !LidSleepGuard.set(false) {
                    PermissionBootstrap.log.error("Lid sleep restore failed; retaining ownership record")
                }
                continuation.resume()
            }
        }
    }

    /// One-shot, re-armed by the work it just did: ten seconds only while an agent is working, five
    /// minutes on an idle Mac. A standing ten-second pulse was a wake of its own.
    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        let next = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        next.tolerance = min(5, delay * 0.1)
        timer = next
    }

    private func tick() {
        let next = step()
        guard timer != nil || next > 0 else { return }
        schedule(after: next)
    }

    /// One pass; returns the delay before the next one.
    private func step() -> TimeInterval {
        guard !scanning else { return 10 }
        // Feature off: no process to look for, and no reason to spawn `ps` every ten seconds.
        guard agentsEnabled else {
            guard processWorking || !agents.isEmpty else { return 300 }
            processWorking = false
            agents = []
            evaluate()
            return 300
        }
        // A working agent keeps the fast cadence; an idle Mac checks every five minutes. The `ps`
        // scan and its parse cost tens of milliseconds, which is visible in an idle sample. A skipped
        // tick does nothing at all: `evaluate()` reads IOKit, and repeating it every ten seconds for
        // an unchanged decision was a steady wake of its own.
        let cadence: TimeInterval = processWorking ? 10 : 300
        guard Date().timeIntervalSince(lastScan) >= cadence else { return cadence }
        lastScan = Date()
        scanning = true
        let extra = customAgentNames
        let before = previousCPU
        Task.detached(priority: .utility) {
            let rows = AgentProcessScan.parse(Self.runPS())
            let found = AgentProcessScan.agents(rows, extraNames: extra)
            let working = Set(found.filter { AgentProcessScan.isWorking($0, previousCPU: before) }.map(\.pid))
            let cpu = Dictionary(found.map { ($0.pid, $0.cpuSeconds) }, uniquingKeysWith: { a, _ in a })
            await MainActor.run { [weak self] in
                guard let self, self.timer != nil else { return }
                self.scanning = false
                self.previousCPU = cpu
                self.processWorking = !working.isEmpty
                self.agents = Self.rows(found, working: working)
                self.evaluate()
            }
        }
        return cadence
    }

    private func evaluate() {
        let battery = PowerFactsReader.iopsBattery()
        batteryPercent = battery?[kIOPSCurrentCapacityKey] as? Int
        onBattery = (battery?[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue

        // shortcut: a Claude hook that says "working" while its log is >90s stale is not counted; the process scan covers long tool calls.
        let logWorking = AgentUsageService.shared.snapshot.recentTurns.contains {
            $0.isActive && -$0.lastActivity.timeIntervalSinceNow < 90
        }
        var inputs = KeepAwakeInputs()
        inputs.manualOn = manualOn
        inputs.manualEnd = manualEnd
        inputs.agentsEnabled = agentsEnabled
        inputs.lidClosedEnabled = lidClosedEnabled
        inputs.agentsWorking = processWorking || logWorking
        inputs.batteryPercent = batteryPercent
        inputs.onBattery = onBattery
        inputs.externalDisplay = Self.hasExternalDisplay()
        inputs.graceSeconds = graceSeconds
        inputs.floorPercent = floorPercent

        let next = policy.decide(inputs, now: Date())
        if next.reason == .timerEnded { manualOn = false; manualEnd = nil }
        if next != decision { decision = next }
        applyLid(next.lidGuard)
        apply(next.hold ? (next.reason == .manual ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep") : nil)
    }

    private func applyLid(_ on: Bool) {
        guard on != lidEngaged else { return }
        lidEngaged = on
        lidGeneration &+= 1
        let generation = lidGeneration
        lidQueue.async {
            let success = LidSleepGuard.set(on)
            guard !success else { return }
            PermissionBootstrap.log.error("Lid sleep change failed; retaining any ownership record")
            Task { @MainActor [weak self] in
                guard let self, self.lidGeneration == generation else { return }
                // A failed restore remains engaged so the next poll can retry it.
                self.lidEngaged = !on
            }
        }
    }

    /// Holds exactly one power assertion of the wanted type, or none.
    private func apply(_ type: String?) {
        guard type != assertionType else { return }
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        assertionType = nil
        guard let type else { return }
        let ok = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             "KatiKati Keep Awake" as CFString, &assertion)
        if ok == kIOReturnSuccess { assertionType = type } else { assertion = 0 }
    }

    nonisolated private static func runPS() -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,ppid=,time=,command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile() // read before wait: ps output can exceed the pipe buffer
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func hasExternalDisplay() -> Bool {
        NSScreen.screens.contains { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
                .map { CGDisplayIsBuiltin($0) == 0 } ?? false
        }
    }

    private static let displayNames = ["claude": "Claude Code", "codex": "Codex", "gemini": "Gemini CLI",
                                       "opencode": "OpenCode", "copilot": "Copilot"]

    private static func rows(_ found: [AgentProcess], working: Set<Int>) -> [KeepAwakeAgentRow] {
        Dictionary(grouping: found, by: \.name).map { name, list in
            KeepAwakeAgentRow(name: displayNames[name] ?? name, count: list.count,
                              working: list.contains { working.contains($0.pid) },
                              background: list.contains { $0.background })
        }.sorted { $0.name < $1.name }
    }
}
