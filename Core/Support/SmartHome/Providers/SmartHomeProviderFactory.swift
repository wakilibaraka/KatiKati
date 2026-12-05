import Foundation

// HC-1a — the one place the real backends are built.
//
// Constructing a provider reads preferences and a keychain item and nothing else: no socket is opened
// and no timer starts until a surface holds the store and a backend is configured. That is what keeps
// launch cost at zero for an owner who never pairs anything.
// Dual-compiled (App + Tests).

enum SmartHomeProviderFactory {
    static func providers(defaults: UserDefaults = .standard,
                          secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) -> [SmartHomeProvider] {
        [
            SimulatedProvider(),
            HueProvider(defaults: defaults, secrets: secrets),
            HomeAssistantProvider(defaults: defaults, secrets: secrets),
            HomebridgeProvider(defaults: defaults, secrets: secrets),
            AppleHomeProvider(defaults: defaults),
            SmartLifeProvider(defaults: defaults, secrets: secrets)
        ]
    }

    /// Only the backends that are switched on and configured. Used by callers that do not want an
    /// unconfigured row at all; the store itself keeps every provider so Settings can list them.
    static func configuredProviders(defaults: UserDefaults = .standard,
                                    secrets: SmartHomeSecretStoring = SmartHomeKeychain.shared) -> [SmartHomeProvider] {
        providers(defaults: defaults, secrets: secrets).filter { $0.id != .simulated && $0.isConfigured }
    }
}
