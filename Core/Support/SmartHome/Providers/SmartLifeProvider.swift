import Foundation

// HC-7 — Smart Life / Tuya.
//
// A Tuya IoT project sees the devices the owner's Smart Life app already controls. Each configured
// device id is read once per refresh and its status codes are mapped onto the plan's light/AC model:
// `switch_led` for power, `bright_value_v2` for brightness, `colour_data_v2` for colour and
// `temp_value_v2` for a thermostat.
//
// Credentials are the app's to store, never to obtain: the client id and secret come from a Tuya IoT
// project the owner creates, so this provider stays "not configured" until both exist.

final class SmartLifeProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .smartLife

    private let defaults: UserDefaults
    private let secrets: SmartHomeSecretStoring
    private let lock = NSLock()
    private var powerCodesByDeviceID: [String: String] = [:]

    init(defaults: UserDefaults = .standard, secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) {
        self.defaults = defaults
        self.secrets = secrets
    }

    private var clientID: String? { secrets.secret(for: .smartLife, name: "clientID") }
    private var clientSecret: String? { secrets.secret(for: .smartLife, name: "clientSecret") }
    private var region: TuyaClient.Region {
        TuyaClient.Region(rawValue: defaults.string(forKey: SmartHomeSettings.extraKey(.smartLife, "region")) ?? "")
            ?? .europe
    }

    /// Comma-separated Tuya device ids, in the order they were entered.
    private var deviceIDs: [String] {
        (defaults.string(forKey: SmartHomeSettings.extraKey(.smartLife, "devices")) ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    var isConfigured: Bool {
        guard SmartHomeSettings.isEnabled(.smartLife, in: defaults),
              let clientID, !clientID.isEmpty,
              let clientSecret, !clientSecret.isEmpty,
              !deviceIDs.isEmpty else { return false }
        return true
    }

    private func client() -> TuyaClient? {
        guard let clientID, let clientSecret else { return nil }
        return TuyaClient(clientID: clientID, clientSecret: clientSecret, region: region)
    }

    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
        guard let client = client() else {
            throw SmartHomeProviderError(String(localized: "Smart Life is not configured."))
        }
        var found: [SmartHomeDevice] = []
        var discoveredPowerCodes: [String: String] = [:]
        for identifier in deviceIDs {
            guard let result = try await client.get("/v1.0/devices/" + identifier) as? [String: Any] else {
                continue
            }
            let parsed = Self.parseDevice(result: result, identifier: identifier, plan: plan)
            found.append(parsed.device)
            discoveredPowerCodes[parsed.device.id] = parsed.powerCode
        }
        lock.lock()
        for (deviceID, code) in discoveredPowerCodes {
            powerCodesByDeviceID[deviceID] = code
        }
        lock.unlock()
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parseDevice(
        result: [String: Any],
        identifier: String,
        plan: SmartHomePlan
    ) -> (device: SmartHomeDevice, powerCode: String) {
        let name = result["name"] as? String ?? identifier
        let category = result["category"] as? String ?? ""
        let status = (result["status"] as? [[String: Any]]) ?? []
        var codes: [String: Any] = [:]
        for entry in status {
            if let code = entry["code"] as? String { codes[code] = entry["value"] }
        }
        let isAC = category.hasPrefix("kt") || category.hasPrefix("wk") || codes["temp_set"] != nil
            || codes["temp_set_f"] != nil
        let match = SmartHomePlanMatcher.match(kind: isAC ? .airConditioner : .light,
                                               name: name, id: identifier, plan: plan)
        let powerCode = codes["switch_led"] != nil ? "switch_led"
            : (codes["switch"] != nil ? "switch" : (isAC ? "switch" : "switch_led"))
        let power = (codes[powerCode] as? Bool) ?? false
        if isAC {
            let target = (codes["temp_set"] as? NSNumber)?.doubleValue ?? 220
            let current = (codes["temp_current"] as? NSNumber)?.doubleValue
            let humidity = (codes["humidity_value"] as? NSNumber)?.doubleValue
                ?? (codes["va_humidity"] as? NSNumber)?.doubleValue
            let device = SmartHomeDevice(
                id: "tuya:" + identifier, planID: match.planID, name: match.planName ?? name,
                roomID: match.roomID, kind: .airConditioner, capabilities: [.temperature],
                state: SmartHomeDeviceState(isOn: power, brightness: 1, colorHex: nil,
                                            targetTemperature: target / 10,
                                            currentTemperature: current.map { $0 / 10 },
                                            currentHumidity: humidity),
                provider: .smartLife, position: match.position)
            return (device, powerCode)
        } else {
            let raw = (codes["bright_value_v2"] as? NSNumber)?.doubleValue
                ?? (codes["bright_value"] as? NSNumber)?.doubleValue ?? 1000
            var capabilities = match.capabilities
            if codes["colour_data_v2"] != nil || codes["colour_data"] != nil {
                capabilities.append(.color)
            }
            let device = SmartHomeDevice(
                id: "tuya:" + identifier, planID: match.planID, name: match.planName ?? name,
                roomID: match.roomID, kind: .light, capabilities: capabilities,
                state: SmartHomeDeviceState(isOn: power, brightness: min(max(raw / 1000, 0.01), 1),
                                            colorHex: nil, targetTemperature: 22, currentTemperature: nil),
                provider: .smartLife, position: match.position)
            return (device, powerCode)
        }
    }

    static func powerCode(for deviceID: String, knownCode: String?, in plan: SmartHomePlan) -> String {
        if let knownCode { return knownCode }
        let raw = tuyaID(deviceID)
        let isAC = plan.acs.contains { $0.id == deviceID || $0.id == raw }
        return isAC ? "switch" : "switch_led"
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        guard let client = client() else {
            throw SmartHomeProviderError(String(localized: "Smart Life is not configured."))
        }
        func commands(_ deviceID: String, _ entries: [[String: Any]]) async throws {
            _ = try await client.post("/v1.0/devices/\(Self.tuyaID(deviceID))/commands",
                                      body: ["commands": entries])
        }
        switch command {
        case .setPower(let deviceID, let on):
            lock.lock()
            let known = powerCodesByDeviceID[deviceID]
            lock.unlock()
            let code = Self.powerCode(for: deviceID, knownCode: known, in: plan)
            try await commands(deviceID, [["code": code, "value": on]])
        case .setBrightness(let deviceID, let value):
            let scaled = max(Int((min(max(value, 0.01), 1) * 1000).rounded()), 10)
            try await commands(deviceID, [["code": "switch_led", "value": true],
                                          ["code": "bright_value_v2", "value": scaled]])
        case .setColor(let deviceID, let hex):
            guard let hsv = SmartHomeColor.tuyaHSV(hex: hex) else { return }
            try await commands(deviceID, [["code": "work_mode", "value": "colour"],
                                          ["code": "colour_data_v2", "value": hsv]])
        case .setTargetTemperature(let deviceID, let celsius):
            try await commands(deviceID, [["code": "temp_set", "value": Int((celsius * 10).rounded())]])
        }
    }

    /// `tuya:bf1234` → `bf1234`.
    static func tuyaID(_ deviceID: String) -> String {
        deviceID.hasPrefix("tuya:") ? String(deviceID.dropFirst(5)) : deviceID
    }
}
