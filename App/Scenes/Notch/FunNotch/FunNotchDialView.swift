import SwiftUI

// FunNotch preset — the draggable dial that is both the countdown and the
// stopwatch (`Sources/Managers/TimerManager.swift` in `JoshuaT1105/FunNotch`,
// GPL-3.0; see NOTICE).
//
// Redraws come from `TimelineView`, so nothing ticks while this view is off
// screen: a collapsed notch has no clock running for it.

/// One session shared by every FunNotch dial surface, so a running countdown
/// survives a context switch instead of restarting.
final class FunNotchTimerStore: ObservableObject {
    static let shared = FunNotchTimerStore()
    @Published var session = FunNotchDialSession()
    private init() {}
}

struct FunNotchTimerTile: View {
    var body: some View {
        // A wide slot gets the whole instrument (header, 92 pt dial, Start/Reset/Lap); a narrow one
        // would clip it, so it keeps the 48 pt dial alone.
        GeometryReader { geo in
            FunNotchDialView(compact: true, horizontal: geo.size.width >= 160)
                .padding(FunNotchTheme.cardPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .funNotchTile()
    }
}

struct FunNotchDialView: View {
    @ObservedObject private var store = FunNotchTimerStore.shared
    var compact = false
    /// Compact dials in a wide, short card put the controls beside the dial instead of under it.
    var horizontal = false
    @State private var dragTurn: Double?

    private var session: FunNotchDialSession { store.session }

    var body: some View {
        TimelineView(.periodic(from: .now, by: session.isRunning ? FunNotchDialMath.tickInterval : 3600)) { timeline in
            content(at: timeline.date)
        }
    }

    private func content(at now: Date) -> some View {
        // A wide, short slot (a full-width grid row) puts the controls beside the dial; the full
        // instrument needs ~150 pt of height, which two equal rows cannot give it.
        if compact, horizontal {
            return AnyView(HStack(spacing: 10) {
                face(at: now)
                VStack(alignment: .leading, spacing: 6) {
                    FunNotchTileHeader(kind: .timer, trailing: session.mode == .stopwatch ? String(localized: "Lap") : nil)
                    controls(at: now)
                    Spacer(minLength: 0)
                }
            })
        }
        return AnyView(VStack(spacing: compact ? 3 : 6) {
            if !compact {
                FunNotchTileHeader(kind: .timer, trailing: session.mode.title)
            }
            face(at: now)
            if !compact {
                controls(at: now)
            }
        })
    }

    private func face(at now: Date) -> some View {
        let turn = dragTurn ?? FunNotchDialMath.turn(remaining: session.remainingSeconds(at: now), total: session.total)
        return ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: compact ? 3 : 5)
                Circle()
                    .trim(from: 0, to: session.mode == .countdown ? turn : stopwatchTurn(at: now))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: compact ? 3 : 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(verbatim: session.label(at: now))
                        .font(FunNotchTheme.mono(compact ? 10 : 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        // Stopwatch labels are two characters longer than the countdown's: keep the
                        // text inside the ring instead of letting it run over the stroke.
                        .frame(width: diameter - (compact ? 13 : 34))
                    if let last = session.laps.last {
                        Text(verbatim: "L\(last.index)")
                            .font(FunNotchTheme.mono(compact ? 7 : 8, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(dialDrag(total: session.total))
            .onAppear { applyDemoIfRequested() }
            .contextMenu {
                ForEach(FunNotchDialMode.allCases) { mode in
                    Button {
                        store.session.mode = mode
                        store.session.reset()
                    } label: {
                        Text(verbatim: mode.title)
                    }
                }
            }
    }

    private func stopwatchTurn(at now: Date) -> Double {
        let elapsed = session.elapsed(at: now)
        return (elapsed.truncatingRemainder(dividingBy: 60)) / 60
    }

    /// The circle's own diameter — the gesture and the angle maths must both use this, or a
    /// drag on the compact 48 pt dial is measured against a 92 pt centre and reads the wrong hour.
    private var diameter: CGFloat { compact ? 48 : 92 }

    private func dialDrag(total: Int) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in handleDragChanged(value.location) }
            .onEnded { value in handleDragEnded(value.location) }
    }

    /// The one drag path: the gesture calls these, and so does the debug demo, so what the demo
    /// proves is what a pointer does.
    func handleDragChanged(_ point: CGPoint) {
        guard session.mode == .countdown, !session.isRunning else { return }
        dragTurn = Self.turn(for: point, in: CGSize(width: diameter, height: diameter))
    }

    func handleDragEnded(_ point: CGPoint) {
        guard session.mode == .countdown, !session.isRunning else { return }
        let turn = Self.turn(for: point, in: CGSize(width: diameter, height: diameter))
        dragTurn = nil
        store.session.setMinutes(FunNotchDialMath.minutes(forTurn: turn))
    }

    /// `DOCK_FUNNOTCH_DIAL_DEMO=drag|commit|stopwatch`: one held state per launch, driven through
    /// `handleDragChanged`/`handleDragEnded` — the same handlers a pointer uses — so the dial can be
    /// seen tracking a hand without synthesizing input. Static on purpose: a timed script races the
    /// screenshot.
    private func applyDemoIfRequested() {
        guard let raw = DebugSwitch.funNotchDialDemo.value()?.lowercased(), !raw.isEmpty, raw != "0" else { return }
        let nineOClock = CGPoint(x: 2, y: diameter / 2)
        switch raw {
        case "drag":
            store.session.setMinutes(25)
            handleDragChanged(nineOClock)
        case "commit":
            store.session.setMinutes(25)
            handleDragChanged(nineOClock)
            handleDragEnded(nineOClock)          // a three-quarter turn → 45 minutes
        case "stopwatch":
            var stopwatch = FunNotchDialSession()
            stopwatch.mode = .stopwatch
            stopwatch.reset()
            stopwatch.start(at: Date().addingTimeInterval(-95))
            stopwatch.lap(at: Date().addingTimeInterval(-70))
            stopwatch.lap(at: Date().addingTimeInterval(-12))
            store.session = stopwatch
        default:
            break
        }
    }

    /// Angle round the dial centre → a 0…1 clockwise turn from twelve o'clock.
    static func turn(for point: CGPoint, in size: CGSize) -> Double {
        let dx = point.x - size.width / 2
        let dy = point.y - size.height / 2
        guard dx != 0 || dy != 0 else { return 0 }
        var angle = atan2(dy, dx) + .pi / 2
        if angle < 0 { angle += 2 * .pi }
        return min(max(Double(angle / (2 * .pi)), 0), 1)
    }

    private func controls(at now: Date) -> some View {
        HStack(spacing: 6) {
            dialButton(session.isRunning ? "pause.fill" : "play.fill",
                       session.isRunning ? String(localized: "Pause") : String(localized: "Start")) {
                store.session.toggle(at: now)
            }
            dialButton("arrow.counterclockwise", String(localized: "Reset")) {
                store.session.reset()
            }
            if session.mode == .stopwatch {
                dialButton("flag.fill", String(localized: "Lap")) {
                    store.session.lap(at: now)
                }
            }
        }
    }

    private func dialButton(_ symbol: String, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 18)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
        .help(Text(verbatim: title))
    }
}
