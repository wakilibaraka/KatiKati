import Foundation
import Security

// HC-6 — what every real backend needs before it can talk to a bridge.
//
// Addresses live in preferences, tokens live in the keychain, and the mapping from a bridge's device
// to a lamp on the plan is one pure function. Nothing here runs at launch: a provider is built only
// when its address exists, and it is never asked anything until a surface holds the store.
// Dual-compiled (App + Tests) except the keychain, which is guarded to keep tests off the login keychain.

/// Maps a backend's device onto a lamp or AC on the plan.
///
/// Bridges name devices in their own way ("Living Room Ceiling"), the plan names them its own way
/// ("Ceiling Light"), so a scene can only address a real device when the two agree. Matching is by
/// normalised name first, then by id; a device the plan does not place keeps its own id and lands in
/// the first room, so it still appears and can still be switched.
enum SmartHomePlanMatcher {
    static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Match: Equatable, Sendable {
        var planID: String
        var roomID: String
        var position: SmartHomePoint?
        var capabilities: [SmartHomeCapability]
        var planName: String?
    }

    static func match(
        kind: SmartHomeDeviceKind,
        name: String,
        id: String,
        plan: SmartHomePlan
    ) -> Match {
        let needle = normalize(name)
        switch kind {
        case .light:
            if let light = plan.lights.first(where: { normalize($0.name) == needle })
                ?? plan.lights.first(where: { normalize($0.id) == needle }) {
                var capabilities: [SmartHomeCapability] = [.brightness]
                if light.capabilitiesSet.contains("color") { capabilities.append(.color) }
                return Match(planID: light.id, roomID: light.room, position: light.pos,
                             capabilities: capabilities, planName: light.name)
            }
            return Match(planID: id, roomID: plan.rooms.first?.id ?? "",
                         position: plan.rooms.first?.center,
                         capabilities: [.brightness], planName: nil)
        case .airConditioner:
            if let ac = plan.acs.first(where: { normalize($0.name) == needle })
                ?? plan.acs.first(where: { normalize($0.id) == needle }) {
                return Match(planID: ac.id, roomID: ac.room, position: ac.pos,
                             capabilities: [.temperature], planName: ac.name)
            }
            return Match(planID: id, roomID: plan.rooms.first?.id ?? "",
                         position: plan.rooms.first?.center,
                         capabilities: [.temperature], planName: nil)
        }
    }
}

/// Colour conversions at the edge: a plan stores `#rrggbb`, a Hue bridge wants CIE xy and a Tuya bulb
/// wants HSV. Brightness is 0…1 everywhere inside the app and scaled per backend.
enum SmartHomeColor {
    static func components(hex: String) -> (r: Double, g: Double, b: Double)? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255,
                Double((value >> 8) & 0xFF) / 255,
                Double(value & 0xFF) / 255)
    }

    static func hex(r: Double, g: Double, b: Double) -> String {
        let clamp = { (v: Double) in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", clamp(r), clamp(g), clamp(b))
    }

    /// sRGB → CIE xy, the form a Hue bridge accepts. The wide-gamut correction is skipped on purpose:
    /// a plan colour is a mood, not a colour-managed print.
    static func cieXY(hex: String) -> (x: Double, y: Double)? {
        guard let (r, g, b) = components(hex: hex) else { return nil }
        func linear(_ v: Double) -> Double {
            v > 0.04045 ? pow((v + 0.055) / 1.055, 2.4) : v / 12.92
        }
        let lr = linear(r), lg = linear(g), lb = linear(b)
        // The standard sRGB (D65) matrix: white lands on the 0.3127, 0.3290 the bridges expect.
        let x = lr * 0.4124 + lg * 0.3576 + lb * 0.1805
        let y = lr * 0.2126 + lg * 0.7152 + lb * 0.0722
        let z = lr * 0.0193 + lg * 0.1192 + lb * 0.9505
        let sum = x + y + z
        guard sum > 0 else { return nil }
        return (x / sum, y / sum)
    }

    /// sRGB → HSV: hue 0…360, saturation and value 0…1. Each backend scales at its own edge, so the
    /// conversion — the part that is easy to get subtly wrong — exists once rather than per vendor.
    static func hsv(hex: String) -> (hue: Double, saturation: Double, value: Double)? {
        guard let (r, g, b) = components(hex: hex) else { return nil }
        let maximum = max(r, g, b), minimum = min(r, g, b)
        let delta = maximum - minimum
        var hue: Double = 0
        if delta > 0 {
            if maximum == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maximum == g { hue = 60 * ((b - r) / delta + 2) }
            else { hue = 60 * ((r - g) / delta + 4) }
        }
        if hue < 0 { hue += 360 }
        return (hue, maximum == 0 ? 0 : delta / maximum, maximum)
    }

    /// The same colour in Tuya's packed form: hue, saturation and value as four hex digits each.
    static func tuyaHSV(hex: String) -> String? {
        guard let hsv = hsv(hex: hex) else { return nil }
        return String(format: "%04x%04x%04x",
                      Int(hsv.hue), Int(hsv.saturation * 1000), Int(hsv.value * 1000))
    }
}

// MARK: - Preferences and secrets

/// Bridge addresses and the "this backend is enabled" switch, in preferences. A token never goes here.
enum SmartHomeSettings {
    static let prefix = "com.katikati.smartHome."

    static func addressKey(_ provider: SmartHomeProviderID) -> String { "\(prefix)\(provider.rawValue).address" }
    static func enabledKey(_ provider: SmartHomeProviderID) -> String { "\(prefix)\(provider.rawValue).enabled" }
    static func extraKey(_ provider: SmartHomeProviderID, _ name: String) -> String {
        "\(prefix)\(provider.rawValue).\(name)"
    }

    static func address(_ provider: SmartHomeProviderID, in defaults: UserDefaults = .standard) -> String? {
        let raw = defaults.string(forKey: addressKey(provider))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty ?? true) ? nil : raw
    }

    static func isEnabled(_ provider: SmartHomeProviderID, in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey(provider))
    }

    static func setEnabled(_ enabled: Bool, for provider: SmartHomeProviderID,
                           in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey(provider))
    }
}

protocol SmartHomeSecretStoring: Sendable {
    func secret(for provider: SmartHomeProviderID, name: String) -> String?
    func setSecret(_ value: String?, for provider: SmartHomeProviderID, name: String)
}

/// Tokens and bridge usernames, in the login keychain. One item per `service = provider`, `account = name`
/// so rotating a Home Assistant token cannot disturb a Hue username.
final class SmartHomeKeychain: SmartHomeSecretStoring, @unchecked Sendable {
    static let shared = SmartHomeKeychain()

    private let servicePrefix = "com.katikati.smartHome."

    private func query(_ provider: SmartHomeProviderID, _ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: servicePrefix + provider.rawValue,
         kSecAttrAccount as String: name]
    }

    func secret(for provider: SmartHomeProviderID, name: String) -> String? {
        #if canImport(Security)
        var request = query(provider, name)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    func setSecret(_ value: String?, for provider: SmartHomeProviderID, name: String) {
        #if canImport(Security)
        let base = query(provider, name)
        guard let value, let data = value.data(using: .utf8) else {
            SecItemDelete(base as CFDictionary)
            return
        }
        let update = [kSecValueData as String: data]
        if SecItemUpdate(base as CFDictionary, update as CFDictionary) == errSecSuccess { return }
        var insert = base
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
        #endif
    }
}

/// An in-memory store for tests and previews, so nothing touches the login keychain off the real path.
final class SmartHomeEphemeralSecrets: SmartHomeSecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func secret(for provider: SmartHomeProviderID, name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values["\(provider.rawValue).\(name)"]
    }

    func setSecret(_ value: String?, for provider: SmartHomeProviderID, name: String) {
        lock.lock(); defer { lock.unlock() }
        values["\(provider.rawValue).\(name)"] = value
    }
}

// MARK: - HTTP

/// Trusts the certificate of the bridge the owner typed in, and nothing else.
///
/// A Hue bridge presents a self-signed certificate on the local network, so the system's default
/// challenge fails and every request would be refused. The exception is scoped to the configured host,
/// which is why this is a delegate rather than an "allow everything" transport policy.
final class SmartHomeBridgeTrust: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let allowedHosts: Set<String>

    init(allowedHosts: Set<String>) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              allowedHosts.contains(challenge.protectionSpace.host.lowercased()),
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

enum SmartHomeHTTP {
    /// A session for one backend, trusting only the hosts that backend was configured with.
    static func session(trusting hosts: [String]) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration,
                          delegate: SmartHomeBridgeTrust(allowedHosts: Set(hosts)),
                          delegateQueue: nil)
    }

    static func url(base: String, path: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text + path)
    }

    static func json(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw SmartHomeProviderError(String(localized: "The bridge did not answer."))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SmartHomeProviderError("HTTP \(http.statusCode)")
        }
    }
}

/// The one request path the HTTP backends share.
///
/// Hue, Home Assistant and Homebridge differ in their paths and in how they authenticate, not in how
/// they talk: an address, a JSON body and the same status check. One client keeps a token from leaking
/// into a log line three different ways, and leaves each provider with only its own vocabulary.
struct SmartHomeBridgeClient: Sendable {
    let base: String
    let session: URLSession
    /// Nil for a bridge whose key travels in the URL, as Hue's does.
    var authorization: String?

    func request(_ path: String, method: String = "GET",
                 body: [String: Any]? = nil) async throws -> Data {
        guard let url = SmartHomeHTTP.url(base: base, path: path) else {
            throw SmartHomeProviderError(String(localized: "That bridge address is not a URL."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try SmartHomeHTTP.check(response)
        return data
    }
}

/// Caches a host-pinned `URLSession` and rebuilds it when the configured bridge host changes.
final class SmartHomeSessionCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedHost: String?
    private var cachedSession: URLSession?

    func session(for host: String) -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if cachedHost == host, let cachedSession { return cachedSession }
        let stripped = host.components(separatedBy: ":").first ?? host
        let parsedHost = URL(string: host.contains("://") ? host : "http://\(host)")?.host
        let hosts = Array(Set([host, stripped, parsedHost].compactMap { $0 }.filter { !$0.isEmpty }))
        let next = SmartHomeHTTP.session(trusting: hosts)
        cachedHost = host
        cachedSession = next
        return next
    }
}
