import Foundation

// HC-1a — what every smart home backend has in common, and nothing more.
//
// A provider reports the devices it can see and carries out a command. It never polls on its own
// schedule and never owns a timer: `SmartHomeStore` decides when a refresh happens and stops asking
// when nothing is drawing the home, which is what keeps the collapsed notch at zero idle CPU.
// Dual-compiled (App + Tests).

enum SmartHomeProviderID: String, Codable, CaseIterable, Sendable {
    case simulated
    case philipsHue
    case homeAssistant
    case homebridge
    case appleHome
    case smartLife

    /// Brand names stay verbatim; only the demo backend is a word that needs translating.
    var title: String {
        switch self {
        case .simulated: return String(localized: "Demo Home")
        case .philipsHue: return "Philips Hue"
        case .homeAssistant: return "Home Assistant"
        case .homebridge: return "Homebridge"
        case .appleHome: return "Apple Home"
        case .smartLife: return "Smart Life"
        }
    }

    var symbol: String {
        switch self {
        case .simulated: return "sparkles"
        case .philipsHue: return "lightbulb.led"
        case .homeAssistant: return "house.and.flag"
        case .homebridge: return "point.3.connected.trianglepath.dotted"
        case .appleHome: return "homekit"
        case .smartLife: return "antenna.radiowaves.left.and.right"
        }
    }

    /// The five ways to pair a real home. `simulated` is always on and needs nothing.
    static var connectable: [SmartHomeProviderID] {
        allCases.filter { $0 != .simulated }
    }
}

extension SmartHomeProviderID: Identifiable {
    var id: String { rawValue }
}

/// How a backend is doing. The store publishes one per provider so a failed bridge is a quiet row in
/// the deck rather than a home that silently stops updating.
enum SmartHomeConnectionState: Equatable, Sendable {
    case simulated
    case notConfigured
    case connecting
    case connected
    case failed(String)

    var isAvailable: Bool {
        switch self {
        case .simulated, .connected: return true
        case .notConfigured, .connecting, .failed: return false
        }
    }

    var label: String {
        switch self {
        case .simulated: return String(localized: "Demo")
        case .notConfigured: return String(localized: "Not configured")
        case .connecting: return String(localized: "Connecting")
        case .connected: return String(localized: "Connected")
        case .failed: return String(localized: "Not connected")
        }
    }
}

/// A backend. Implementations are reference types because they hold a `URLSession` and cached tokens,
/// and they must be safe to call from any task (the store calls them off the main actor).
protocol SmartHomeProvider: AnyObject, Sendable {
    var id: SmartHomeProviderID { get }
    /// Whether enough configuration exists to try. A provider that is not configured is never called,
    /// so it cannot open a socket or print a bridge error during launch.
    var isConfigured: Bool { get }
    /// The devices this backend currently reports. Throwing leaves the store's last known states alone.
    func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice]
    /// Carries out one command. Throws when the backend refused; the store then refreshes.
    func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws
}

/// The error a provider raises when it cannot do what was asked, with a message that is safe to show.
struct SmartHomeProviderError: LocalizedError, Equatable, Sendable {
    let message: String

    init(_ message: String) { self.message = message }

    var errorDescription: String? { message }
}
