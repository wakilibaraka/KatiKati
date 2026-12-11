import Combine
import Foundation

/// The closed notch's pill is opt-in: an owner who does not want the resting notch to say anything
/// about the home leaves this off, and the strip draws exactly what it drew before the page existed.
/// It lives in the core because both the app and the tests need the same key.
enum SmartHomeClosedPillAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case togglePrimaryLight
    case runCozyScene
    case allOff
    case openHomePage

    var id: String { rawValue }
}

enum SmartHomePillPreferences {
    static let enabledKey = "com.katikati.smartHome.closedPill"
    static let actionKey = "com.katikati.smartHome.closedPillAction"

    static func action(in defaults: UserDefaults = .standard) -> SmartHomeClosedPillAction {
        guard let raw = defaults.string(forKey: actionKey),
              let parsed = SmartHomeClosedPillAction(rawValue: raw) else {
            return .togglePrimaryLight
        }
        return parsed
    }
}

// HC-1a — one store for both surfaces.
//
// The deck and the notch never poll their own devices: they hold this store while they are on screen
// and release it when they go away, and the store only asks the backends while somebody holds it. A
// demo-only home has nothing to ask, so it starts no timer at all — which is what makes the collapsed
// notch's idle cost zero rather than "small".
// Dual-compiled (App + Tests).

@MainActor
final class SmartHomeStore: ObservableObject {
    static let shared = SmartHomeStore()

    @Published private(set) var plan: SmartHomePlan
    @Published private(set) var devices: [SmartHomeDevice] = []
    @Published private(set) var connections: [SmartHomeProviderID: SmartHomeConnectionState] = [:]
    /// The scene most recently applied, so the deck can show which one the home is in.
    @Published private(set) var activeSceneID: String?
    @Published private(set) var lastError: String?
    @Published private(set) var isRefreshing = false
    /// True while no real backend has reported a device, so a lamp on screen is the demo's.
    @Published private(set) var isShowingDemoDevices = true

    /// How often a real backend is asked. Demo-only homes are never polled.
    var pollInterval: TimeInterval = 30

    private let planStore: SmartHomePlanStore
    private var providers: [SmartHomeProviderID: SmartHomeProvider]
    private var realDevices: [SmartHomeDevice] = []
    private var holders = 0
    private var pollTask: Task<Void, Never>?

    init(planStore: SmartHomePlanStore = SmartHomePlanStore(),
         providers: [SmartHomeProvider]? = nil) {
        self.planStore = planStore
        let simulated = SimulatedProvider(plan: .demo)
        self.providers = Dictionary(uniqueKeysWithValues:
            (providers ?? [simulated] + SmartHomeProviderFactory.configuredProviders()).map { ($0.id, $0) })
        let loaded = (try? planStore.load()) ?? .demo
        self.plan = loaded
        self.connections = [.simulated: .simulated]
        simulated.seed(plan: loaded)
        self.devices = loaded.demoDevices
    }

    // MARK: - Subscribers

    /// Called when a surface starts drawing the home. The first holder starts the refresh loop; later
    /// holders only join it.
    func hold() {
        holders += 1
        guard holders == 1 else { return }
        Task { await refresh() }
        startPollingIfNeeded()
    }

    /// Called when a surface stops drawing. At zero holders the loop is cancelled — no timer survives a
    /// collapsed notch or a closed deck.
    func release() {
        holders = max(0, holders - 1)
        guard holders == 0 else { return }
        stopPolling()
    }

    var isHeld: Bool { holders > 0 }

    private var hasLiveProvider: Bool {
        providers.values.contains { $0.id != .simulated && $0.isConfigured }
    }

    private func startPollingIfNeeded() {
        guard pollTask == nil, hasLiveProvider else { return }
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(interval, 5) * 1_000_000_000))
                if Task.isCancelled { return }
                await self?.refresh()
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Reading

    var rooms: [SmartHomeRoom] { plan.rooms }

    func devices(in roomID: String) -> [SmartHomeDevice] {
        devices.filter { $0.roomID == roomID }
    }

    /// Lamps and ACs that are on, for a collapsed status pill. Empty means "nothing to say".
    var activeDevices: [SmartHomeDevice] { devices.filter(\.state.isOn) }

    /// Providers currently in a `.failed` state, sorted deterministically for quiet notch/deck banners.
    nonisolated static func failedConnections(
        in connections: [SmartHomeProviderID: SmartHomeConnectionState]
    ) -> [(id: SmartHomeProviderID, message: String)] {
        SmartHomeProviderID.allCases.compactMap { id in
            guard case .failed(let message) = connections[id] else { return nil }
            return (id: id, message: message)
        }
    }

    var failedConnections: [(id: SmartHomeProviderID, message: String)] {
        Self.failedConnections(in: connections)
    }

    // MARK: - Refreshing

    /// Asks every configured backend once, in parallel, and keeps the last good states for one that
    /// fails. Called by the loop and by the deck's Refresh button.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let plan = self.plan
        let snapshot = providers
        var collected: [SmartHomeDevice] = []
        var states: [SmartHomeProviderID: SmartHomeConnectionState] = [:]
        var failure: String?

        for (id, provider) in snapshot {
            if id == .simulated {
                states[id] = .simulated
                continue
            }
            guard provider.isConfigured else {
                states[id] = .notConfigured
                continue
            }
            states[id] = .connecting
            do {
                let found = try await provider.devices(in: plan)
                collected.append(contentsOf: found)
                states[id] = .connected
            } catch {
                states[id] = .failed(error.localizedDescription)
                if failure == nil { failure = error.localizedDescription }
            }
        }

        realDevices = collected
        connections = states
        isShowingDemoDevices = collected.isEmpty
        devices = collected.isEmpty ? plan.demoDevices : collected
        if let failure { lastError = failure }
    }

    // MARK: - Commands

    func setPower(_ device: SmartHomeDevice, on: Bool) async {
        await apply(to: device, state: { $0.isOn = on }, command: .setPower(deviceID: device.id, on: on))
    }

    func setBrightness(_ device: SmartHomeDevice, value: Double) async {
        let clamped = min(max(value, 0.01), 1)
        await apply(to: device, state: { $0.isOn = true; $0.brightness = clamped },
                    command: .setBrightness(deviceID: device.id, value: clamped))
    }

    func setColor(_ device: SmartHomeDevice, hex: String) async {
        await apply(to: device, state: { $0.isOn = true; $0.colorHex = hex },
                    command: .setColor(deviceID: device.id, hex: hex))
    }

    func setTargetTemperature(_ device: SmartHomeDevice, celsius: Double) async {
        let clamped = min(max(celsius, 16), 30)
        await apply(to: device, state: { $0.isOn = true; $0.targetTemperature = clamped },
                    command: .setTargetTemperature(deviceID: device.id, celsius: clamped))
    }

    func toggle(_ device: SmartHomeDevice) async {
        await setPower(device, on: !device.state.isOn)
    }

    /// Every lamp off and every AC off, in one pass — the answer to "leaving the house".
    func allOff() async {
        activeSceneID = nil
        for device in devices where device.state.isOn {
            await setPower(device, on: false)
        }
    }

    /// Runs a scene: the pure planner compares the scene with what the home is doing and only the
    /// differences are sent, so one tap does not rewrite every lamp.
    func activate(sceneID: String) async {
        guard let scene = plan.scene(sceneID) else { return }
        let planned = SmartHomeScenePlanner.plans(for: scene, devices: devices)
        let commands = SmartHomeScenePlanner.commands(for: scene, devices: devices)
        devices = planned
        activeSceneID = sceneID
        for command in commands {
            await send(command, to: planned)
        }
        await refresh()
    }

    /// Runs the configured closed-notch pill tap action (SH-4).
    func performClosedPillAction(
        _ action: SmartHomeClosedPillAction = SmartHomePillPreferences.action(),
        openHomePage: () -> Void = {}
    ) async {
        switch action {
        case .togglePrimaryLight:
            guard let target = devices.first(where: { $0.kind == .light && $0.state.isOn })
                ?? devices.first(where: { $0.kind == .light }) else { return }
            await toggle(target)
        case .runCozyScene:
            let sceneID = plan.scene("cozy")?.id ?? plan.scenes.first?.id
            if let sceneID { await activate(sceneID: sceneID) }
        case .allOff:
            await allOff()
        case .openHomePage:
            openHomePage()
        }
    }

    // MARK: - Plan editing

    func replacePlan(_ plan: SmartHomePlan, persist: Bool = true) {
        self.plan = plan
        activeSceneID = nil
        if let simulated = providers[.simulated] as? SimulatedProvider {
            simulated.seed(plan: plan)
        }
        realDevices = []
        isShowingDemoDevices = true
        devices = plan.demoDevices
        if persist { try? planStore.save(plan) }
        Task { await refresh() }
    }

    func importPlan(from data: Data) throws {
        let decoded = try planStore.decode(data)
        replacePlan(decoded)
    }

    func exportPlan() throws -> Data {
        try planStore.encode(plan)
    }

    func resetDemoHome() {
        planStore.deleteFileIfPresent()
        (providers[.simulated] as? SimulatedProvider)?.reset(plan: .demo)
        replacePlan(.demo, persist: false)
    }

    // MARK: - Private

    private func apply(to device: SmartHomeDevice,
                       state: (inout SmartHomeDeviceState) -> Void,
                       command: SmartHomeCommand) async {
        guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
        let previous = devices[index]
        var next = previous
        state(&next.state)
        devices[index] = next
        await send(command, to: [next])
        if lastError != nil {
            // The backend refused: put the optimistic state back rather than showing a lie.
            if let rollback = devices.firstIndex(where: { $0.id == previous.id }) {
                devices[rollback] = previous
            }
        }
    }

    private func send(_ command: SmartHomeCommand, to matched: [SmartHomeDevice]) async {
        guard let deviceID = command.deviceID,
              let provider = providers[matched.first(where: { $0.id == deviceID })?.provider ?? .simulated]
        else { return }
        do {
            try await provider.send(command, in: plan)
        } catch {
            lastError = error.localizedDescription
            connections[provider.id] = .failed(error.localizedDescription)
            return
        }
        if provider.id != .simulated { lastError = nil }
    }
}

private extension SmartHomeCommand {
    var deviceID: String? {
        switch self {
        case .setPower(let id, _), .setBrightness(let id, _), .setColor(let id, _),
             .setTargetTemperature(let id, _):
            return id
        }
    }
}
