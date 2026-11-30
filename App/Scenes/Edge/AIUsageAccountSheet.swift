import SwiftUI
import UsageLimitsKit

struct AIUsageAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var accounts: AIUsageAccounts
    let startWithCredit: Bool

    @State private var form: FormKind?
    @State private var subscription: ProviderID = .kimi
    @State private var credit: CreditProviderID = .openrouter
    @State private var region: ProviderRegion = .cn
    @State private var key = ""
    @State private var label = ""
    @State private var team = ""
    @State private var deviceCode: DeviceLoginChallenge?
    @State private var errorMessage: String?
    @State private var work: Task<Void, Never>?
    @State private var removal: FormKind?

    private enum FormKind {
        case subscription(ProviderAccount?)
        case credit(CreditAccount?)
        case renameSubscription(ProviderAccount)
        case renameCredit(CreditAccount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("AI Accounts").font(.title2.weight(.semibold))
                Spacer()
                Button {
                    work?.cancel()
                    dismiss()
                } label: {
                    Text("Done")
                }
            }
            if let form {
                editor(form)
            } else {
                accountList
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { if startWithCredit { start(.credit(nil)) } }
        .onDisappear { work?.cancel() }
        .confirmationDialog(String(localized: "Remove this account?"), isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        )) {
            Button("Remove", role: .destructive) {
                let selection = removal
                run {
                    switch selection {
                    case .subscription(let account?): try await accounts.remove(account)
                    case .credit(let account?): try await accounts.remove(account)
                    default: break
                    }
                }
            }
        }
    }

    private var accountList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Subscriptions").font(.headline)
                ForEach(accounts.subscriptions, id: \.account.id) { usage in
                    let account = usage.account
                    accountRow(title: account.provider.displayName, subtitle: AIUsageAccounts.label(account)) {
                        Button("Rename") { start(.renameSubscription(account)) }
                        Button("Reconnect") { start(.subscription(account)) }
                        Button("Remove", role: .destructive) { removal = .subscription(account) }
                    }
                }
                Button("Add subscription") { start(.subscription(nil)) }
                Divider().padding(.vertical, 4)
                Text("Credits").font(.headline)
                ForEach(accounts.credits) { entry in
                    let account = entry.account
                    accountRow(title: account.provider.displayName, subtitle: account.label) {
                        Button("Rename") { start(.renameCredit(account)) }
                        Button("Replace API key") { start(.credit(account)) }
                        Button("Remove", role: .destructive) { removal = .credit(account) }
                    }
                }
                Button("Add credit balance") { start(.credit(nil)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 6)
        }
        .frame(minHeight: 160, maxHeight: 320)
        .disabled(work != nil)
    }

    private func accountRow(
        title: String, subtitle: String, @ViewBuilder actions: () -> some View
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                actions()
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .fixedSize()
            .accessibilityLabel(Text(title))
        }
    }

    private var subscriptionUsesKey: Bool {
        DeviceLoginSupport.style(for: subscription) == .pastedKey
            || DeviceLoginSupport.acceptsPastedKey(subscription)
    }

    private var canConnect: Bool {
        if subscriptionUsesKey { return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return AIUsageAccounts.allowsProviderSignIn(subscription)
    }

    private func editor(_ form: FormKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                switch form {
                case .subscription(let existing):
                    Picker("Provider", selection: $subscription) {
                        ForEach(ProviderID.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .disabled(existing != nil)
                    .onChange(of: subscription) { _, value in
                        region = ProviderRegion.defaultRegion(for: value)
                        key = ""
                    }
                    if !ProviderRegion.options(for: subscription).isEmpty {
                        Picker("Region", selection: $region) {
                            ForEach(ProviderRegion.options(for: subscription), id: \.self) {
                                Text($0.label(for: subscription)).tag($0)
                            }
                        }
                    }
                    if subscriptionUsesKey {
                        SecureField(String(localized: "API Key"), text: $key)
                    } else if !AIUsageAccounts.allowsProviderSignIn(subscription) {
                        Text("This provider’s sign-in is unavailable in this build.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    TextField("Account label", text: $label)
                case .credit(let existing):
                    Picker("Provider", selection: $credit) {
                        ForEach(CreditProviderID.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .disabled(existing != nil)
                    .onChange(of: credit) { _, _ in key = ""; team = ""; region = .intl }
                    SecureField(String(localized: "API Key"), text: $key)
                    Text(credit.keyHint).font(.caption).foregroundStyle(.secondary)
                    TextField("Account label", text: $label)
                    if credit.hasRegion {
                        Picker("Region", selection: $region) {
                            Text("International").tag(ProviderRegion.intl)
                            Text("China").tag(ProviderRegion.cn)
                        }
                    }
                    if credit.acceptsTeamID { TextField("Team ID", text: $team) }
                case .renameSubscription, .renameCredit:
                    TextField("Account label", text: $label)
                }
            }
            .disabled(work != nil)
            if let deviceCode {
                Text(verbatim: deviceCode.userCode)
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
                if let url = URL(string: deviceCode.verificationURIComplete ?? deviceCode.verificationURI),
                   url.scheme == "https", url.host != nil {
                    Link(String(localized: "Open provider sign-in"), destination: url)
                }
            }
            HStack {
                if work != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") {
                    if let work {
                        work.cancel()
                    } else {
                        self.form = nil
                        errorMessage = nil
                    }
                }
                Button("Save") {
                    save(form)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(work != nil || !canSave(form))
            }
        }
    }

    private func start(_ kind: FormKind) {
        errorMessage = nil
        key = ""
        deviceCode = nil
        switch kind {
        case .subscription(let account):
            subscription = account?.provider ?? .kimi
            region = account.flatMap { $0.attributes[ProviderRegion.key].flatMap(ProviderRegion.init(rawValue:)) }
                ?? ProviderRegion.defaultRegion(for: subscription)
            label = account?.attributes["katikati.label"] ?? ""
        case .credit(let account):
            credit = account?.provider ?? .openrouter
            region = account?.region ?? .intl
            team = account?.teamID ?? ""
            label = account?.label ?? ""
        case .renameSubscription(let account):
            label = AIUsageAccounts.label(account)
        case .renameCredit(let account):
            label = account.label
        }
        form = kind
    }

    private func canSave(_ kind: FormKind) -> Bool {
        switch kind {
        case .subscription: return canConnect
        case .credit: return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .renameSubscription, .renameCredit: return !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func save(_ kind: FormKind) {
        run {
            switch kind {
            case .subscription(let account):
                try await accounts.connect(subscription, key: key, region: region, label: label, reconnecting: account) {
                    deviceCode = $0
                }
            case .credit(let account):
                try await accounts.addCredit(credit, key: key, label: label, region: region, team: team, replacing: account)
            case .renameSubscription(let account):
                try await accounts.rename(account, to: label)
            case .renameCredit(let account):
                try await accounts.rename(account, to: label)
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        work = Task {
            defer { work = nil; deviceCode = nil; key = "" }
            do {
                try await action()
                form = nil
            } catch is CancellationError {
                form = nil
            } catch let failure as AIUsageAccounts.AccountError {
                errorMessage = failure.localizedDescription
            } catch {
                errorMessage = String(localized: "Couldn’t update the account. Check the connection and try again.")
            }
        }
    }
}
