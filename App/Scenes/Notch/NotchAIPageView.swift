import SwiftUI

struct NotchAIPageView: View {
    private enum Section: String, CaseIterable {
        case activity, limits, issues

        var title: Text {
            switch self {
            case .activity: Text("Activity")
            case .limits: Text("Usage limits")
            case .issues: Text("Issues")
            }
        }
    }

    var compact = false
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var accounts = AIUsageAccounts.shared
    @ObservedObject private var approvals = ClaudeApprovalService.shared
    @State private var section = Section.activity
    @State private var provider: AgentProvider?

    var body: some View {
        let showsCountdown = section == .limits || (section == .activity && usage.snapshot.activeTurn?.isActive == true)
        TimelineView(.periodic(from: .now, by: showsCountdown ? 1 : 60)) { context in
            let snapshot = usage.snapshot
            let rows = accounts.accounts(local: snapshot, at: context.date)
            VStack(alignment: .leading, spacing: 6) {
                Picker("AI Usage", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { item in
                        item.title.tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        switch section {
                        case .activity: activity(snapshot, rows: rows, now: context.date)
                        case .limits: limits(rows, now: context.date)
                        case .issues: issues(rows)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.top)
                .id(section)
            }
            .font(.caption)
            .padding(compact ? 6 : 10)
            .foregroundStyle(.white)
            .notchCard()
        }
        .onAppear { usage.startMonitoring() }
        .task(id: section) {
            if section == .limits { await accounts.refresh(automatic: true) }
        }
    }

    private func activity(_ snapshot: AgentUsageSnapshot, rows: [AIQuotaAccount], now: Date) -> some View {
        let turns = snapshot.distinctRecentTurns
        return Group {
            HStack {
                Text(AIQuotaText.summary(rows.first)).lineLimit(1)
                Spacer(minLength: 4)
                Picker("Provider", selection: $provider) {
                    Text("All").tag(nil as AgentProvider?)
                    ForEach(AgentProvider.allCases) { item in
                        Text(item.displayName).tag(Optional(item))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if !approvals.requests.isEmpty {
                Button("Pending approvals") { section = .issues }
            }
            let visible = turns.filter { provider == nil || $0.provider == provider }
            if visible.isEmpty {
                Text("No recent activity").foregroundStyle(.secondary)
            }
            ForEach(visible, id: \.providerScopedID) { turn in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(turn.provider.displayName + " · " + turn.model).lineLimit(1)
                        Spacer(minLength: 4)
                        if turn.isActive {
                            Text(turn.started..<max(turn.started, now), format: .timeDuration)
                                .monospacedDigit()
                        } else {
                            Text(turn.lastActivity, style: .relative)
                        }
                    }
                    Text((turn.project as NSString).lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func limits(_ rows: [AIQuotaAccount], now: Date) -> some View {
        Group {
            HStack {
                if rows.isEmpty { Text("Quota unavailable") }
                Spacer(minLength: 4)
                Button {
                    usage.refreshAsync()
                    Task { await accounts.refresh(automatic: false) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }
                .disabled(accounts.refreshing)
            }
            ForEach(rows) { account in
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.provider + " · " + account.label).fontWeight(.semibold)
                    if let observed = account.observedAt {
                        Text(AIQuotaText.updated(observed)).foregroundStyle(.secondary)
                    }
                    if account.needsReconnect {
                        Text("Reconnect required")
                    } else if account.windows.isEmpty {
                        Text("Quota unavailable")
                    } else if account.headline == nil {
                        Text("Waiting for fresh usage")
                    }
                    ForEach(account.windows) { quota in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(quota.title)
                                AIQuotaText.reset(quota).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(AIQuotaText.left(quota.current ? quota.fraction : nil))
                                if let reset = quota.reset, quota.current {
                                    Text(now..<max(reset, now), format: .timeDuration).monospacedDigit()
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func issues(_ rows: [AIQuotaAccount]) -> some View {
        let reconnect = rows.filter(\.needsReconnect)
        let failed = rows.filter(\.refreshFailed)
        return Group {
            ForEach(approvals.requests) { request in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pending approvals").fontWeight(.semibold)
                    Text(request.summary).lineLimit(2)
                }
            }
            ForEach(reconnect) { account in
                Text(account.provider + " · " + account.label)
                Button("Reconnect") { AppDelegate.shared?.showSideDeck(.aiMissionControl) }
            }
            ForEach(failed) { account in
                Text(account.provider + " · " + account.label)
            }
            if accounts.refreshFailed || !failed.isEmpty {
                Text("Refresh unavailable")
                Button("Retry") { Task { await accounts.refresh(automatic: false) } }
                    .disabled(accounts.refreshing)
            } else if approvals.requests.isEmpty && reconnect.isEmpty {
                Text("No issues").foregroundStyle(.secondary)
            }
            Button("Open AI Usage") { AppDelegate.shared?.showSideDeck(.aiMissionControl) }
        }
    }
}
