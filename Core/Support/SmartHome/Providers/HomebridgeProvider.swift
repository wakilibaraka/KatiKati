import Foundation

// HC-6 — Homebridge, through its Config UI X accessory API.
//
// Homebridge's Config UI X exposes `/api/accessories` with each accessory's service type and its
// characteristic values, and accepts a JSON patch on one accessory. That is enough to list lamps and
// thermostats and to write `On`, `Brightness` and `TargetTemperature` — the same characteristics
// HomeKit itself would carry, without this app needing the HomeKit entitlement for a Homebridge home.
// The UI's access token is kept in the keychain.

final class HomebridgeProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .homebridge

    private let defaults: UserDefaults
    private let secrets: SmartHomeSecretStoring
    private let session: URLSession

    init(defaults: UserDefaults = .standard, secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) {
        self.defaults = defaults
        self.secrets = secrets
        let host = SmartHomeSettings.address(.homebridge, in: defaults) ?? ""
        self.session = SmartHomeHTTP.session(trusting: [host, host.components(separatedBy: ":").first ?? host])
    }

    private var baseURL: String? { SmartHomeSettings.address(.homebridge, in: defaults) }
    private var token: String? { secrets.secret(for: .homebridge, name: "token") }

    var isConfigured: Bool {
        guard SmartHomeSettings.isEnabled(.homebridge, in: defaults),
              let baseURL, !baseURL.isEmpty,
              let token, !token.isEmpty else { return false }
        return true
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let baseURL, let token else {
            throw SmartHomeProviderError(String(localized: "Homebridge is not configured."))
        }
        guard let url = SmartHomeHTTP.url(base: baseURL, path: path) else {
            throw SmartHomeProviderError(String(localized: "That bridge address is not a URL."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try SmartHomeHTTP.check(response, data)
        return data
    }

    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
        let data = try await request("/api/accessories")
        guard let accessories = SmartHomeHTTP.json(data) as? [[String: Any]] else {
            throw SmartHomeProviderError(String(localized: "The bridge did not answer."))
        }
        var found: [SmartHomeDevice] = []
        for accessory in accessories {
            guard let uniqueID = accessory["uniqueId"] as? String,
                  let serviceType = accessory["type"] as? String,
                  let values = accessory["values"] as? [String: Any] else { continue }
            let name = values["Name"] as? String ?? accessory["serviceName"] as? String ?? uniqueID
            switch serviceType {
            case "Lightbulb":
                let match = SmartHomePlanMatcher.match(kind: .light, name: name, id: uniqueID, plan: plan)
                var capabilities = match.capabilities
                if values["Hue"] != nil || values["Saturation"] != nil { capabilities.append(.color) }
                let brightness = (values["Brightness"] as? NSNumber).map { $0.doubleValue / 100 } ?? 1
                found.append(SmartHomeDevice(
                    id: "hb:" + uniqueID, planID: match.planID, name: match.planName ?? name,
                    roomID: match.roomID, kind: .light, capabilities: capabilities,
                    state: SmartHomeDeviceState(isOn: (values["On"] as? Bool) ?? false,
                                                brightness: brightness, colorHex: nil,
                                                targetTemperature: 22, currentTemperature: nil),
                    provider: .homebridge, position: match.position))
            case "Thermostat":
                let match = SmartHomePlanMatcher.match(kind: .airConditioner, name: name,
                                                       id: uniqueID, plan: plan)
                let target = (values["TargetTemperature"] as? NSNumber)?.doubleValue ?? 22
                let current = (values["CurrentTemperature"] as? NSNumber)?.doubleValue
                found.append(SmartHomeDevice(
                    id: "hb:" + uniqueID, planID: match.planID, name: match.planName ?? name,
                    roomID: match.roomID, kind: .airConditioner, capabilities: [.temperature],
                    state: SmartHomeDeviceState(isOn: (values["TargetHeatingCoolingState"] as? Int ?? 0) != 0,
                                                brightness: 1, colorHex: nil,
                                                targetTemperature: target, currentTemperature: current),
                    provider: .homebridge, position: match.position))
            default:
                continue
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        /// Config UI X writes one characteristic at a time, on one accessory.
        func write(_ deviceID: String, _ characteristic: String, _ value: Any) async throws {
            let uniqueID = Self.uniqueID(deviceID)
            _ = try await request("/api/accessories/" + uniqueID, method: "PUT",
                                  body: [characteristic: value])
        }
        switch command {
        case .setPower(let deviceID, let on):
            // A thermostat's power is its mode: 1 is heat, 0 is off, which every Homebridge AC maps.
            if deviceID.contains("thermostat-") || plan.acs.contains(where: { "hb:" + $0.id == deviceID }) {
                try await write(deviceID, "TargetHeatingCoolingState", on ? 1 : 0)
            } else {
                try await write(deviceID, "On", on)
            }
        case .setBrightness(let deviceID, let value):
            try await write(deviceID, "Brightness", Int((min(max(value, 0.01), 1) * 100).rounded()))
        case .setColor(let deviceID, let hex):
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
            try await write(deviceID, "Hue", Int(hue.rounded()))
            try await write(deviceID, "Saturation", Int((maximum == 0 ? 0 : delta / maximum * 100).rounded()))
        case .setTargetTemperature(let deviceID, let celsius):
            try await write(deviceID, "TargetTemperature", celsius)
        }
    }

    /// `hb:8b6f…` → `8b6f…`.
    static func uniqueID(_ deviceID: String) -> String {
        deviceID.hasPrefix("hb:") ? String(deviceID.dropFirst(3)) : deviceID
    }
}
