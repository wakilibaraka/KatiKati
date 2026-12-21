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
    @Published private(set) var devices: [SmartHomeDevice] = [] {
        didSet { if !isInitializing { recordEnergy() } }
    }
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
    private let energyDefaults: UserDefaults
    static let energyDefaultsKey = "com.katikati.smartHome.energy"
    private var energyLedger = SmartHomeEnergyLedger()
    private var providers: [SmartHomeProviderID: SmartHomeProvider]
    private var realDevices: [SmartHomeDevice] = []
    private var holders = 0
    private var pollTask: Task<Void, Never>?
    private var isInitializing = true

    init(planStore: SmartHomePlanStore = SmartHomePlanStore(),
         providers: [SmartHomeProvider]? = nil,
         providerDefaults: UserDefaults = .standard,
         providerSecrets: SmartHomeSecretStoring = SmartHomeKeychain.shared,
         energyDefaults: UserDefaults = .standard) {
        self.planStore = planStore
        self.energyDefaults = energyDefaults
        if let data = energyDefaults.data(forKey: Self.energyDefaultsKey),
           let ledger = try? JSONDecoder().decode(SmartHomeEnergyLedger.self, from: data) {
            energyLedger = ledger
        }
        let simulated = SimulatedProvider(plan: .demo)
        let resolvedProviders: [SmartHomeProvider] = if let providers {
            providers
        } else {
            [simulated] + SmartHomeProviderFactory
                .providers(defaults: providerDefaults, secrets: providerSecrets)
                .filter { $0.id != .simulated }
        }
        self.providers = Dictionary(uniqueKeysWithValues: resolvedProviders.map { ($0.id, $0) })
        let loaded = (try? planStore.load()) ?? .demo
        self.plan = loaded
        self.connections = [.simulated: .simulated]
        (self.providers[.simulated] as? SimulatedProvider)?.seed(plan: loaded)
        self.devices = loaded.demoDevices
        self.isInitializing = false
    }

    // MARK: - Energy

    private var lightTypes: [String: String] {
        Dictionary(plan.lights.compactMap { light in light.type.map { (light.id, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Runs when the devices change (never on a timer). Skips the write when nothing was accrued.
    private func recordEnergy(now: Date = Date()) {
        let before = energyLedger
        energyLedger.record(devices: devices, lightTypes: lightTypes, now: now)
        guard energyLedger != before, let data = try? JSONEncoder().encode(energyLedger) else { return }
        energyDefaults.set(data, forKey: Self.energyDefaultsKey)
    }

    /// Settles the ledger up to `now` and returns it, for imperative callers.
    func energySummary(now: Date = Date()) -> SmartHomeEnergyLedger {
        recordEnergy(now: now)
        return energyLedger
    }

    /// Returns a settled copy up to `now` without mutating state or writing UserDefaults (safe inside SwiftUI `body`).
    func energySnapshot(now: Date = Date()) -> SmartHomeEnergyLedger {
        var copy = energyLedger
        copy.record(devices: devices, lightTypes: lightTypes, now: now)
        return copy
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
        lastError = failure
        if holders > 0 { startPollingIfNeeded() }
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
        let sent = await send(command, to: [next])
        if !sent {
            // The backend refused: put the optimistic state back rather than showing a lie.
            if let rollback = devices.firstIndex(where: { $0.id == previous.id }) {
                devices[rollback] = previous
            }
        }
    }

    @discardableResult
    private func send(_ command: SmartHomeCommand, to matched: [SmartHomeDevice]) async -> Bool {
        guard let deviceID = command.deviceID,
              let provider = providers[matched.first(where: { $0.id == deviceID })?.provider ?? .simulated]
        else { return false }
        do {
            try await provider.send(command, in: plan)
        } catch {
            lastError = error.localizedDescription
            connections[provider.id] = .failed(error.localizedDescription)
            return false
        }
        if provider.id != .simulated {
            lastError = nil
            connections[provider.id] = .connected
        }
        return true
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

// MARK: - SH-5 · Scene scheduling

enum SmartHomeScheduleTrigger: Codable, Equatable, Sendable {
    case time(hour: Int, minute: Int)
    case sunrise(offsetMinutes: Int)
    case sunset(offsetMinutes: Int)

    var isSolar: Bool {
        switch self {
        case .time: return false
        case .sunrise, .sunset: return true
        }
    }

    var label: String {
        switch self {
        case .time(let hour, let minute):
            return String(format: "%02d:%02d", hour, minute)
        case .sunrise(let offset):
            return offset == 0 ? String(localized: "Sunrise") : String(localized: "Sunrise") + " (\(offset)m)"
        case .sunset(let offset):
            return offset == 0 ? String(localized: "Sunset") : String(localized: "Sunset") + " (\(offset)m)"
        }
    }
}

struct SmartHomeScheduleRule: Codable, Equatable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    var sceneID: String
    var trigger: SmartHomeScheduleTrigger
    var isEnabled: Bool = true

    func nextFireDate(after date: Date,
                      sunTimes: SunTimes? = nil,
                      calendar: Calendar = .current) -> Date? {
        guard isEnabled else { return nil }
        let start = calendar.startOfDay(for: date)
        let resolvedTimes = sunTimes ?? SunTimes(
            sunrise: calendar.date(byAdding: .minute, value: 390, to: start),
            sunset: calendar.date(byAdding: .minute, value: 1170, to: start)
        )
        let candidateToday: Date?
        switch trigger {
        case .time(let hour, let minute):
            candidateToday = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
        case .sunrise(let offset):
            candidateToday = resolvedTimes.sunrise?.addingTimeInterval(Double(offset) * 60)
        case .sunset(let offset):
            candidateToday = resolvedTimes.sunset?.addingTimeInterval(Double(offset) * 60)
        }
        guard let candidate = candidateToday else { return nil }
        if candidate > date { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    static func nextPendingRule(
        in rules: [SmartHomeScheduleRule],
        after date: Date,
        sunTimes: SunTimes? = nil,
        calendar: Calendar = .current
    ) -> (rule: SmartHomeScheduleRule, fireDate: Date)? {
        rules.compactMap { rule in
            rule.nextFireDate(after: date, sunTimes: sunTimes, calendar: calendar).map { (rule, $0) }
        }
        .min { $0.fireDate < $1.fireDate }
    }
}

@MainActor
final class SmartHomeScheduleCoordinator: ObservableObject {
    static let shared = SmartHomeScheduleCoordinator()
    static let defaultsKey = "com.katikati.smartHome.schedules"

    @Published private(set) var rules: [SmartHomeScheduleRule] = []
    private let defaults: UserDefaults
    private let onFire: (String) -> Void
    private let sunTimesProvider: (Date) -> SunTimes?
    private var timer: DispatchSourceTimer?

    var isTimerArmed: Bool { timer != nil }

    init(defaults: UserDefaults = .standard,
         sunTimesProvider: ((Date) -> SunTimes?)? = nil,
         onFire: ((String) -> Void)? = nil) {
        self.defaults = defaults
        self.sunTimesProvider = sunTimesProvider ?? { date in
            Self.defaultSunTimes(on: date, defaults: defaults)
        }
        self.onFire = onFire ?? { sceneID in
            Task { @MainActor in await SmartHomeStore.shared.activate(sceneID: sceneID) }
        }
        reload()
    }

    static func defaultSunTimes(on date: Date, defaults: UserDefaults, cache: WeatherCache? = .standard) -> SunTimes? {
        let token = defaults.string(forKey: SavedCities.selectionKey)
        let selection = WeatherLocationSelection(token: token)
        if let data = defaults.data(forKey: SavedCities.storageKey),
           let saved = try? JSONDecoder().decode(SavedCities.self, from: data) {
            if case .city(let id) = selection, let city = saved.city(id: id) {
                return SunCalculator.times(on: date, latitude: city.latitude, longitude: city.longitude)
            }
            if selection == .current, let first = saved.cities.first,
               cache?.load(token: selection.token, now: date) == nil {
                return SunCalculator.times(on: date, latitude: first.latitude, longitude: first.longitude)
            }
        }
        return cache?.load(token: selection.token, now: date)?.sunTimes(on: date)
    }

    func save(_ next: [SmartHomeScheduleRule], now: Date = Date()) {
        rules = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        reschedule(now: now)
    }

    func reload(now: Date = Date()) {
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([SmartHomeScheduleRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        reschedule(now: now)
    }

    func reschedule(now: Date = Date()) {
        timer?.cancel()
        timer = nil
        let sunTimes = rules.contains(where: { $0.isEnabled && $0.trigger.isSolar }) ? sunTimesProvider(now) : nil
        guard let next = SmartHomeScheduleRule.nextPendingRule(in: rules, after: now, sunTimes: sunTimes) else { return }
        let delay = max(0.5, next.fireDate.timeIntervalSince(now))
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + delay, leeway: .seconds(1))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fireDueRules() }
        }
        source.resume()
        timer = source
    }

    func fireDueRules(now: Date = Date()) {
        let windowStart = now.addingTimeInterval(-2)
        let windowEnd = now.addingTimeInterval(2)
        let sunTimes = rules.contains(where: { $0.isEnabled && $0.trigger.isSolar }) ? sunTimesProvider(now) : nil
        for rule in rules where rule.isEnabled {
            if let fire = rule.nextFireDate(after: windowStart, sunTimes: sunTimes), fire <= windowEnd {
                onFire(rule.sceneID)
            }
        }
        reschedule(now: now.addingTimeInterval(2))
    }
}

// MARK: - SH-6 · Offline notifications

/// Off by default: an alert is a system banner, so the owner opts in.
enum SmartHomeOfflineAlertPreferences {
    static let enabledKey = "com.katikati.smartHome.offlineAlerts"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }
}

struct SmartHomeConnectionChange: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable { case offline, recovered }

    var provider: SmartHomeProviderID
    var kind: Kind
    var message: String?

    var id: String { "\(provider.rawValue).\(kind)" }
}

/// Turns the store's connection map into edges. The first map only sets a baseline, so launch does
/// not announce providers that were already unreachable. `.notConfigured` and `.connecting` are not
/// news; only a settled failure, and the recovery from one, are.
struct SmartHomeConnectionWatch: Equatable, Sendable {
    private var previous: [SmartHomeProviderID: SmartHomeConnectionState]?

    mutating func observe(
        _ connections: [SmartHomeProviderID: SmartHomeConnectionState]
    ) -> [SmartHomeConnectionChange] {
        let before = previous
        previous = connections
        guard let before else { return [] }
        return SmartHomeProviderID.allCases.compactMap { id in
            let old = before[id] ?? .notConfigured
            let new = connections[id] ?? .notConfigured
            if case .failed(let message) = new {
                guard !old.isFailed else { return nil }
                return SmartHomeConnectionChange(provider: id, kind: .offline, message: message)
            }
            if old.isFailed, new.isAvailable {
                return SmartHomeConnectionChange(provider: id, kind: .recovered, message: nil)
            }
            return nil
        }
    }
}

private extension SmartHomeConnectionState {
    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}
