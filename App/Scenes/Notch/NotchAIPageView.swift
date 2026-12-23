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
            VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                Picker("AI Usage", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { item in
                        item.title.tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 7) {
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
            .padding(compact ? 8 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(.white)
            .notchCard()
        }
        .onAppear { usage.startMonitoring() }
        .onDisappear { usage.stopMonitoring() }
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
                .controlSize(.small)
                .fixedSize()
            }
            if !approvals.requests.isEmpty {
                Button("Pending approvals") { section = .issues }
            }
            let visible = turns.filter { provider == nil || $0.provider == provider }
            if visible.isEmpty {
                VStack(spacing: 5) {
                    Spacer(minLength: 0)
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.32))
                    Text("No recent activity").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 48 : 64, alignment: .center)
            }
            ForEach(visible, id: \.providerScopedID) { turn in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(turn.provider.displayName + " · " + turn.model).lineLimit(1)
                        Spacer(minLength: 4)
                        if turn.isActive {
                            Text(turn.started..<max(turn.started, now), format: .timeDuration)
                                .monospacedDigit()
                        } else if turn.isReady {
                            Text("Ready")
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.22)))
                                .foregroundStyle(.green)
                        } else {
                            Text(turn.lastActivity, style: .relative)
                        }
                    }
                    HStack(spacing: 6) {
                        Text((turn.project as NSString).lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        if let command = turn.resumeCommand {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            } label: {
                                Label("Copy Resume", systemImage: "doc.on.doc").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help(Text(verbatim: command))
                        }
                    }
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
            let upcoming = AIQuotaReset.upcoming(rows, now: now)
            if !upcoming.isEmpty {
                Divider().opacity(0.25)
                Text("Upcoming Resets").fontWeight(.semibold)
                ForEach(upcoming.prefix(4)) { item in
                    HStack {
                        Text(item.account.provider + " · " + item.quota.title).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(now..<max(item.date, now), format: .timeDuration)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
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
