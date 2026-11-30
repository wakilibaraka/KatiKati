import SwiftUI

// Compact usage and activity overview for the Notch, Island and dock popover.

struct NotchAIPageView: View {
    @ObservedObject private var agentService = AgentUsageService.shared
    @ObservedObject private var accounts = AIUsageAccounts.shared
    @AppStorage(AgentBudgetPreset.key) private var budgetPresetRaw = AgentBudgetPreset.off.rawValue
    @State private var showingReceipt = false
    @State private var showingLoadout = false

    private var budgetPreset: AgentBudgetPreset {
        AgentBudgetPreset(rawValue: budgetPresetRaw) ?? .off
    }

    var body: some View {
        let snapshot = agentService.snapshot
        TimelineView(.everyMinute) { context in
            let ranked = accounts.accounts(local: snapshot, at: context.date).filter { $0.headline != nil }
            HStack(spacing: NotchDesignSpec.cardSpacing) {
                quotaCard(ranked.first)
                activityCard(snapshot, secondary: ranked.dropFirst().first)
            }
        }
        .foregroundStyle(.white)
        .onAppear { agentService.startMonitoring() }
    }

    private func quotaCard(_ account: AIQuotaAccount?) -> some View {
        let quota = account?.headline
        return HStack(spacing: 10) {
            AIUsageRing(fraction: quota?.fraction, symbol: account?.symbol ?? "sparkles")
                .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(account?.provider ?? String(localized: "Usage limits"))
                    .font(.system(size: 13, weight: .semibold))
                if let account, let quota {
                    Text(account.label).foregroundStyle(AIUsagePalette.secondary)
                    Text(quota.title)
                    AIQuotaText.reset(quota).foregroundStyle(AIUsagePalette.secondary)
                } else {
                    Text("Quota unavailable").foregroundStyle(AIUsagePalette.secondary)
                }
            }
            .font(.caption)
            .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(AIQuotaText.left(quota?.fraction)))
    }

    private func activityCard(_ snapshot: AgentUsageSnapshot, secondary: AIQuotaAccount?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                let active = snapshot.activeTurn?.isActive == true
                Image(systemName: active ? "circle.fill" : "sparkles")
                    .font(.system(size: active ? 6 : 10, weight: .semibold))
                    .foregroundStyle(active ? Color.green : AIUsagePalette.coral)
                Text(active ? (snapshot.activeTurn?.model ?? String(localized: "Active"))
                     : (snapshot.lastMeasuredModel ?? String(localized: "Idle")))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                controls(snapshot)
            }

            if showingLoadout {
                loadoutDrawer
            } else {
                if snapshot.providerToday.isEmpty {
                    Text("No usage recorded today").foregroundStyle(AIUsagePalette.secondary)
                } else {
                    Text(String(localized: "Tokens today") + " · " + snapshot.formattedTodayTokens).monospacedDigit()
                    Text(String(localized: "Local spend") + " · " + snapshot.formattedTodayCost).monospacedDigit()
                }
                if let secondary, let fraction = secondary.headline?.fraction {
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(secondary.provider).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(AIQuotaText.left(fraction)).monospacedDigit()
                            }
                            AIUsageMeter(fraction: fraction)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Color.clear.frame(height: 0)
                    }
                } else if let budget = budgetPreset.usedFraction(todayCost: snapshot.todayCost) {
                    AIUsageMeter(fraction: budget)
                        .accessibilityHidden(false)
                        .accessibilityLabel(Text("Daily budget"))
                        .accessibilityValue(Text(budget.formatted(.percent)))
                }
            }
        }
        .font(.caption)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func controls(_ snapshot: AgentUsageSnapshot) -> some View {
        Menu {
            Button("Open AI Usage") { AppDelegate.shared?.showSideDeck(.aiMissionControl) }
            Button { showingLoadout.toggle() } label: {
                showingLoadout ? Text("Show spend") : Text("Show loadout")
            }
            Button {
                budgetPresetRaw = budgetPreset.next.rawValue
            } label: {
                Text(String(localized: "Daily budget") + " · " + budgetPreset.badgeTitle)
            }
            Button("View receipt") { showingReceipt = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text("AI actions"))
        .popover(isPresented: $showingReceipt) {
            AIReceiptPopoverView(receipt: AIStatsReceiptCalculator.calculate(
                tokens: snapshot.todayTokens, costUSD: snapshot.todayCost, activeDuration: snapshot.activeDuration,
                linesAdded: snapshot.linesAdded, linesDeleted: snapshot.linesDeleted, streakDays: snapshot.streakDays
            ))
        }
    }

    private var loadoutDrawer: some View {
        let overhead = LoadoutConfigCodec.contextOverhead(items: agentService.loadoutItems)
        let currentIdx = LoadoutProfile.allCases.firstIndex(of: agentService.activeProfile) ?? 0
        let nextIdx = (currentIdx + 1) % LoadoutProfile.allCases.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: String(format: "~%.1fk ctx (%.1f%%)", Double(overhead.totalTokens) / 1000.0, overhead.percent))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(overhead.isBloated ? .orange : .cyan)
                Spacer()
                Button { agentService.applyLoadoutProfile(LoadoutProfile.allCases[nextIdx]) } label: {
                    Text(verbatim: agentService.activeProfile.title)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            if agentService.loadoutItems.isEmpty {
                Text(verbatim: "No MCP servers or skills discovered")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(agentService.loadoutItems) { item in
                            Button { agentService.toggleLoadoutItem(item) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.provider.symbol).font(.system(size: 9)).foregroundStyle(.cyan)
                                    Text(verbatim: item.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    Text(verbatim: "~\(item.estimatedTokens)t").font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
                                    Circle().fill(item.isEnabled ? Color.green : Color.white.opacity(0.2)).frame(width: 7, height: 7)
                                }
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

}

// MARK: - AI Stats Receipt & Breather Rings (Slice 2.6)

struct AIReceiptPopoverView: View {
    let receipt: AIStatsReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: "AI Usage Receipt")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                Text(verbatim: receipt.formattedCost)
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(.green)
            }
            Divider()
            ForEach(receipt.items) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: item.title)
                            .font(.system(size: 10, weight: .medium))
                        if let sub = item.subtitle {
                            Text(verbatim: sub)
                                .font(.system(size: 8))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(verbatim: item.value)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .padding(.vertical, 1)
            }
        }
        .padding(10)
        .frame(width: 220)
    }
}
