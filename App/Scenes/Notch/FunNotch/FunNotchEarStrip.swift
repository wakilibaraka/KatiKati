import SwiftUI

// FunNotch preset — the closed notch, wearing up to thirteen widgets either side
// of the camera cutout (`Sources/Views/NotchWidgets.swift` in `JoshuaT1105/FunNotch`,
// GPL-3.0; see NOTICE),
// plus the track "sneak peek" that announces a change and then gets out of the way.
//
// The fitting uses `NotchLayoutSpec.earZones` — KatiKati already knew where the
// ears are; this is the first surface to draw in them.

enum FunNotchEarPreferences {
    static let enabledKey = "com.katikati.funnotch.ear.enabled"
    static let sidesKey = "com.katikati.funnotch.ear.sides"
    static let peekKey = "com.katikati.funnotch.ear.peek"

    /// Empty means the standard strip. Explicit configurations may include the clock.
    static func enabled(from raw: String) -> Set<FunNotchEarWidget> {
        guard !raw.isEmpty else { return FunNotchEarPlanner.allEnabled.subtracting([.clock]) }
        return Set(raw.split(separator: ",").compactMap { FunNotchEarWidget(rawValue: String($0)) })
    }

    static func sides(from raw: String) -> [FunNotchEarWidget: FunNotchEarSide] {
        var out: [FunNotchEarWidget: FunNotchEarSide] = [:]
        for pair in raw.split(separator: ",") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2,
                  let widget = FunNotchEarWidget(rawValue: String(parts[0])),
                  let side = FunNotchEarSide(rawValue: String(parts[1])) else { continue }
            out[widget] = side
        }
        return out
    }
}

struct FunNotchClosedView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var feed: LiveActivityFeed
    let metrics: NotchMetrics
    var plate: ResolvedNotchSurface? = nil

    @ObservedObject private var telemetry = DockTelemetryFeed.shared
    @ObservedObject private var calendar = ProductivityServices.shared.calendar
    @ObservedObject private var weather = WeatherService.shared
    @ObservedObject private var focus = ProductivityServices.shared.focus

    @AppStorage(FunNotchEarPreferences.enabledKey) private var enabledRaw = ""
    @AppStorage(FunNotchEarPreferences.sidesKey) private var sidesRaw = ""
    @AppStorage(FunNotchEarPreferences.peekKey) private var peekEnabled = true

    @State private var peekTitle: String?
    @State private var peekTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// HC-2b: the closed notch's smart home pill, off unless the owner asks for it. Reading the store is
    /// not holding it: no timer runs while the notch is closed.
    @ObservedObject private var smartHome = SmartHomeStore.shared
    // NR-3b: observe the wing-claim sources so activity claims refresh on their events.
    @ObservedObject private var restFeed = NotchRestFeed.shared
    @ObservedObject private var agents = AgentUsageService.shared
    @ObservedObject private var approvals = ClaudeApprovalService.shared
    @ObservedObject private var downloads = DownloadManagerService.shared
    @ObservedObject private var timer = ProductivityServices.shared.timer
    @AppStorage(SmartHomePillPreferences.enabledKey) private var showsClosedSmartHomePill = false
    @AppStorage(SmartHomePillPreferences.actionKey) private var closedPillActionRaw = SmartHomeClosedPillAction.togglePrimaryLight.rawValue
    @AppStorage(NotchWingPreferences.leftAnchorKey) private var leftAnchorRaw = NotchRestSlot.storage.rawValue
    @AppStorage(NotchWingPreferences.rightAnchorKey) private var rightAnchorRaw = NotchRestSlot.battery.rawValue
    @AppStorage(NotchWingPreferences.coexistenceKey) private var coexistence = true

    /// The width the panel actually gives us: the controller widens the closed
    /// capsule for this preset (`NotchGeometry.funNotchClosedSize`), so `model`'s
    /// size — not the hardware cutout's — is what the strip can draw in.
    private var closedWidth: CGFloat {
        max(metrics.closedSize.width, model.closedSize.width)
    }

    private var earWidth: CGFloat {
        let cutout = metrics.hardwareCutoutWidth
        guard metrics.hasHardwareNotch, cutout > 0 else {
            return max(0, (closedWidth - 24) / 2)
        }
        return max(0, (closedWidth - cutout) / 2)
    }

    private var plan: FunNotchEarPlan {
        FunNotchEarPlanner.plan(enabled: FunNotchEarPreferences.enabled(from: enabledRaw),
                                sides: FunNotchEarPreferences.sides(from: sidesRaw),
                                leadingBudget: max(0, earWidth - 6),
                                trailingBudget: max(0, earWidth - 6))
    }

    private var closedHeight: CGFloat {
        min(FunNotchEarPolicy.maxClosedHeight, metrics.closedSize.height)
    }

    private var closedPillAction: SmartHomeClosedPillAction {
        SmartHomeClosedPillAction(rawValue: closedPillActionRaw) ?? .togglePrimaryLight
    }

    /// NR-3b: same geometry and claim set as the controller's FunNotch hover/click routing.
    private var wingGeometry: NotchWingGeometry {
        NotchWingGeometry.capsule(width: closedWidth, metrics: metrics)
    }

    private var restPlan: NotchRestPlan {
        var claims = restFeed.anchorClaims + NotchRestClaims.current()
        if !showsClosedSmartHomePill {
            claims.removeAll { $0.slot == .smartHome }
        }
        let preferences = NotchWingPreferences(
            leftAnchor: NotchRestSlot(rawValue: leftAnchorRaw) ?? .storage,
            rightAnchor: NotchRestSlot(rawValue: rightAnchorRaw) ?? .battery,
            allowsCoexistence: coexistence
        )
        return NotchRestArbitrator.resolve(claims: claims, geometry: wingGeometry, preferences: preferences)
    }

    /// An activity claim takes a wing; when none does, the FunNotch ear widgets keep the strip.
    private var hasActivityWings: Bool {
        let plan = restPlan
        return !plan.left.isDefaultAnchor || !plan.right.isDefaultAnchor || plan.overflowCount > 0
    }

    var body: some View {
        ZStack {
            let shape = NotchContinuousMaskShape(
                topCornerRadius: NotchDesignSpec.closedCornerRadii.topFlaring,
                bottomCornerRadius: NotchDesignSpec.closedCornerRadii.bottomSquircle,
                flaringTopEars: metrics.hasHardwareNotch
            )
            if let plate {
                shape.themedPlate(plate)
            } else {
                shape.fill(FunNotchTheme.matteBlack)
            }

            if hasActivityWings {
                activityWingStrip
            } else {
                strip
            }
        }
        .frame(width: closedWidth, height: closedHeight)
        .onAppear {
            telemetry.retain()
            restFeed.retain()
            restFeed.refreshStorage()
        }
        .onDisappear {
            restFeed.refreshStorage()
            restFeed.release()
            telemetry.release()
        }
        .onChange(of: feed.nowPlayingState.title) { _, title in
            peek(title)
        }
    }

    /// Contents left and right of the cutout; the cutout itself stays empty.
    private var strip: some View {
        HStack(spacing: 0) {
            earRow(plan.leading, alignment: .leading)
                .frame(width: earWidth, alignment: .leading)
            if metrics.hasHardwareNotch {
                Color.clear
                    .frame(width: metrics.hardwareCutoutWidth > 0 ? metrics.hardwareCutoutWidth : metrics.closedSize.width)
                    .accessibilityHidden(true)
            }
            earRow(plan.trailing, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        // The closed shape's flaring ears inset the body by 8 pt a side.
        .padding(.horizontal, 10)
    }

    /// NR-3b: arbitrated Left/Right wings; the Smart Home claim is a native Button (SH-4).
    private var activityWingStrip: some View {
        let plan = restPlan
        let padding = NotchWingMetrics.horizontalPadding
        let centerGap = max(0, closedWidth - padding * 2 - plan.wingBudget * 2)
        return HStack(spacing: 0) {
            funWing(plan.left, wing: .left)
                .frame(width: plan.wingBudget, height: closedHeight, alignment: .leading)
            Color.clear
                .frame(width: centerGap, height: closedHeight)
                .contentShape(Rectangle())
                .onTapGesture { model.openRestZone(.center) }
            funWing(plan.right, wing: .right)
                .frame(width: plan.wingBudget, height: closedHeight, alignment: .trailing)
        }
        .padding(.horizontal, padding)
        .frame(width: closedWidth, height: closedHeight)
    }

    @ViewBuilder
    private func funWing(_ wingPlan: NotchWingPlan, wing: NotchWing) -> some View {
        let highlighted = model.restHighlightedWing == wing
        let showsPeek = peekTitle != nil && wingPlan.slot == .music && wingPlan.presentation != nil
        HStack(spacing: NotchWingMetrics.iconSpacing) {
            if wingPlan.slot == .smartHome, showsClosedSmartHomePill, wingPlan.presentation != nil {
                // SH-4: native SwiftUI Button hit-testing; cancel the controller's pending hover
                // dwell first so one click can never run the configured action a second time.
                Button {
                    model.cancelRestingHover()
                    triggerClosedPill(closedPillAction)
                } label: {
                    SmartHomeStatusPill(
                        devices: smartHome.devices,
                        presentation: wingPlan.presentation,
                        tint: wingTint(for: wingPlan),
                        actionHint: pillActionHint(closedPillAction)
                    )
                    .frame(maxWidth: .infinity, alignment: wing == .left ? .leading : .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("FunNotchSmartHomePill")
            } else {
                wingLabel(wingPlan, showsPeek: showsPeek)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard wingPlan.presentation != nil || wingPlan.shownOverflowBadge > 0 else { return }
                        model.openRestZone(wing == .left ? .left : .right)
                    }
            }
            if wingPlan.shownOverflowBadge > 0 {
                Text(verbatim: "+\(wingPlan.shownOverflowBadge)")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
        }
        .padding(.horizontal, 4)
        .foregroundStyle(wingTint(for: wingPlan))
        .frame(maxHeight: .infinity)
        .background(Capsule().fill(Color.white.opacity(highlighted ? 0.14 : 0)))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: highlighted)
        .accessibilityElement(children: .combine)
    }

    /// NR-3b: track peek is wing-local inside the music wing, never a full-strip swap.
    @ViewBuilder
    private func wingLabel(_ wingPlan: NotchWingPlan, showsPeek: Bool) -> some View {
        if showsPeek, let title = peekTitle {
            Image(systemName: "music.note")
                .font(.system(size: 11, weight: .semibold))
            Text(verbatim: title)
                .font(.system(size: NotchWingMetrics.fontSize, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        } else if let presentation = wingPlan.presentation {
            Image(systemName: presentation.symbol)
                .font(.system(size: 11, weight: .semibold))
            if let text = presentation.text {
                Text(verbatim: text)
                    .font(.system(size: NotchWingMetrics.fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
            }
        }
    }

    private func wingTint(for wingPlan: NotchWingPlan) -> Color {
        switch wingPlan.slot {
        case .storage:
            guard let free = restFeed.freeBytes else { return .white }
            switch NotchRestAnchors.storageLevel(freeBytes: free, totalBytes: restFeed.totalBytes) {
            case .critical: return .red
            case .warning: return .orange
            case .normal: return .white
            }
        case .battery:
            if restFeed.battery.isCharging { return .green }
            if let level = restFeed.battery.level, level <= NotchBehavior.lowBatteryThreshold() { return .red }
            return .white
        default:
            return .white
        }
    }

    private func earRow(_ widgets: [FunNotchEarWidget], alignment: Alignment) -> some View {
        HStack(spacing: FunNotchEarPlanner.spacing) {
            ForEach(widgets) { widget in
                earWidget(widget)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    @ViewBuilder
    private func earWidget(_ widget: FunNotchEarWidget) -> some View {
        switch widget {
        case .clock, .date:
            TimelineView(.everyMinute) { timeline in
                let text = widget == .clock
                    ? timeline.date.formatted(date: .omitted, time: .shortened)
                    : timeline.date.formatted(.dateTime.weekday(.abbreviated).day())
                earText(text, width: widget.minimumWidth)
            }
        case .battery:
            HStack(spacing: 2) {
                Image(systemName: batterySymbol)
                    .font(.system(size: 9, weight: .semibold))
                if let fraction = telemetry.state.batteryFraction {
                    Text(verbatim: "\(Int((fraction * 100).rounded()))")
                        .font(FunNotchTheme.mono(9, weight: .semibold))
                }
            }
            .foregroundStyle(telemetry.state.batteryCharging ? Color.green : .white.opacity(0.85))
        case .cpu:
            earText(String(format: "%.0f%%", telemetry.state.cpuUsage * 100), width: widget.minimumWidth)
        case .memory:
            earText(String(format: "%.0f%%", telemetry.state.memoryFraction * 100), width: widget.minimumWidth)
        case .disk:
            earText(String(format: "%.0f%%", telemetry.state.diskUsedFraction * 100), width: widget.minimumWidth)
        case .weather:
            if weather.currentState.hasData {
                HStack(spacing: 2) {
                    Image(systemName: weather.currentState.glyphName).font(.system(size: 9, weight: .semibold))
                    Text(verbatim: String(format: "%.0f°", weather.currentState.temperatureCelsius))
                        .font(FunNotchTheme.mono(9, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
            }
        case .nextEvent:
            if let next = calendar.upcoming.first {
                earText(next.start.formatted(date: .omitted, time: .shortened), width: widget.minimumWidth)
            }
        case .nowPlaying:
            if let title = feed.nowPlayingState.title, !title.isEmpty {
                Image(systemName: "music.note")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .focusTimer:
            if focus.model.isRunning {
                earText(FunNotchDialSession.clockLabel(seconds: focus.model.remaining), width: widget.minimumWidth)
            }
        case .shelfCount:
            if let count = model.shelfStore?.items.count, count > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "tray.full").font(.system(size: 9, weight: .semibold))
                    Text(verbatim: "\(count)").font(FunNotchTheme.mono(9, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
            }
        case .moonPhase:
            Image(systemName: FunNotchMoon.symbolName(forPhase: FunNotchMoon.phaseFraction(at: Date())))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
        case .wifi:
            EmptyView()
        }
    }

    private var batterySymbol: String {
        guard let fraction = telemetry.state.batteryFraction else { return "battery.0" }
        if telemetry.state.batteryCharging { return "battery.100.bolt" }
        switch fraction {
        case ..<0.13: return "battery.0"
        case ..<0.38: return "battery.25"
        case ..<0.63: return "battery.50"
        case ..<0.88: return "battery.75"
        default: return "battery.100"
        }
    }

    private func earText(_ text: String, width: CGFloat) -> some View {
        Text(verbatim: text)
            .font(FunNotchTheme.mono(9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: width, alignment: .center)
    }

    private func peek(_ title: String?) {
        guard peekEnabled, let title, !title.isEmpty else { return }
        peekTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { peekTitle = title }
        peekTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { peekTitle = nil }
        }
    }

    private func pillActionHint(_ action: SmartHomeClosedPillAction) -> String {
        switch action {
        case .togglePrimaryLight: return String(localized: "Toggle Primary Light")
        case .runCozyScene: return String(localized: "Run Cozy Scene")
        case .allOff: return String(localized: "All Off")
        case .openHomePage: return String(localized: "Open Home Page")
        }
    }

    private func triggerClosedPill(_ action: SmartHomeClosedPillAction) {
        Task { @MainActor in
            await smartHome.performClosedPillAction(action) {
                AppDelegate.shared?.openNotchPage(.smartHome)
            }
        }
    }
}
