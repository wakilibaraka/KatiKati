import Foundation

// HC-6 — Home Assistant over its REST API.
//
// `GET /api/states` already speaks the vocabulary the plan needs: `light.*` entities and `climate.*`
// entities, each with a friendly name and its current attributes. Writes go through the service
// endpoints, which is the same path the Home Assistant UI uses.
// The long-lived access token is kept in the keychain.

final class HomeAssistantProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .homeAssistant

    private let defaults: UserDefaults
    private let secrets: SmartHomeSecretStoring
    private let session: URLSession

    init(defaults: UserDefaults = .standard, secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) {
        self.defaults = defaults
        self.secrets = secrets
        let host = SmartHomeSettings.address(.homeAssistant, in: defaults) ?? ""
        self.session = SmartHomeHTTP.session(trusting: [host, host.components(separatedBy: ":").first ?? host])
    }

    private var baseURL: String? { SmartHomeSettings.address(.homeAssistant, in: defaults) }
    private var token: String? { secrets.secret(for: .homeAssistant, name: "token") }

    var isConfigured: Bool {
        guard SmartHomeSettings.isEnabled(.homeAssistant, in: defaults),
              let baseURL, !baseURL.isEmpty,
              let token, !token.isEmpty else { return false }
        return true
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let baseURL, let token else {
            throw SmartHomeProviderError(String(localized: "Home Assistant is not configured."))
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
        let data = try await request("/api/states")
        guard let states = SmartHomeHTTP.json(data) as? [[String: Any]] else {
            throw SmartHomeProviderError(String(localized: "The bridge did not answer."))
        }
        var found: [SmartHomeDevice] = []
        for state in states {
            guard let entity = state["entity_id"] as? String,
                  let attributes = state["attributes"] as? [String: Any] else { continue }
            let name = attributes["friendly_name"] as? String ?? entity
            if entity.hasPrefix("light.") {
                let match = SmartHomePlanMatcher.match(kind: .light, name: name, id: entity, plan: plan)
                var capabilities = match.capabilities
                let modes = attributes["supported_color_modes"] as? [String] ?? []
                if modes.contains(where: { $0 != "brightness" && $0 != "onoff" }) {
                    capabilities.append(.color)
                }
                let brightness = Double(attributes["brightness"] as? Int ?? 255) / 255
                found.append(SmartHomeDevice(
                    id: "ha:" + entity, planID: match.planID, name: match.planName ?? name,
                    roomID: match.roomID, kind: .light, capabilities: capabilities,
                    state: SmartHomeDeviceState(isOn: (state["state"] as? String) == "on",
                                                brightness: brightness, colorHex: nil,
                                                targetTemperature: 22, currentTemperature: nil),
                    provider: .homeAssistant, position: match.position))
            } else if entity.hasPrefix("climate.") {
                let match = SmartHomePlanMatcher.match(kind: .airConditioner, name: name, id: entity, plan: plan)
                let target = (attributes["temperature"] as? NSNumber)?.doubleValue ?? 22
                found.append(SmartHomeDevice(
                    id: "ha:" + entity, planID: match.planID, name: match.planName ?? name,
                    roomID: match.roomID, kind: .airConditioner, capabilities: [.temperature],
                    state: SmartHomeDeviceState(isOn: (state["state"] as? String) == "cool"
                                                || (state["state"] as? String) == "heat"
                                                || (state["state"] as? String) == "heat_cool",
                                                brightness: 1, colorHex: nil,
                                                targetTemperature: target, currentTemperature: nil),
                    provider: .homeAssistant, position: match.position))
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        switch command {
        case .setPower(let deviceID, let on):
            let entity = Self.entity(deviceID)
            let domain = entity.hasPrefix("climate.") ? "climate" : "light"
            _ = try await request("/api/services/\(domain)/\(on ? "turn_on" : "turn_off")", method: "POST",
                                  body: ["entity_id": entity])
        case .setBrightness(let deviceID, let value):
            _ = try await request("/api/services/light/turn_on", method: "POST",
                                  body: ["entity_id": Self.entity(deviceID),
                                         "brightness_pct": Int((min(max(value, 0.01), 1) * 100).rounded())])
        case .setColor(let deviceID, let hex):
            guard let (r, g, b) = SmartHomeColor.components(hex: hex) else { return }
            _ = try await request("/api/services/light/turn_on", method: "POST",
                                  body: ["entity_id": Self.entity(deviceID),
                                         "rgb_color": [Int(r * 255), Int(g * 255), Int(b * 255)]])
        case .setTargetTemperature(let deviceID, let celsius):
            _ = try await request("/api/services/climate/set_temperature", method: "POST",
                                  body: ["entity_id": Self.entity(deviceID), "temperature": celsius])
        }
    }

    /// `ha:light.kitchen` → `light.kitchen`.
    static func entity(_ deviceID: String) -> String {
        deviceID.hasPrefix("ha:") ? String(deviceID.dropFirst(3)) : deviceID
    }
}
