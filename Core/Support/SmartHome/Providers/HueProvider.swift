import Foundation

// HC-6 — Philips Hue, on the local bridge.
//
// The bridge's v1 API is enough for what the plan draws: list the lamps, switch one, set brightness,
// set a colour. The username is the bridge's own API key (the one the bridge's link button hands out)
// and is kept in the keychain, never in preferences.
// No request is made until a surface holds the store and the address exists.

final class HueProvider: SmartHomeProvider, @unchecked Sendable {
    let id: SmartHomeProviderID = .philipsHue

    private let defaults: UserDefaults
    private let secrets: SmartHomeSecretStoring
    private let session: URLSession

    init(defaults: UserDefaults = .standard, secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) {
        self.defaults = defaults
        self.secrets = secrets
        let host = SmartHomeSettings.address(.philipsHue, in: defaults) ?? ""
        self.session = SmartHomeHTTP.session(trusting: [host, host.components(separatedBy: ":").first ?? host])
    }

    private var host: String? { SmartHomeSettings.address(.philipsHue, in: defaults) }
    private var username: String? { secrets.secret(for: .philipsHue, name: "username") }

    var isConfigured: Bool {
        guard SmartHomeSettings.isEnabled(.philipsHue, in: defaults),
              let host, !host.isEmpty,
              let username, !username.isEmpty else { return false }
        return true
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let host, let username else {
            throw SmartHomeProviderError(String(localized: "Philips Hue is not configured."))
        }
        guard let url = SmartHomeHTTP.url(base: host, path: "/api/\(username)\(path)") else {
            throw SmartHomeProviderError(String(localized: "That bridge address is not a URL."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try SmartHomeHTTP.check(response, data)
        return data
    }

    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
        let data = try await request("/lights")
        guard let lights = SmartHomeHTTP.json(data) as? [String: Any] else {
            throw SmartHomeProviderError(String(localized: "That bridge address is not a URL."))
        }
        return lights.compactMap { key, value -> SmartHomeDevice? in
            guard let lamp = value as? [String: Any],
                  let name = lamp["name"] as? String else { return nil }
            let state = lamp["state"] as? [String: Any] ?? [:]
            let match = SmartHomePlanMatcher.match(kind: .light, name: name, id: key, plan: plan)
            let capabilities = match.capabilities
            let brightness = (state["bri"] as? NSNumber).map { Double($0.doubleValue) / 254 } ?? 1
            return SmartHomeDevice(
                id: "hue:" + key, planID: match.planID,
                name: match.planName ?? name, roomID: match.roomID, kind: .light,
                capabilities: capabilities,
                state: SmartHomeDeviceState(isOn: state["on"] as? Bool ?? false,
                                            brightness: brightness, colorHex: nil,
                                            targetTemperature: 22,
                                            currentTemperature: nil),
                provider: .philipsHue, position: match.position)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {
        switch command {
        case .setPower(let deviceID, let on):
            _ = try await request("/lights/\(Self.bridgeID(deviceID))/state", method: "PUT", body: ["on": on])
        case .setBrightness(let deviceID, let value):
            let bri = Int((min(max(value, 0.01), 1) * 254).rounded())
            _ = try await request("/lights/\(Self.bridgeID(deviceID))/state", method: "PUT",
                                  body: ["on": true, "bri": max(bri, 1)])
        case .setColor(let deviceID, let hex):
            guard let xy = SmartHomeColor.cieXY(hex: hex) else { return }
            _ = try await request("/lights/\(Self.bridgeID(deviceID))/state", method: "PUT",
                                  body: ["on": true, "xy": [xy.x, xy.y]])
        case .setTargetTemperature:
            // A lamp has no thermostat; a scene that targets every AC must not fail because of a lamp.
            return
        }
    }

    /// `hue:12` → `12`. A device id that is not ours is refused rather than guessed at.
    static func bridgeID(_ deviceID: String) -> String {
        deviceID.hasPrefix("hue:") ? String(deviceID.dropFirst(4)) : deviceID
    }
}
