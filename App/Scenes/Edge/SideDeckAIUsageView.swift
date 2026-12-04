import SwiftUI
import UsageLimitsKit

enum AIUsagePalette {
    static let ground = Color(white: 0.035)
    static let card = Color(white: 0.075)
    static let track = Color(white: 0.20)
    static let coral = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let exhausted = Color(red: 0.96, green: 0.48, blue: 0.44)
    static let secondary = Color(white: 0.70)
}

struct AIUsageRing: View {
    let fraction: Double?
    let symbol: String
    var compact = false

    var body: some View {
        let line: CGFloat = compact ? 2 : 5
        ZStack {
            Circle().strokeBorder(AIUsagePalette.track, lineWidth: line)
            if let fraction, fraction > 0 {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(AIUsagePalette.coral, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(line / 2)
            }
            VStack(spacing: compact ? 1 : 4) {
                Image(systemName: symbol).font(.system(size: compact ? 8 : 15, weight: .semibold))
                if !compact || fraction != nil {
                    Text(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–")
                        .font(.system(size: compact ? 7 : 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(fraction == 0 ? AIUsagePalette.exhausted : Color.white)
                }
            }
        }
        .foregroundStyle(.white)
        .accessibilityHidden(true)
    }
}

struct AIUsageMeter: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(AIUsagePalette.track)
                .overlay(alignment: .leading) {
                    Capsule().fill(AIUsagePalette.coral)
                        .frame(width: proxy.size.width * min(max(0, fraction), 1))
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

struct AIUsageEdgeTile: View {
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var accounts = AIUsageAccounts.shared
    let size: CGFloat

    var body: some View {
        let account = accounts.accounts(local: usage.snapshot).first { $0.headline != nil }
        let summary = AIQuotaText.summary(account)
        return VStack(spacing: 3) {
            AIUsageRing(fraction: account?.headline?.fraction, symbol: account?.symbol ?? "sparkles", compact: true)
                .frame(width: size, height: size)
            Text(account?.provider ?? String(localized: "AI Usage"))
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
        }
            .foregroundStyle(.white)
            .frame(width: max(52, size * 1.85), height: max(42, size * 1.55))
            .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("AI Usage"))
            .accessibilityValue(Text(verbatim: summary))
            .help(Text(verbatim: summary))
            .onAppear { usage.startMonitoring() }
    }
}

enum AIQuotaText {
    static func left(_ fraction: Double?) -> String {
        if let fraction {
            let number = fraction.formatted(.percent.precision(.fractionLength(0)))
            return String.localizedStringWithFormat(String(localized: "%@ left"), number)
        }
        return String(localized: "Quota unavailable")
    }

    static func summary(_ account: AIQuotaAccount?) -> String {
        guard let account else { return left(nil) }
        return account.provider + " · " + left(account.headline?.fraction)
    }

    static func reset(_ quota: AIQuota) -> Text {
        guard let date = quota.reset else { return Text("Reset time unavailable") }
        let formatted = date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        let format = quota.estimated ? String(localized: "Estimated reset %@") : String(localized: "Resets %@")
        return Text(String.localizedStringWithFormat(format, formatted))
    }

    static func updated(_ date: Date) -> String {
        String.localizedStringWithFormat(String(localized: "Updated %@"), date.formatted(.relative(presentation: .named)))
    }
}

struct SideDeckAIMissionControlView: View {
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var accounts = AIUsageAccounts.shared
    @State private var selectedID: String?
    @State private var managingAccounts = false
    @State private var startWithCredit = false
    let query: String
    let textScale: WidgetTextScale
    let onAccountSheetChange: (Bool) -> Void

    @Environment(\.sideDeckStyle) private var deckStyle
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide

    var body: some View {
        Group {
            if deckStyle == .graphite {
                TimelineView(.everyMinute) { context in
                    graphitePage(now: context.date)
                }
            } else {
                GeometryReader { geometry in
                    VStack(alignment: .leading, spacing: 10) {
                        header
                        TimelineView(.everyMinute) { context in
                            let all = accounts.accounts(local: usage.snapshot, at: context.date)
                            let shown = all.filter(matches)
                            ScrollViewReader { scroll in
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 14) {
                                        if let selected = shown.first(where: { $0.id == selectedID }) {
                                            details(selected).id("quota-details")
                                        }
                                        quotaCards(shown, width: geometry.size.width - 22)
                                        resets(shown, now: context.date)
                                        creditBalances(now: context.date)
                                        if query.isEmpty { localActivity }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 10)
                                }
                                .onChange(of: selectedID) { _, selection in
                                    if selection != nil { scroll.scrollTo("quota-details", anchor: .top) }
                                }
                            }
                        }
                    }
                    .padding(.top, 10)
                }
            }
        }
        .font(.system(size: textScale.scaled(12)))
        .foregroundStyle(.white)
        .background(deckStyle == .graphite ? Color.clear : AIUsagePalette.ground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $managingAccounts) {
            AIUsageAccountSheet(accounts: accounts, startWithCredit: startWithCredit)
        }
        .onChange(of: managingAccounts) { _, visible in onAccountSheetChange(visible) }
        .onDisappear { onAccountSheetChange(false) }
        .task {
            usage.startMonitoring()
            await accounts.refresh(automatic: true)
        }
    }

    private func graphitePage(now: Date) -> some View {
        let shown = accounts.accounts(local: usage.snapshot, at: now).filter(matches)
        let selected = shown.first { $0.id == selectedID } ?? shown.first
        let upcoming = Array(AIQuotaReset.upcoming(shown, now: now).prefix(3))
        return SideDeckPageSkeleton(wide: graphiteWide, hero: {
            SideDeckGraphiteHero(tab: .aiMissionControl,
                value: selected?.headline?.fraction != nil
                    ? Text(AIQuotaText.left(selected?.headline?.fraction)) : Text("Quota unavailable"),
                detail: selected.map { Text(verbatim: $0.provider + " · " + $0.label) })
        }, strip: {
            SideDeckPageStrip {
                if upcoming.isEmpty {
                    SideDeckStripCell(label: Text("Upcoming Resets"), value: Text("No known upcoming resets"), showsRule: false)
                }
                ForEach(Array(upcoming.enumerated()), id: \.offset) { index, reset in
                    SideDeckStripCell(label: Text(verbatim: reset.account.provider),
                                      value: Text(reset.date, format: .dateTime.weekday().hour().minute()), showsRule: index > 0)
                }
            }
        }, main: {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let detail = shown.first(where: { $0.id == selectedID }) { details(detail) }
                        quotaCards(shown, width: geometry.size.width - 24)
                        resets(shown, now: now)
                    }.padding(12)
                }
            }.sideDeckGraphiteWorkspace()
        }, cards: [AnyView(header.padding(.vertical, 14)),
                   AnyView(creditBalances(now: now).padding(14)), AnyView(localActivity.padding(14))])
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Usage").font(.system(size: textScale.scaled(19), weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if accounts.refreshFailed {
                    Text("Refresh unavailable").font(.caption).foregroundStyle(AIUsagePalette.secondary)
                }
            }
            Spacer(minLength: 4)
            if accounts.refreshing { ProgressView().controlSize(.small) }
            Button {
                usage.refreshAsync()
                Task { await accounts.refresh(automatic: false) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
            .disabled(accounts.refreshing)
            .help(Text("Refresh"))
            Button {
                startWithCredit = false
                managingAccounts = true
            } label: {
                Label("Manage accounts", systemImage: "person.crop.circle.badge.plus").labelStyle(.iconOnly)
            }
            .help(Text("Manage accounts"))
        }
        .padding(.horizontal, 12)
    }

    private func matches(_ account: AIQuotaAccount) -> Bool {
        query.isEmpty || ([account.provider, account.label] + account.windows.map(\.title))
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private func quotaCards(_ rows: [AIQuotaAccount], width: CGFloat) -> some View {
        if rows.isEmpty {
            (query.isEmpty ? Text("Quota unavailable") : Text("No matching usage"))
                .foregroundStyle(AIUsagePalette.secondary)
                .padding(10)
        } else {
            let count = width >= (textScale == .large ? 350 : 268) ? 2 : 1
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 8) {
                ForEach(rows) { account in
                    let selected = selectedID == account.id
                    Button {
                        selectedID = selected ? nil : account.id
                    } label: {
                        VStack(spacing: 4) {
                            AIUsageRing(fraction: account.headline?.fraction, symbol: account.symbol)
                                .frame(width: 58, height: 58)
                            Text(account.provider).fontWeight(.semibold)
                            Text(account.label).foregroundStyle(AIUsagePalette.secondary)
                            accountCaption(account)
                                .font(.caption)
                                .foregroundStyle(AIUsagePalette.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(AIUsagePalette.coral, lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(Text(AIQuotaText.left(account.headline?.fraction)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func accountCaption(_ account: AIQuotaAccount) -> Text {
        if account.needsReconnect { return Text("Reconnect required") }
        if let quota = account.headline { return AIQuotaText.reset(quota) }
        return account.windows.isEmpty ? Text("Quota unavailable") : Text("Waiting for fresh usage")
    }

    private func details(_ account: AIQuotaAccount) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(account.provider).fontWeight(.semibold)
                Spacer()
                Button {
                    selectedID = nil
                } label: {
                    Label("Close", systemImage: "xmark.circle").labelStyle(.iconOnly)
                }
                .buttonStyle(.plain)
            }
            ForEach(account.windows) { quota in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(quota.title)
                        Spacer()
                        Text(AIQuotaText.left(quota.fraction)).monospacedDigit()
                    }
                    if let fraction = quota.fraction { AIUsageMeter(fraction: fraction) }
                    HStack {
                        AIQuotaText.reset(quota)
                        if !quota.current { Text("Stale reading") }
                    }
                    .font(.caption).foregroundStyle(AIUsagePalette.secondary)
                }
            }
            if let observed = account.observedAt {
                Text(AIQuotaText.updated(observed))
                    .font(.caption).foregroundStyle(AIUsagePalette.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func resets(_ rows: [AIQuotaAccount], now: Date) -> some View {
        let calendar = Calendar.current
        let resets = AIQuotaReset.upcoming(rows, now: now)
        let groups = Dictionary(grouping: resets) { calendar.startOfDay(for: $0.date) }
        if query.isEmpty || !resets.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Upcoming Resets").font(.headline).accessibilityAddTraits(.isHeader)
                if resets.isEmpty {
                    Text("No known upcoming resets").foregroundStyle(AIUsagePalette.secondary)
                }
                ForEach(groups.keys.sorted(), id: \.self) { day in
                    Text(day, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .foregroundStyle(AIUsagePalette.secondary)
                    VStack(spacing: 8) {
                        ForEach(groups[day, default: []]) { reset in
                            resetRow(reset)
                        }
                    }
                    .padding(8)
                    .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func resetRow(_ reset: AIQuotaReset) -> some View {
        HStack(spacing: 8) {
            Text(reset.date, format: .dateTime.hour().minute()).monospacedDigit()
            Image(systemName: reset.account.symbol).foregroundStyle(AIUsagePalette.coral)
            VStack(alignment: .leading) {
                Text(reset.account.provider)
                Text(reset.quota.title + " · " + reset.account.label)
                    .foregroundStyle(AIUsagePalette.secondary)
            }
            Spacer(minLength: 0)
            if reset.quota.estimated { Text("Estimated").font(.caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func creditBalances(now: Date) -> some View {
        let credits = accounts.credits.filter {
            query.isEmpty || $0.account.label.localizedCaseInsensitiveContains(query)
                || $0.account.provider.displayName.localizedCaseInsensitiveContains(query)
        }
        if query.isEmpty || !credits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Credits").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Button("Add credit balance") {
                        startWithCredit = true
                        managingAccounts = true
                    }
                }
                ForEach(credits) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.account.label).fontWeight(.semibold)
                        if let snapshot = entry.snapshot {
                            Text(entry.account.provider.displayName + " · " + AIQuotaText.updated(snapshot.fetchedAt))
                                .font(.caption).foregroundStyle(AIUsagePalette.secondary)
                            if snapshot.status != .ok || now.timeIntervalSince(snapshot.fetchedAt) >= Severity.staleAfter {
                                Text("Stale reading").foregroundStyle(AIUsagePalette.secondary)
                            }
                            ForEach(Array(snapshot.balances.enumerated()), id: \.offset) { _, balance in
                                if let label = balance.label { Text(label).foregroundStyle(AIUsagePalette.secondary) }
                                if balance.unlimited {
                                    Text("Unlimited")
                                } else {
                                    Text(balance.amount, format: .currency(code: balance.currency))
                                        .font(.headline.monospacedDigit())
                                    if let percent = balance.remainingPercent { AIUsageMeter(fraction: percent / 100) }
                                    if balance.amount <= entry.account.lowThreshold(for: balance.currency) {
                                        Text("Low balance").foregroundStyle(AIUsagePalette.coral)
                                    }
                                }
                            }
                            if snapshot.balances.isEmpty { Text("Balance unavailable") }
                        } else {
                            Text("Balance unavailable").foregroundStyle(AIUsagePalette.secondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var localActivity: some View {
        let snapshot = usage.snapshot
        return VStack(alignment: .leading, spacing: 5) {
            Text("Local Activity").font(.headline).accessibilityAddTraits(.isHeader)
            if snapshot.providerToday.isEmpty {
                Text("No usage recorded today").foregroundStyle(AIUsagePalette.secondary)
            } else {
                Text(String(localized: "Tokens today") + " · " + snapshot.formattedTodayTokens).monospacedDigit()
                Text(String(localized: "Local spend") + " · " + snapshot.formattedTodayCost).monospacedDigit()
                if !snapshot.costBasisLine.isEmpty {
                    Text(snapshot.costBasisLine).font(.caption).foregroundStyle(AIUsagePalette.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
