import AppKit
import Combine
import Foundation
import UsageLimitsKit

@MainActor
final class AIUsageAccounts: ObservableObject {
    static let shared = AIUsageAccounts()

    @Published private(set) var subscriptions: [AccountUsage] = []
    @Published private(set) var credits: [CreditEntry] = []
    @Published private(set) var refreshing = false
    @Published private(set) var refreshFailed = false
    /// Edge-triggered threshold alerts claimed from `UsageLimitsKit`'s `NotificationLedger`.
    @Published private(set) var pendingAlerts: [NotificationEvaluator.Event] = []
    var onThresholdAlert: ((NotificationEvaluator.Event) -> Void)?

    private let directory = URL.applicationSupportDirectory
        .appending(path: "KatiKati/AIUsage", directoryHint: .isDirectory)
    private lazy var container = UsageLimitsContainer(
        directory: directory, credentials: KeychainCredentialStore(service: "com.katikati.ai-usage.credentials"),
        publishesWidgetSnapshot: false
    )
    private var busyAccounts = false
    private var loaded = false

    private init() {
        Task { await readCache() }
    }

    func readCache() async {
        do {
            subscriptions = try await container.checkedUsage()
            credits = await container.credits()
            loaded = true
        } catch {
            refreshFailed = true
        }
    }

    func refresh(automatic: Bool) async {
        guard !refreshing, !busyAccounts else { return }
        refreshing = true
        defer { refreshing = false }
        if !loaded { await readCache() }
        guard loaded else { return }
        refreshFailed = false
        guard !subscriptions.isEmpty || !credits.isEmpty else { return }
        do {
            _ = try await container.refresh(automatic: automatic)
        } catch is CancellationError {
            // A cancelled refresh can still have updated other accounts.
        } catch {
            refreshFailed = true
        }
        await readCache()
        if let events = try? await container.pendingNotifications() {
            let deliverable = events.filter { !$0.line.isEmpty }
            if !deliverable.isEmpty {
                pendingAlerts.append(contentsOf: deliverable)
                if pendingAlerts.count > 20 { pendingAlerts = Array(pendingAlerts.suffix(20)) }
                deliverable.forEach { onThresholdAlert?($0) }
            }
        }
    }

    func dismissAlert(key: String) {
        pendingAlerts.removeAll { $0.key == key }
    }

    func notificationSettings() async -> NotificationSettings {
        await container.settings().notifications
    }

    func save(notificationSettings: NotificationSettings) async {
        var current = await container.settings()
        current.notifications = notificationSettings
        try? await container.save(settings: current)
    }

    func accounts(local: AgentUsageSnapshot, at now: Date = .now) -> [AIQuotaAccount] {
        let connected = subscriptions.map { usage in
            let snapshot = usage.snapshot
            let account = usage.account
            let reconnect = snapshot?.connectionStatus == .reconnectRequired
            let current = snapshot.map { $0.status != .failed && !$0.isStale(at: now) } ?? false
            let name = account.provider.displayName
            let symbol = AgentProvider(rawValue: account.provider.rawValue)?.symbol ?? "sparkles"
            return AIQuotaAccount(
                id: account.id, provider: name, label: Self.label(account), symbol: symbol,
                observedAt: snapshot?.fetchedAt, needsReconnect: reconnect,
                windows: (snapshot?.windows ?? []).map { window in
                    AIQuota(id: window.id, title: window.label,
                            fraction: window.exhausted ? 0 : window.remainingPercent.map { $0 / 100 },
                            reset: window.resetAt, estimated: false, scoped: window.scope != .global,
                            current: current && !reconnect && window.measured && (window.resetAt.map { $0 > now } ?? true))
                }, refreshFailed: snapshot?.status == .failed && !reconnect
            )
        }
        return AIQuotaAccount.ranked(connected + AIQuotaAccount.local(local.limits, now: now))
    }

    static func label(_ account: ProviderAccount) -> String {
        if let label = account.attributes["katikati.label"], !label.isEmpty { return label }
        if let email = account.email, let first = email.first, let at = email.lastIndex(of: "@") {
            return "\(first)•••\(email[at...])"
        }
        return account.displayName ?? String(localized: "Connected account")
    }

    static func allowsProviderSignIn(_ provider: ProviderID) -> Bool {
        // Populate only after the provider authorizes the client registration used by this build.
        let approved = Bundle.main.object(forInfoDictionaryKey: "KatiKatiAuthorizedAIProviderSignIns") as? [String] ?? []
        return approved.contains(provider.rawValue)
            && (provider != .antigravity || ProviderEndpoints.Antigravity.hasRegisteredClient)
    }

    func connect(
        _ provider: ProviderID, key: String, region: ProviderRegion, label: String,
        reconnecting existing: ProviderAccount?, showDeviceCode: (DeviceLoginChallenge) -> Void
    ) async throws {
        try await changeAccounts {
            let account: ProviderAccount
            if DeviceLoginSupport.style(for: provider) == .pastedKey
                || (DeviceLoginSupport.acceptsPastedKey(provider) && !key.isEmpty) {
                account = try await container.completePastedKeyLogin(provider: provider, key: key, region: region)
            } else {
                guard Self.allowsProviderSignIn(provider) else { throw AccountError.signInUnavailable }
                switch DeviceLoginSupport.style(for: provider) {
                case .pastedKey:
                    throw AccountError.signInUnavailable
                case .deviceCode:
                    account = try await deviceLogin(provider, region: region, showCode: showDeviceCode)
                case .loopbackRedirect:
                    do {
                        let challenge = try await container.beginLoopbackLogin(provider: provider)
                        let listener = LoopbackListener(challenge: challenge)
                        let code = try await listener.awaitCode(onReady: {
                            Task { @MainActor in NSWorkspace.shared.open(challenge.url) }
                        })
                        try Task.checkCancellation()
                        account = try await container.completeLoopbackLogin(code: code, challenge: challenge)
                    } catch LoopbackListener.ListenError.portUnavailable where provider == .codex {
                        account = try await deviceLogin(provider, region: region, showCode: showDeviceCode)
                    }
                }
            }
            try await saveLabel(label, for: account)
            if let existing, existing.id != account.id {
                // A different sign-in is a separate account. Keep the existing account available.
                throw AccountError.differentAccount
            }
        }
        await refresh(automatic: false)
    }

    private func deviceLogin(
        _ provider: ProviderID, region: ProviderRegion, showCode: (DeviceLoginChallenge) -> Void
    ) async throws -> ProviderAccount {
        let challenge = try await container.beginLogin(provider: provider, region: region)
        try Task.checkCancellation()
        showCode(challenge)
        return try await container.completeLogin(provider: provider, challenge: challenge)
    }

    func addCredit(
        _ provider: CreditProviderID, key: String, label: String, region: ProviderRegion, team: String,
        replacing existing: CreditAccount?
    ) async throws {
        try await changeAccounts {
            let account = try await container.addCreditAccount(
                provider: provider, key: key, label: label, region: region, teamID: team
            )
            if let existing, existing.id != account.id {
                try await container.removeCreditAccount(id: existing.id)
            }
        }
    }

    func remove(_ account: ProviderAccount) async throws {
        try await changeAccounts { try await container.remove(id: account.id) }
    }

    func remove(_ account: CreditAccount) async throws {
        try await changeAccounts { try await container.removeCreditAccount(id: account.id) }
    }

    func rename(_ account: ProviderAccount, to label: String) async throws {
        try await changeAccounts { try await saveLabel(label, for: account) }
    }

    func rename(_ account: CreditAccount, to label: String) async throws {
        try await changeAccounts {
            try await container.updateCreditAccount(id: account.id, label: label, lowThreshold: nil)
        }
    }

    private func saveLabel(_ label: String, for account: ProviderAccount) async throws {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        try await container.repository.setLabel(label, id: account.id)
    }

    private func changeAccounts(_ change: () async throws -> Void) async throws {
        guard !busyAccounts, !refreshing else { throw AccountError.busy }
        busyAccounts = true
        defer { busyAccounts = false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await container.prepareForUse()
        do {
            try await change()
        } catch {
            await readCache()
            throw error
        }
        await readCache()
    }

    enum AccountError: LocalizedError {
        case busy, signInUnavailable, differentAccount

        var errorDescription: String? {
            switch self {
            case .busy: return String(localized: "AI accounts are updating. Try again in a moment.")
            case .signInUnavailable: return String(localized: "This provider’s sign-in is unavailable in this build.")
            case .differentAccount: return String(localized: "A different account was connected. The original account is still listed.")
            }
        }
    }
}
