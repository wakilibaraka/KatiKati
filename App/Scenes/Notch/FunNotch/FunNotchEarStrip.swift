import AppKit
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
    @AppStorage(SmartHomePillPreferences.enabledKey) private var showsClosedSmartHomePill = false
    @AppStorage(SmartHomePillPreferences.actionKey) private var closedPillActionRaw = SmartHomeClosedPillAction.togglePrimaryLight.rawValue

    /// The width the panel actually gives us: the controller widens the closed
    /// capsule for this preset (`NotchGeometry.funNotchClosedSize`), so `model`'s
    /// size — not the hardware cutout's — is what the strip can draw in.
    private var closedWidth: CGFloat {
        max(metrics.closedSize.width, model.closedSize.width)
    }

    private var earWidth: CGFloat {
        guard metrics.hasHardwareNotch, !metrics.cameraKeepoutBox.isEmpty else {
            return max(0, (closedWidth - 24) / 2)
        }
        return max(0, (closedWidth - metrics.cameraKeepoutBox.width) / 2)
    }

    private var plan: FunNotchEarPlan {
        FunNotchEarPlanner.plan(enabled: FunNotchEarPreferences.enabled(from: enabledRaw),
                                sides: FunNotchEarPreferences.sides(from: sidesRaw),
                                leadingBudget: max(0, earWidth - 6),
                                trailingBudget: max(0, earWidth - 6))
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

            if let peekTitle {
                sneakPeek(peekTitle)
            } else {
                strip
            }

            if showsClosedSmartHomePill {
                let action = SmartHomeClosedPillAction(rawValue: closedPillActionRaw) ?? .togglePrimaryLight
                SmartHomeStatusPill(
                    devices: smartHome.devices,
                    actionHint: pillActionHint(action),
                    onTap: { triggerClosedPill(action) }
                )
                .background(ClosedPillScreenRectReader { rect in
                    SmartHomeClosedPillClickRouter.shared.update(rect: rect) {
                        triggerClosedPill(action)
                    }
                })
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("FunNotchSmartHomePill")
                .onDisappear { SmartHomeClosedPillClickRouter.shared.clear() }
            }
        }
        .frame(width: closedWidth, height: min(FunNotchEarPolicy.maxClosedHeight, metrics.closedSize.height))
        .onAppear { telemetry.retain() }
        .onDisappear { telemetry.release() }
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
                    .frame(width: metrics.cameraKeepoutBox.width)
                    .accessibilityHidden(true)
            }
            earRow(plan.trailing, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        // The closed shape's flaring ears inset the body by 8 pt a side.
        .padding(.horizontal, 10)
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

    /// A track change announces itself in the ears, then leaves.
    private func sneakPeek(_ title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "music.note")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
            Text(verbatim: title)
                .font(FunNotchTheme.label(10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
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

private struct ClosedPillScreenRectReader: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window, nsView.bounds.width > 0, nsView.bounds.height > 0 else {
                onChange(.zero)
                return
            }
            let inWindow = nsView.convert(nsView.bounds, to: nil)
            onChange(window.convertToScreen(inWindow))
        }
    }
}

@MainActor
private final class SmartHomeClosedPillClickRouter {
    static let shared = SmartHomeClosedPillClickRouter()
    private var rect: CGRect = .zero
    private var handler: (() -> Void)?
    private var monitor: Any?

    func update(rect: CGRect, handler: @escaping () -> Void) {
        self.rect = rect
        self.handler = handler
        guard !rect.isEmpty else {
            clear()
            return
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, !self.rect.isEmpty, self.rect.contains(point) else { return }
                self.handler?()
            }
        }
    }

    func clear() {
        rect = .zero
        handler = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
