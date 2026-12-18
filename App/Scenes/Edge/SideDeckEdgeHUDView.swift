import AppKit
import SwiftUI

/// SV-7: the deck's edge controls — the stripe the reference hardware shows, rebuilt as glass inside the deck.
///
/// Everything here already exists in the app: `SystemStatusService` writes the output volume and toggles the
/// system mute, `DisplayBrightness` owns the (per-display) brightness and the display's own DDC volume. This
/// view only draws them, so it adds no polling, no second audio path and no floating window: the strip lives
/// in the deck's own column and is only built while that column is on screen.
struct SideDeckEdgeHUD: View {
    @StateObject private var status = SystemStatusService()
    @State private var brightness: Double? = DisplayBrightness.levelForCursorScreen()
    @State private var displayVolume: Double? = DisplayBrightness.volumeForCursorScreen()
    @State private var volumeScroll = ControlCenterScroll.State()
    @Environment(\.sideDeckPageTint) private var pageTint

    private var accent: Color { (pageTint ?? SideDeckAccents.vivid(.downloads)).color }
    private var isMuted: Bool { status.status.volume.isMuted }
    private var badge: SideDeckEdgeControls.Badge {
        SideDeckEdgeControls.badge(systemMuted: isMuted, displayVolume: displayVolume)
    }

    var body: some View {
        VStack(spacing: 10) {
            volumeGauge
            muteButton
            brightnessGauge
            displayVolumeGauge
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(width: SideDeckEdgeControls.stripWidth)
        .background(
            SideDeckRailSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous),
                                tint: pageTint?.color.opacity(0.5))
        )
        // Wheel events on the strip nudge the volume, through the same `ControlCenterScroll` the Control Center
        // row uses — no global monitor, and the catcher claims wheel events only, so the gauges keep their drags.
        .overlay(SideDeckEdgeWheelCatcher(onScroll: nudgeVolume))
        .onAppear {
            status.acquire()
            refreshHardwareLevels()
        }
        .onDisappear { status.release() }
        .accessibilityElement(children: .contain)
    }

    private var volumeGauge: some View {
        SideDeckVerticalGauge(label: Text("Volume"),
                              symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                              level: Double(status.status.volume.level),
                              tint: isMuted ? .red : accent,
                              set: { level in _ = status.setVolume(Float(level)) })
    }

    @ViewBuilder private var brightnessGauge: some View {
        if let brightness {
            SideDeckVerticalGauge(label: Text("Brightness"), symbol: "sun.max.fill", level: brightness,
                                  tint: accent,
                                  set: { level in
                                      self.brightness = level
                                      DisplayBrightness.setOnCursorScreen(level)
                                  })
        }
    }

    @ViewBuilder private var displayVolumeGauge: some View {
        if let displayVolume {
            SideDeckVerticalGauge(label: Text("Display Volume"), symbol: "speaker.wave.3.fill",
                                  level: displayVolume, tint: accent,
                                  set: { level in
                                      self.displayVolume = level
                                      DisplayBrightness.setVolumeOnCursorScreen(level)
                                  })
        }
    }

    private var muteButton: some View {
        VStack(spacing: 3) {
            Button {
                status.toggleMute()
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isMuted ? Color.red : Color.primary.opacity(0.8))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(isMuted ? Text("Muted") : Text("Volume"))
            .accessibilityLabel(Text("Volume"))
            .accessibilityValue(isMuted ? Text("Muted") : Text(verbatim: ""))
            .accessibilityIdentifier("SideDeckEdgeMute")

            if badge != .none {
                Text(badge == .silent ? "Muted" : "Display Volume")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .foregroundStyle(badge == .silent ? Color.red : Color.secondary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 12, height: 34)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The meters are read when the strip appears, never polled: brightness and DDC volume are one read each,
    /// and the volume/mute themselves arrive through the service's existing audio listeners.
    private func refreshHardwareLevels() {
        brightness = DisplayBrightness.levelForCursorScreen()
        displayVolume = DisplayBrightness.volumeForCursorScreen()
    }

    private func nudgeVolume(_ deltaY: CGFloat, _ precise: Bool) {
        let current = status.currentVolumeLevel
        guard let next = ControlCenterScroll.consume(deltaY: deltaY, precise: precise,
                                                     level: current, state: &volumeScroll) else { return }
        _ = status.setVolume(Float(next))
    }
}

/// One vertical gauge in the strip: a capsule whose fill is the level, its glyph, and its percentage.
private struct SideDeckVerticalGauge: View {
    let label: Text
    let symbol: String
    let level: Double
    let tint: Color
    let set: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 4) {
            track
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(verbatim: "\(SideDeckEdgeControls.percent(level))")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var track: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.16 : 0.09))
                Capsule().fill(fill).frame(height: max(6, geo.size.height * SideDeckEdgeControls.fill(level)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let fraction = 1 - Double(drag.location.y / max(geo.size.height, 1))
                set(SideDeckEdgeControls.fill(fraction))
            })
        }
        .frame(height: SideDeckEdgeControls.meterHeight)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: "\(SideDeckEdgeControls.percent(level))"))
        .accessibilityAdjustableAction { direction in
            set(SideDeckEdgeControls.stepped(level, direction: direction == .increment ? 1 : -1))
        }
    }

    private var fill: LinearGradient {
        LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .bottom, endPoint: .top)
    }
}

/// SV-7: the same controls as a card row, for the widths where the vertical strip has no room. The Dashboard
/// carries this row, so the edge controls exist at the deck's default 400 pt and not only when it is expanded.
struct SideDeckEdgeControlsRow: View {
    @StateObject private var status = SystemStatusService()
    @State private var brightness: Double? = DisplayBrightness.levelForCursorScreen()
    @State private var displayVolume: Double? = DisplayBrightness.volumeForCursorScreen()
    @State private var volumeScroll = ControlCenterScroll.State()
    @Environment(\.sideDeckPageTint) private var pageTint
    @Environment(\.sideDeckStyle) private var preset

    private var accent: Color { (pageTint ?? SideDeckAccents.vivid(.dashboard)).color }
    private var isMuted: Bool { status.status.volume.isMuted }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            volumeRow
            brightnessRow
            displayVolumeRow
        }
        .padding(preset == .graphite ? SideDeckGraphite.cardPadding : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sideDeckCard()
        .onAppear {
            status.acquire()
            brightness = DisplayBrightness.levelForCursorScreen()
            displayVolume = DisplayBrightness.volumeForCursorScreen()
        }
        .onDisappear { status.release() }
    }

    @ViewBuilder private var header: some View {
        let controls = AnyView(HStack(spacing: 6) {
                if isMuted {
                    Text("Muted")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.16)))
                }
                Button { status.toggleMute() } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isMuted ? Color.red : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Volume"))
                .accessibilityIdentifier("SideDeckEdgeRowMute")
        })
        if preset == .graphite {
            SideDeckCardHeader(Text("Edge Controls"), symbol: "slider.vertical.3", trailing: controls)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                Text("Edge Controls")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.82))
                Spacer(minLength: 0)
                controls
            }
        }
    }

    private var volumeRow: some View {
        SideDeckHorizontalGauge(label: Text("Volume"), symbol: "speaker.wave.2.fill",
                                level: Double(status.status.volume.level),
                                tint: isMuted ? .red : accent,
                                set: { level in _ = status.setVolume(Float(level)) })
            .overlay(SideDeckEdgeWheelCatcher(onScroll: nudgeVolume))
    }

    @ViewBuilder private var brightnessRow: some View {
        if let brightness {
            SideDeckHorizontalGauge(label: Text("Brightness"), symbol: "sun.max.fill", level: brightness,
                                    tint: accent,
                                    set: { level in
                                        self.brightness = level
                                        DisplayBrightness.setOnCursorScreen(level)
                                    })
        }
    }

    @ViewBuilder private var displayVolumeRow: some View {
        if let displayVolume {
            SideDeckHorizontalGauge(label: Text("Display Volume"), symbol: "speaker.wave.3.fill",
                                    level: displayVolume, tint: accent,
                                    set: { level in
                                        self.displayVolume = level
                                        DisplayBrightness.setVolumeOnCursorScreen(level)
                                    })
        }
    }

    private func nudgeVolume(_ deltaY: CGFloat, _ precise: Bool) {
        let current = status.currentVolumeLevel
        guard let next = ControlCenterScroll.consume(deltaY: deltaY, precise: precise,
                                                     level: current, state: &volumeScroll) else { return }
        _ = status.setVolume(Float(next))
    }
}

/// One row of the dashboard card: glyph, name, a capsule whose fill is the level, the percentage.
private struct SideDeckHorizontalGauge: View {
    let label: Text
    let symbol: String
    let level: Double
    let tint: Color
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .accessibilityHidden(true)
            label
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)
                .accessibilityHidden(true)
            track
            Text(verbatim: "\(SideDeckEdgeControls.percent(level))")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: "\(SideDeckEdgeControls.percent(level))"))
        .accessibilityAdjustableAction { direction in
            set(SideDeckEdgeControls.stepped(level, direction: direction == .increment ? 1 : -1))
        }
    }

    private var track: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule().fill(fill).frame(width: max(6, geo.size.width * SideDeckEdgeControls.fill(level)))
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                set(SideDeckEdgeControls.fill(Double(drag.location.x / max(geo.size.width, 1))))
            })
        }
        .frame(height: 12)
    }

    private var fill: LinearGradient {
        LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing)
    }
}

/// A wheel catcher that claims scroll events only, so a drag still reaches the capsule underneath it. The same
/// route the Control Center's volume row takes; it is an `NSView` inside the deck window, never a global monitor.
private struct SideDeckEdgeWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> SideDeckEdgeWheelCatcherView { SideDeckEdgeWheelCatcherView() }

    func updateNSView(_ nsView: SideDeckEdgeWheelCatcherView, context: Context) { nsView.onScroll = onScroll }
}

private final class SideDeckEdgeWheelCatcherView: NSView {
    var onScroll: ((CGFloat, Bool) -> Void)?

    /// Flexible, or SwiftUI gives a content-less view a zero frame and it never receives a wheel event.
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil, NSApp.currentEvent?.type == .scrollWheel else { return nil }
        return self
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.deltaY != 0 else { return super.scrollWheel(with: event) }
        onScroll?(event.deltaY, event.hasPreciseScrollingDeltas)
    }
}
