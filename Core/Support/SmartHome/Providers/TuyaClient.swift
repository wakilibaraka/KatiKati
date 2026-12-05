import CryptoKit
import Foundation

// HC-7 — Smart Life / Tuya, signed at the edge.
//
// Tuya's cloud signs every request with HMAC-SHA256 over the client id, the access token, a timestamp,
// a nonce and a canonical request line. The signature is pure arithmetic, so it lives here as a value
// the tests can pin, and the client only adds the transport around it.
//
// This is the one backend that needs credentials the app cannot obtain on its own: a Tuya IoT project's
// client id and secret, and the ids of the devices that project can see.

enum TuyaSignature {
    /// The canonical request line Tuya signs: method, content hash, an empty header block, then the path.
    static func stringToSign(method: String, path: String, query: String, body: String) -> String {
        let url = query.isEmpty ? path : "\(path)?\(query)"
        return "\(method)\n\(sha256Hex(body))\n\n\(url)"
    }

    static func sign(clientID: String, clientSecret: String, accessToken: String,
                     timestamp: String, nonce: String, stringToSign: String) -> String {
        hmacSHA256Hex(key: clientSecret,
                      message: clientID + accessToken + timestamp + nonce + stringToSign).uppercased()
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func hmacSHA256Hex(key: String, message: String) -> String {
        let symmetric = SymmetricKey(data: Data(key.utf8))
        let code = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: symmetric)
        return code.map { String(format: "%02x", $0) }.joined()
    }
}

/// A Tuya cloud session: one cached token, and a signed request per call.
final class TuyaClient: @unchecked Sendable {
    enum Region: String, CaseIterable, Sendable {
        case europe = "https://openapi.tuyaeu.com"
        case america = "https://openapi.tuyaus.com"
        case china = "https://openapi.tuyacn.com"
        case india = "https://openapi.tuyain.com"
    }

    private let clientID: String
    private let clientSecret: String
    private let region: Region
    private let session: URLSession
    private var token: String?
    private var tokenExpiry: Date = .distantPast
    private let lock = NSLock()

    init(clientID: String, clientSecret: String, region: Region,
         session: URLSession = SmartHomeHTTP.session(trusting: [])) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.region = region
        self.session = session
    }

    func accessToken() async throws -> String {
        lock.lock()
        if let token, Date() < tokenExpiry {
            lock.unlock()
            return token
        }
        lock.unlock()
        let issued = try await call(method: "GET", path: "/v1.0/token", query: "grant_type=1",
                                    body: nil, token: nil)
        guard let result = issued["result"] as? [String: Any],
              let fresh = result["access_token"] as? String else {
            throw SmartHomeProviderError(String(localized: "Smart Life refused the credentials."))
        }
        let lifetime = (result["expire_time"] as? NSNumber)?.doubleValue ?? 3600
        lock.lock()
        token = fresh
        tokenExpiry = Date().addingTimeInterval(max(lifetime - 60, 60))
        lock.unlock()
        return fresh
    }

    func get(_ path: String, query: String = "") async throws -> Any? {
        try await call(method: "GET", path: path, query: query, body: nil, token: accessToken())["result"]
    }

    func post(_ path: String, body: [String: Any]) async throws -> Any? {
        let data = try JSONSerialization.data(withJSONObject: body)
        let text = String(data: data, encoding: .utf8) ?? "{}"
        return try await call(method: "POST", path: path, query: "", body: text,
                              token: accessToken())["result"]
    }

    @discardableResult
    private func call(method: String, path: String, query: String, body: String?,
                      token: String?) async throws -> [String: Any] {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let nonce = String(UUID().uuidString.prefix(16)).lowercased()
        let canonical = TuyaSignature.stringToSign(method: method, path: path, query: query,
                                                   body: body ?? "")
        let signature = TuyaSignature.sign(clientID: clientID, clientSecret: clientSecret,
                                           accessToken: token ?? "", timestamp: timestamp,
                                           nonce: nonce, stringToSign: canonical)
        guard let url = URL(string: region.rawValue + path + (query.isEmpty ? "" : "?" + query)) else {
            throw SmartHomeProviderError(String(localized: "That bridge address is not a URL."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(clientID, forHTTPHeaderField: "client_id")
        request.setValue(signature, forHTTPHeaderField: "sign")
        request.setValue(timestamp, forHTTPHeaderField: "t")
        request.setValue(nonce, forHTTPHeaderField: "nonce")
        request.setValue("HMAC-SHA256", forHTTPHeaderField: "sign_method")
        if let token { request.setValue(token, forHTTPHeaderField: "access_token") }
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try SmartHomeHTTP.check(response, data)
        guard let object = SmartHomeHTTP.json(data) as? [String: Any] else {
            throw SmartHomeProviderError(String(localized: "The bridge did not answer."))
        }
        if let success = object["success"] as? Bool, success == false {
            let message = (object["msg"] as? String) ?? "Tuya"
            throw SmartHomeProviderError(message)
        }
        return object
    }
}
