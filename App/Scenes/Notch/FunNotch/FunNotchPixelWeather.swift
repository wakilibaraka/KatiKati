import SwiftUI

// FunNotch preset — the animated pixel weather scene, ported as a view only
// (`Sources/Views/PixelWeatherView.swift` in `JoshuaT1105/FunNotch`, GPL-3.0;
// see NOTICE). It draws from the `WeatherState` KatiKati already polls, and it
// animates only while the notch is open and Reduce Motion is off — a still frame
// otherwise, so nothing ticks behind a closed notch.

struct FunNotchPixelWeather: View {
    enum Scene: String, Sendable {
        case clear, cloudy, fog, rain, snow, storm
    }

    let scene: Scene
    var isAnimating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animates: Bool { isAnimating && !reduceMotion }

    static func scene(for condition: WeatherCondition) -> Scene {
        switch condition {
        case .clear: return .clear
        case .partlyCloudy, .cloudy: return .cloudy
        case .fog: return .fog
        case .drizzle, .rain, .showers: return .rain
        case .snow: return .snow
        case .thunderstorm: return .storm
        }
    }

    var body: some View {
        if animates {
            TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: false)) { timeline in
                canvas(at: timeline.date.timeIntervalSinceReferenceDate)
            }
        } else {
            canvas(at: 0)
        }
    }

    private func canvas(at time: TimeInterval) -> some View {
        Canvas { context, size in
            draw(in: &context, size: size, time: animates ? time : 0)
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }

    /// Blocky, deliberately low-resolution art: everything is drawn on a grid of
    /// 3 pt pixels so it reads as a pixel scene at any tile size.
    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let pixel: CGFloat = 3
        let columns = max(1, Int(size.width / pixel))
        let rows = max(1, Int(size.height / pixel))
        let horizon = rows * 2 / 3

        func block(_ column: Int, _ row: Int, _ color: Color, _ width: Int, _ height: Int) {
            guard column >= 0, row >= 0, column < columns, row < rows else { return }
            let rect = CGRect(x: CGFloat(column) * pixel, y: CGFloat(row) * pixel,
                              width: CGFloat(width) * pixel, height: CGFloat(height) * pixel)
            context.fill(Path(rect), with: .color(color))
        }
        func dot(_ column: Int, _ row: Int, _ color: Color) {
            block(column, row, color, 1, 1)
        }
        func sun(_ center: Int, _ row: Int) {
            for offset in -1...1 {
                dot(center + offset, row, Color.yellow.opacity(0.85))
                dot(center, row + offset, Color.yellow.opacity(0.85))
            }
            dot(center, row, Color.yellow)
        }
        func cloud(_ row: Int, drift: TimeInterval) {
            let width = max(6, columns / 3)
            let start = Int(drift * 2) % max(columns + width, 1) - width
            for column in start..<(start + width) where column >= 0 && column < columns {
                dot(column, row, Color.white.opacity(0.16))
                dot(column, row + 1, Color.white.opacity(0.10))
            }
        }

        // Sky
        for row in 0..<horizon {
            let tint = 0.06 + 0.02 * Double(row) / Double(max(horizon, 1))
            block(0, row, Color(white: tint).opacity(0.9), columns, 1)
        }
        // Ground line
        for column in 0..<columns {
            dot(column, horizon, Color.white.opacity(0.10))
            dot(column, horizon + 1, Color.white.opacity(0.05))
        }

        switch scene {
        case .clear:
            sun(columns * 3 / 4, horizon / 2)
        case .cloudy:
            cloud(horizon / 3, drift: time)
            cloud(horizon / 2, drift: time * 0.6)
        case .fog:
            for index in 0..<3 {
                let row = horizon / 2 + index * 2
                for column in stride(from: 0, to: columns, by: 2) {
                    block(column, row, Color.white.opacity(0.10 - Double(index) * 0.02), 2, 1)
                }
            }
        case .rain, .storm:
            cloud(horizon / 3, drift: time * 0.4)
            let drops = max(6, columns / 5)
            for index in 0..<drops {
                let speed = 6.0 + Double(index % 3) * 2
                let fall = Int((time * speed).truncatingRemainder(dividingBy: Double(max(horizon, 1))))
                let column = (index * 7 + Int(time * 2)) % max(columns, 1)
                dot(column, min(horizon - 2, horizon / 2 + fall), Color.white.opacity(0.35))
            }
            if scene == .storm, Int(time * 2) % 9 == 0 {
                for column in stride(from: columns / 3, to: columns * 2 / 3, by: 2) {
                    block(column, horizon / 2, Color.yellow.opacity(0.5), 2, 1)
                }
            }
        case .snow:
            cloud(horizon / 4, drift: time * 0.3)
            let flakes = max(5, columns / 6)
            for index in 0..<flakes {
                let fall = Int((time * 2.5 + Double(index) * 3).truncatingRemainder(dividingBy: Double(max(horizon - 2, 1))))
                let sway = Int(sin(time + Double(index)) * 1.5)
                let column = (index * 9 + sway + columns) % max(columns, 1)
                dot(column, horizon / 2 + fall, Color.white.opacity(0.5))
            }
        }
    }
}
