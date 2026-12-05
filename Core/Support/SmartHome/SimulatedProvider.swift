import Foundation

// HC-1a — the backend that needs no hardware.
//
// Simulated mode is why the home works on a fresh install: the demo plan's four lamps and one AC
// behave like real devices, so scenes, dimmers and the floor plan can all be tried before anything is
// paired. It holds its own state in memory and never touches the network or a timer.
// Dual-compiled (App + Tests).

final class SimulatedProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .simulated
    /// Always ready: the demo home is the one backend that cannot be misconfigured.
    var isConfigured: Bool { true }

    private let lock = NSLock()
    private var states: [String: SmartHomeDeviceState] = [:]
    /// Rooms have no sensor, so an AC reports the outdoor temperature less a little once it is running.
    private var outdoorTemp: Double = 27

    init(plan: SmartHomePlan = .demo) {
        seed(plan: plan)
    }

    /// Seeds one state per plan device, keeping any state already known for an id that survives an edit.
    func seed(plan: SmartHomePlan) {
        lock.lock()
        defer { lock.unlock() }
        outdoorTemp = plan.outdoorTemp
        var next: [String: SmartHomeDeviceState] = [:]
        for device in plan.demoDevices {
            next[device.id] = states[device.id] ?? device.state
        }
        states = next
    }

    /// Forgets every state, so "Reset Demo Home" really resets.
    func reset(plan: SmartHomePlan) {
        lock.lock()
        states = [:]
        lock.unlock()
        seed(plan: plan)
    }

    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
        lock.lock()
        defer { lock.unlock() }
        return plan.demoDevices.map { device in
            guard var state = states[device.id] else { return device }
            if device.kind == .airConditioner {
                state.currentTemperature = state.isOn ? max(16, outdoorTemp - 6) : outdoorTemp - 3
            }
            return device.with(state: state)
        }
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        lock.lock()
        defer { lock.unlock() }
        switch command {
        case .setPower(let deviceID, let on):
            guard var state = states[deviceID] else { throw SmartHomeProviderError("Unknown device") }
            state.isOn = on
            states[deviceID] = state
        case .setBrightness(let deviceID, let value):
            guard var state = states[deviceID] else { throw SmartHomeProviderError("Unknown device") }
            state.isOn = true
            state.brightness = min(max(value, 0.01), 1)
            states[deviceID] = state
        case .setColor(let deviceID, let hex):
            guard var state = states[deviceID] else { throw SmartHomeProviderError("Unknown device") }
            state.colorHex = hex
            states[deviceID] = state
        case .setTargetTemperature(let deviceID, let celsius):
            guard var state = states[deviceID] else { throw SmartHomeProviderError("Unknown device") }
            state.targetTemperature = min(max(celsius, 16), 30)
            states[deviceID] = state
        }
    }
}
