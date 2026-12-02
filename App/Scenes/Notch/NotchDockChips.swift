import SwiftUI

/// Compact idle data for the legacy notch dashboard.
struct NotchDockChips: View {
    let metrics: NotchMetrics
    var compact = false
    @StateObject private var power = SystemStatusService()
    @ObservedObject private var telemetry = DockTelemetryFeed.shared
    @AppStorage(NotchRestContent.defaultsKey) private var rest = NotchRestContent.initial.rawValue

    var body: some View {
        let pair = NotchRestContent.resolved(raw: rest)
        HStack(spacing: compact ? 10 : 0) {
            if let left = pair.left {
                earView(left)
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: compact ? nil : NotchGeometry.sneakSide - 14, alignment: .leading)
                    .accessibilityElement(children: .combine)
            } else {
                Color.clear.frame(width: 0)
            }
            if !compact { Spacer(minLength: metrics.closedSize.width - 8) }
            if let right = pair.right {
                earView(right)
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: compact ? nil : NotchGeometry.sneakSide - 14, alignment: .trailing)
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(maxHeight: metrics.closedSize.height)
        .background {
            if pair.usesBattery {
                Color.clear.onAppear { power.acquire() }.onDisappear { power.release() }
            }
            if pair.usesTelemetry {
                Color.clear.onAppear { telemetry.retain() }.onDisappear { telemetry.release() }
            }
        }
    }

    @ViewBuilder
    private func earView(_ ear: NotchRestContent.Ear) -> some View {
        switch ear {
        case .time:
            TimelineView(.everyMinute) { ctx in
                Text(verbatim: ctx.date.formatted(date: .omitted, time: .shortened))
            }
        case .date:
            TimelineView(.everyMinute) { ctx in
                Text(verbatim: ctx.date.formatted(.dateTime.weekday(.abbreviated).day()))
            }
        case .batteryIcon, .battery:
            if let level = power.status.battery.level {
                NotchBatteryChip(level: level, battery: power.status.battery, showsPercentage: ear == .battery)
            }
        case .batteryPercent:
            if let level = power.status.battery.level {
                Text(verbatim: "\(level)%")
                    .foregroundStyle(power.status.battery.isCharging ? .green : .white)
            }
        case .drive:
            Image(systemName: "internaldrive")
                .accessibilityLabel(Text("Disk Space"))
        case .freeSpace:
            Text(verbatim: telemetry.state.diskTotalBytes > 0
                 ? ByteCountFormatter.string(fromByteCount: Int64(clamping: telemetry.state.diskFreeBytes), countStyle: .file)
                 : "–")
        case .cpu:
            stat("cpu", label: Text("CPU"), value: telemetry.state.cpuHistory.isEmpty ? nil : telemetry.state.cpuUsage)
        case .memory:
            stat("memorychip", label: Text("Memory"), value: telemetry.state.memoryTotalBytes > 0 ? telemetry.state.memoryFraction : nil)
        }
    }

    private func stat(_ symbol: String, label: Text, value: Double?) -> some View {
        Label {
            Text(verbatim: value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–")
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(.titleAndIcon)
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–"))
    }
}

/// Percentage + a drawn battery (the SF glyphs are too wide for the 50pt slot at "100%"). Colour and bolt
/// animate on plug / unplug; the fill breathes while charging.
struct NotchBatteryChip: View {
    let level: Int
    let battery: BatteryStatus
    var scale: CGFloat = 1
    var showsPercentage: Bool = true
    @State private var pulse = false
    @AppStorage(NotchBehavior.lowBatteryTintKey) private var tintsLow = true
    // 59b: the Notifications page owns the low level; this reads the same value.
    @ObservedObject private var alerts = PowerNotificationCenter.shared

    private var tint: Color {
        if battery.isCharging || (battery.isPluggedIn && level >= 100) { return .green }
        let threshold = alerts.rules.lowThreshold ?? NotchBehavior.defaultLowBatteryThreshold
        return tintsLow && level <= min(NotchBehavior.lowBatteryRange.upperBound, max(NotchBehavior.lowBatteryRange.lowerBound, threshold)) ? .red : .white
    }

    var body: some View {
        HStack(spacing: 3) {
            if showsPercentage {
                Text(verbatim: "\(level)%")
                    .font(.system(size: 10 * scale, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1).fixedSize()
                    .contentTransition(.numericText(value: Double(level)))
            }
            ZStack {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.55), lineWidth: 1)
                    .frame(width: 16 * scale, height: 8 * scale)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(tint)
                            .frame(width: max(2, 12 * scale * CGFloat(level) / 100), height: 4.5 * scale)
                            .padding(.leading, 2)
                            .opacity(battery.isCharging && pulse ? 0.55 : 1)
                    }
                    .overlay(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: 0.5).fill(.white.opacity(0.55))
                            .frame(width: 1.5 * scale, height: 3.5 * scale).offset(x: 2.5 * scale)
                    }
                if battery.isPluggedIn {
                    Image(systemName: "bolt.fill").font(.system(size: 6 * scale, weight: .heavy))
                        .foregroundStyle(.black.opacity(0.75))
                        .shadow(color: .white.opacity(0.9), radius: 0.5)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .padding(.trailing, 2)
        }
        .animation(.spring(response: 0.4, dampingFraction: 1.0), value: battery.isPluggedIn)
        .animation(.easeInOut(duration: 0.4), value: tint)
        .animation(.easeInOut(duration: 0.4), value: level)
        .onAppear { updatePulse() }
        .onChange(of: battery.isCharging) { _, _ in updatePulse() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Battery \(level)%\(battery.isCharging ? ", charging" : battery.isPluggedIn ? ", plugged in" : "")"))
        // 59d: the chip is too small for time and watts; the open header's card carries them, and this
        // one-line tooltip stays for the places that have no room for a card (dock chips, wide bar).
        .help(Text(verbatim: battery.facts.summary ?? ""))
    }

    private func updatePulse() {
        if battery.isCharging {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) { pulse = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { pulse = false }
        }
    }
}

/// 59d — the numbers the 50 pt chip has no room for: macOS's own time estimate, the watts flowing in,
/// thermal pressure, health and cycle count. Read-only and drawn over the open panel's page area (the
/// header's tap toggles it), so it never intercepts a click meant for the page. Everything is optional:
/// a key this Mac does not publish hides its row instead of printing a zero.
struct NotchBatteryDetail: View {
    let level: Int
    let battery: BatteryStatus
    /// Read fresh when the card appears: `battery.facts` only refreshes on a power-source change, so a
    /// card that reused it could still show the time or wattage from the last plug event.
    @State private var fresh: PowerFacts?
    @State private var health: BatteryHealth?

    private var facts: PowerFacts { fresh ?? battery.facts }

    private var timeText: String? {
        guard let duration = PowerFacts.durationText(facts.secondsRemaining) else { return nil }
        return facts.isCharging ? "\(duration) \(String(localized: "to full"))" : "\(duration) \(String(localized: "left"))"
    }

    private var hasRows: Bool {
        timeText != nil || facts.watts != nil || facts.thermal != .nominal
            || health?.healthPercent != nil || health?.cycleCount != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(verbatim: "\(level)%")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                stateLabel
                Spacer(minLength: 6)
                if facts.isLowPowerMode {
                    Text("Low Power Mode")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.yellow)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.yellow.opacity(0.22)))
                }
            }
            if hasRows {
                Divider().overlay(Color.white.opacity(0.12))
                if let time = timeText { row(Text("Time Remaining"), time) }
                if let watts = facts.watts { row(Text("Watts"), String(format: "%.1f W", watts)) }
                if facts.thermal != .nominal { row(Text("Thermal"), facts.thermal.name) }
                if let percent = health?.healthPercent { row(Text("Health"), "\(percent)%") }
                if let cycles = health?.cycleCount { row(Text("Cycles"), "\(cycles)") }
            }
        }
        .padding(12)
        .frame(width: 232, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: NotchLayoutSpec.cardRadius, style: .continuous)
                .fill(Color.black.opacity(0.82))
                .overlay(
                    RoundedRectangle(cornerRadius: NotchLayoutSpec.cardRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
        .onAppear {
            fresh = PowerFactsReader.read(isCharging: battery.isCharging)
            health = BatteryHealthReader.read()
        }
    }

    /// Charging / plugged in / on battery, as three literal `Text`s so the localization checker sees all
    /// three keys (a `String`-returning helper would hide them from it).
    @ViewBuilder private var stateLabel: some View {
        Group {
            if battery.isCharging {
                Text("Charging")
            } else if battery.isPluggedIn {
                Text("Plugged In")
            } else {
                Text("On Battery")
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white.opacity(0.6))
    }

    private func row(_ label: Text, _ value: String) -> some View {
        HStack(spacing: 8) {
            label
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white)
        }
    }
}

/// The right-ear battery while music is the live activity (the ears never go empty of it).
struct NotchLiveBattery: View {
    @StateObject private var power = SystemStatusService()

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.clear
                .onAppear { power.acquire() }
                .onDisappear { power.release() }
            if let level = power.status.battery.level {
                NotchBatteryChip(level: level, battery: power.status.battery)
            }
        }
    }
}

/// Compact Agent Heartbeat wing indicator showing provider icon + pulsing dot when an agent is working or waiting.
struct NotchAgentHeartbeatChip: View {
    @ObservedObject private var agentService = AgentUsageService.shared
    @ObservedObject private var approvals = ClaudeApprovalService.shared

    var body: some View {
        if let pending = approvals.requests.first {
            HStack(spacing: 4) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Image(systemName: pending.provider.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
            }
        } else if let active = agentService.snapshot.activeTurn, active.isActive {
            HStack(spacing: 4) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Image(systemName: active.provider.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.cyan)
            }
        }
    }
}
