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
    /// ~2.5 pt pixels so it reads as a pixel scene at any tile size. Every scene is
    /// legible at `time == 0` — the still frame a closed notch or Reduce Motion shows.
    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let pixel: CGFloat = 2.5
        let columns = max(8, Int(size.width / pixel))
        let rows = max(6, Int(size.height / pixel))
        let horizon = max(3, rows * 2 / 3)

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
            for offset in -2...2 {
                let fade = abs(offset) == 2 ? 0.45 : 0.9
                dot(center + offset, row, Color.yellow.opacity(fade))
                dot(center, row + offset, Color.yellow.opacity(fade))
            }
            for offset in -1...1 {
                for other in -1...1 {
                    dot(center + offset, row + other, Color.yellow.opacity(0.95))
                }
            }
            // Four short rays, so a 5×5 disc still reads as a sun.
            for step in 3...4 {
                dot(center + step, row, Color.yellow.opacity(0.55))
                dot(center - step, row, Color.yellow.opacity(0.55))
                dot(center, row + step, Color.yellow.opacity(0.55))
                dot(center, row - step, Color.yellow.opacity(0.55))
            }
        }
        /// A blob that is always on screen: the drift only nudges it a couple of
        /// pixels, so a still frame is never an empty sky.
        func cloud(_ centerRow: Int, sway: Int = 0) {
            let width = max(11, columns / 3)
            let start = max(0, (columns - width) / 2 + sway)
            // Four stacked rows, each inset more than the one below: a silhouette
            // rather than a ruled line.
            let bands: [(offset: Int, inset: Int, opacity: Double)] = [
                (-2, width / 3, 0.30),
                (-1, width / 6, 0.55),
                (0, 0, 0.88),
                (1, 1, 0.62),
            ]
            for band in bands {
                let from = start + band.inset
                let to = start + width - band.inset
                for column in from..<max(from, to) {
                    dot(column, centerRow + band.offset, Color.white.opacity(band.opacity))
                }
            }
        }

        // Sky: a gradient in bands, bright enough to read on the matte plate.
        for row in 0..<horizon {
            let t = Double(row) / Double(max(horizon - 1, 1))
            let sky: Color
            switch scene {
            case .clear:
                sky = Color(red: 0.10 + 0.22 * t, green: 0.16 + 0.26 * t, blue: 0.34 + 0.30 * t)
            case .storm:
                sky = Color(white: 0.10 + 0.06 * t)
            case .fog:
                sky = Color(white: 0.22 + 0.10 * t)
            default:
                sky = Color(red: 0.13 + 0.10 * t, green: 0.15 + 0.12 * t, blue: 0.20 + 0.16 * t)
            }
            block(0, row, sky, columns, 1)
        }
        // Ground: a filled band, not a hairline.
        for row in horizon..<rows {
            let shade = 0.20 + 0.03 * Double(row - horizon)
            block(0, row, scene == .snow ? Color(white: shade + 0.22) : Color(white: shade), columns, 1)
        }
        // Horizon highlight.
        for column in stride(from: 0, to: columns, by: 2) {
            dot(column, horizon, Color.white.opacity(0.12))
        }

        switch scene {
        case .clear:
            sun(columns * 3 / 4, max(1, horizon / 3))
        case .cloudy:
            cloud(horizon / 3, sway: animates ? Int(sin(time * 0.6) * 2) : 0)
            cloud(horizon / 3 + 3, sway: animates ? Int(sin(time * 0.4 + 1) * 2) : 1)
        case .fog:
            for index in 0..<4 {
                let row = horizon / 2 + index * 2
                let inset = index % 2 == 0 ? 0 : 2
                for column in stride(from: inset, to: columns, by: 1) {
                    block(column, row, Color.white.opacity(0.22 - Double(index) * 0.04), 1, 1)
                }
            }
        case .rain, .storm:
            cloud(horizon / 3, sway: animates ? Int(sin(time * 0.5) * 1) : 0)
            let drops = max(10, columns / 3)
            for index in 0..<drops {
                let speed = 9.0 + Double(index % 3) * 3
                let travel = Double(horizon - horizon / 3)
                let fall = Int((time * speed + Double(index) * 5)
                    .truncatingRemainder(dividingBy: max(travel, 1)))
                let column = (index * 7 + 3) % max(columns, 1)
                let row = horizon / 3 + 3 + fall
                dot(column, row, Color(red: 0.55, green: 0.75, blue: 0.95).opacity(0.75))
                dot(column, row + 1, Color(red: 0.55, green: 0.75, blue: 0.95).opacity(0.45))
            }
            if scene == .storm, animates, Int(time * 3) % 7 == 1 {
                for column in stride(from: columns / 3, to: columns * 2 / 3, by: 2) {
                    block(column, horizon / 4, Color.yellow.opacity(0.75), 2, 2)
                }
            }
        case .snow:
            cloud(horizon / 4, sway: animates ? Int(sin(time * 0.3) * 1) : 0)
            let flakes = max(12, columns / 4)
            for index in 0..<flakes {
                let travel = Double(max(horizon - horizon / 4 - 1, 1))
                let fall = Int((time * 3 + Double(index) * 4)
                    .truncatingRemainder(dividingBy: travel))
                let sway = animates ? Int(sin(time + Double(index)) * 1.5) : 0
                let column = (index * 9 + sway + columns) % max(columns, 1)
                dot(column, horizon / 4 + 2 + fall, Color.white.opacity(0.9))
            }
        }
    }
}
