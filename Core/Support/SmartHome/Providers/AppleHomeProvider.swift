import Foundation
#if canImport(HomeKit)
import HomeKit
#endif

// HC-7 — Apple Home, through HomeKit.
//
// HomeKit is the one backend this app cannot invent: reading a home needs the HomeKit entitlement and
// the owner's permission, and a build without the entitlement gets an empty home back rather than an
// error. The provider therefore reports "not configured" until it can see a home, which is the honest
// answer for a build that has not been signed with the capability.
//
// Nothing is created until the owner turns Apple Home on and a surface holds the store.

final class AppleHomeProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .appleHome

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The owner's switch, and nothing else: HomeKit itself decides whether there is anything to read.
    var isConfigured: Bool { SmartHomeSettings.isEnabled(.appleHome, in: defaults) }

    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
        #if canImport(HomeKit)
        let found = try await HomeKitAccess.shared.snapshot()
        guard !found.isEmpty else {
            throw SmartHomeProviderError(String(localized: "Apple Home has no accessories to read."))
        }
        return found.map { accessory in
            let match = SmartHomePlanMatcher.match(kind: accessory.kind, name: accessory.name,
                                                   id: accessory.id, plan: plan)
            return SmartHomeDevice(
                id: accessory.id, planID: match.planID, name: match.planName ?? accessory.name,
                roomID: match.roomID, kind: accessory.kind,
                capabilities: accessory.kind == .light
                    ? (accessory.supportsColor ? [.brightness, .color] : [.brightness])
                    : [.temperature],
                state: accessory.state,
                provider: .appleHome, position: match.position)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        #else
        throw SmartHomeProviderError(String(localized: "Apple Home is not available on this system."))
        #endif
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        #if canImport(HomeKit)
        try await HomeKitAccess.shared.write(command)
        #else
        throw SmartHomeProviderError(String(localized: "Apple Home is not available on this system."))
        #endif
    }
}

#if canImport(HomeKit)

/// The HomeKit side, kept on the main actor because `HMHomeManager` is documented as main-thread only.
///
/// A read is one pass over every lamp and thermostat in every home; the services it touched are kept
/// so a later write does not have to search again.
@MainActor
final class HomeKitAccess: NSObject, HMHomeManagerDelegate {
    static let shared = HomeKitAccess()

    struct Accessory: Sendable {
        var id: String
        var name: String
        var kind: SmartHomeDeviceKind
        var supportsColor: Bool
        var state: SmartHomeDeviceState
    }

    private let manager = HMHomeManager()
    private var services: [String: HMService] = [:]
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []
    private var didLoad = false

    override init() {
        super.init()
        manager.delegate = self
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            self.didLoad = true
            let waiters = self.readyWaiters
            self.readyWaiters = []
            waiters.forEach { $0.resume() }
        }
    }

    /// Waits for the first update, bounded: a build without the entitlement never gets one, and the
    /// deck must not hang on it.
    private func waitUntilReady() async {
        if didLoad { return }
        await withCheckedContinuation { continuation in
            readyWaiters.append(continuation)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !self.didLoad else { return }
                let waiters = self.readyWaiters
                self.readyWaiters = []
                waiters.forEach { $0.resume() }
            }
        }
    }

    func snapshot() async throws -> [Accessory] {
        await waitUntilReady()
        var found: [Accessory] = []
        services = [:]
        for home in manager.homes {
            for accessory in home.accessories {
                for service in accessory.services {
                    switch service.serviceType {
                    case HMServiceTypeLightbulb:
                        let id = "hk:" + service.uniqueIdentifier.uuidString
                        services[id] = service
                        let on = value(service, HMCharacteristicTypePowerState)?.boolValue
                            ?? value(service, HMCharacteristicTypeOn)?.boolValue ?? false
                        let brightness = (value(service, HMCharacteristicTypeBrightness)?.doubleValue ?? 100) / 100
                        let color = service.characteristics.contains { $0.characteristicType == HMCharacteristicTypeHue }
                        found.append(Accessory(
                            id: id, name: service.name, kind: .light, supportsColor: color,
                            state: SmartHomeDeviceState(isOn: on, brightness: brightness, colorHex: nil,
                                                        targetTemperature: 22, currentTemperature: nil)))
                    case HMServiceTypeThermostat:
                        let id = "hk:" + service.uniqueIdentifier.uuidString
                        services[id] = service
                        let mode = value(service, HMCharacteristicTypeTargetHeatingCoolingState)?.intValue ?? 0
                        found.append(Accessory(
                            id: id, name: service.name, kind: .airConditioner, supportsColor: false,
                            state: SmartHomeDeviceState(
                                isOn: mode != 0, brightness: 1, colorHex: nil,
                                targetTemperature: value(service, HMCharacteristicTypeTargetTemperature)?.doubleValue ?? 22,
                                currentTemperature: value(service, HMCharacteristicTypeCurrentTemperature)?.doubleValue)))
                    default:
                        continue
                    }
                }
            }
        }
        return found
    }

    func write(_ command: SmartHomeCommand) async throws {
        let deviceID: String
        switch command {
        case .setPower(let id, _), .setBrightness(let id, _), .setColor(let id, _),
             .setTargetTemperature(let id, _):
            deviceID = id
        }
        guard let service = services[deviceID] else {
            throw SmartHomeProviderError(String(localized: "Apple Home has no accessories to read."))
        }
        switch command {
        case .setPower(_, let on):
            if let characteristic = characteristic(service, HMCharacteristicTypePowerState)
                ?? characteristic(service, HMCharacteristicTypeOn) {
                try await write(characteristic, on)
            } else if let mode = characteristic(service, HMCharacteristicTypeTargetHeatingCoolingState) {
                try await write(mode, on ? 1 : 0)
            }
        case .setBrightness(_, let value):
            if let characteristic = characteristic(service, HMCharacteristicTypeBrightness) {
                try await write(characteristic, Int((min(max(value, 0.01), 1) * 100).rounded()))
            }
        case .setColor(_, let hex):
            guard let (r, g, b) = SmartHomeColor.components(hex: hex) else { return }
            let maximum = max(r, g, b), minimum = min(r, g, b)
            let delta = maximum - minimum
            var hue: Double = 0
            if delta > 0 {
                if maximum == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
                else if maximum == g { hue = 60 * ((b - r) / delta + 2) }
                else { hue = 60 * ((r - g) / delta + 4) }
            }
            if hue < 0 { hue += 360 }
            if let hueCharacteristic = characteristic(service, HMCharacteristicTypeHue) {
                try await write(hueCharacteristic, hue)
            }
            if let saturation = characteristic(service, HMCharacteristicTypeSaturation) {
                try await write(saturation, (maximum == 0 ? 0 : delta / maximum) * 100)
            }
        case .setTargetTemperature(_, let celsius):
            if let characteristic = characteristic(service, HMCharacteristicTypeTargetTemperature) {
                try await write(characteristic, celsius)
            }
        }
    }

    private func value(_ service: HMService, _ type: String) -> NSNumber? {
        characteristic(service, type)?.value as? NSNumber
    }

    private func characteristic(_ service: HMService, _ type: String) -> HMCharacteristic? {
        service.characteristics.first { $0.characteristicType == type }
    }

    private func write(_ characteristic: HMCharacteristic, _ value: Any) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            characteristic.writeValue(value) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}

#endif
