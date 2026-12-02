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
        FunNotchDialView(compact: true)
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .funNotchTile()
    }
}

struct FunNotchDialView: View {
    @ObservedObject private var store = FunNotchTimerStore.shared
    var compact = false
    @State private var dragTurn: Double?

    private var session: FunNotchDialSession { store.session }

    var body: some View {
        TimelineView(.periodic(from: .now, by: session.isRunning ? FunNotchDialMath.tickInterval : 1.0)) { timeline in
            content(at: timeline.date)
        }
    }

    private func content(at now: Date) -> some View {
        let turn = dragTurn ?? FunNotchDialMath.turn(remaining: session.remainingSeconds(at: now), total: session.total)
        return VStack(spacing: compact ? 3 : 6) {
            if !compact {
                FunNotchTileHeader(kind: .timer, trailing: session.mode.title)
            }
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: compact ? 3 : 5)
                Circle()
                    .trim(from: 0, to: session.mode == .countdown ? turn : stopwatchTurn(at: now))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: compact ? 3 : 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(verbatim: session.label(at: now))
                        .font(FunNotchTheme.mono(compact ? 11 : 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if !compact, let last = session.laps.last {
                        Text(verbatim: "L\(last.index)")
                            .font(FunNotchTheme.mono(8, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
            .frame(width: compact ? 48 : 92, height: compact ? 48 : 92)
            .contentShape(Circle())
            .gesture(dialDrag(total: session.total))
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
            if !compact {
                controls(at: now)
            }
        }
    }

    private func stopwatchTurn(at now: Date) -> Double {
        let elapsed = session.elapsed(at: now)
        return (elapsed.truncatingRemainder(dividingBy: 60)) / 60
    }

    private func dialDrag(total: Int) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard session.mode == .countdown, !session.isRunning else { return }
                let turn = Self.turn(for: value.location, in: CGSize(width: 92, height: 92))
                dragTurn = turn
            }
            .onEnded { value in
                guard session.mode == .countdown, !session.isRunning else { return }
                let turn = Self.turn(for: value.location, in: CGSize(width: 92, height: 92))
                dragTurn = nil
                store.session.setMinutes(FunNotchDialMath.minutes(forTurn: turn))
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
