import SwiftUI

// FunNotch preset — the home grid's tiles.
//
// Every tile draws from a service KatiKati already owns: the music panel, the
// calendar panel, the AI page, the mirror, the peripherals page, the shelf tray,
// `DockTelemetryFeed`, `ProductivityServices`, and `WeatherService`. Nothing here
// starts a poller of its own, and a kind whose service KatiKati does not expose
// says so instead of inventing a number.

struct FunNotchTileContent: View {
    let kind: FunNotchTileKind
    var feed: LiveActivityFeed
    var isDropTargeted = false
    var onNavigate: (NotchPage) -> Void = { _ in }

    var body: some View {
        switch kind {
        case .nowPlaying, .mediaScrubber:
            music
        case .calendar:
            calendar
        case .mirror:
            NotchMirrorPageView()
        case .agents:
            NotchAIPageView()
        case .devices:
            NotchPeripheralsPageView()
        case .recentShelf:
            shelf
        case .battery:
            FunNotchBatteryTile()
        case .systemStats:
            FunNotchSystemTile()
        case .diskSpace:
            FunNotchDiskTile()
        case .clipboard:
            FunNotchClipboardTile()
        case .nextEvent:
            FunNotchNextEventTile()
        case .timer, .focusStreak:
            FunNotchTimerTile()
        case .weather:
            FunNotchWeatherTile()
        case .quickActions:
            FunNotchQuickActionsTile(onNavigate: onNavigate)
        case .notes, .wifi, .openApp:
            FunNotchUnavailableTile(kind: kind)
        }
    }

    private var music: some View {
        NotchMusicPanel(feed: feed,
                        isIdle: (feed.nowPlayingState.title ?? "").isEmpty,
                        compact: true) { onNavigate(.audioDeck) }
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
    }

    private var calendar: some View {
        NotchCalendarPanel(calendar: ProductivityServices.shared.calendar) { onNavigate(.calendar) }
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
    }

    private var shelf: some View {
        DroppyFileTrayView(accentColor: .accentColor, expanded: true, isDropTargeted: isDropTargeted)
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
    }
}

// MARK: - Small tiles

/// Battery, and while charging the watts going in — `PowerFacts` already reads them.
struct FunNotchBatteryTile: View {
    @ObservedObject private var telemetry = DockTelemetryFeed.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .battery, trailing: telemetry.state.batteryWatts.map { String(format: "%.1fW", $0) })
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: telemetry.state.batteryFraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(FunNotchTheme.mono(FunNotchTheme.metricSize, weight: .bold))
                    .foregroundStyle(.white)
                if telemetry.state.batteryCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.green)
                }
                Spacer(minLength: 2)
            }
            FunNotchMeter(fraction: telemetry.state.batteryFraction ?? 0,
                          tint: telemetry.state.batteryCharging ? .green : .white.opacity(0.7),
                          isAnimated: telemetry.state.batteryCharging)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

struct FunNotchSystemTile: View {
    @ObservedObject private var telemetry = DockTelemetryFeed.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .systemStats, trailing: "\(Int((telemetry.state.cpuUsage * 100).rounded()))%")
            Text(verbatim: String(format: "%.0f%%", telemetry.state.memoryFraction * 100))
                .font(FunNotchTheme.mono(FunNotchTheme.metricSize, weight: .bold))
                .foregroundStyle(.white)
            FunNotchMeter(fraction: telemetry.state.cpuUsage, tint: .cyan, isAnimated: false)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

struct FunNotchDiskTile: View {
    @ObservedObject private var telemetry = DockTelemetryFeed.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .diskSpace, trailing: ByteCountFormatter.string(fromByteCount: Int64(telemetry.state.diskFreeBytes), countStyle: .file))
            Text(verbatim: String(format: "%.0f%%", telemetry.state.diskUsedFraction * 100))
                .font(FunNotchTheme.mono(FunNotchTheme.metricSize, weight: .bold))
                .foregroundStyle(.white)
            FunNotchMeter(fraction: telemetry.state.diskUsedFraction, tint: .orange, isAnimated: false)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

/// The last thing copied — KatiKati's own `ClipboardMonitor`, which already skips
/// what a password manager marks concealed.
struct FunNotchClipboardTile: View {
    @ObservedObject private var clipboard = ProductivityServices.shared.clipboard

    private var latest: String? {
        clipboard.history.entries.first?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .clipboard)
            Text(verbatim: latest ?? "—")
                .font(FunNotchTheme.label(10, weight: .medium))
                .foregroundStyle(.white.opacity(latest == nil ? 0.4 : 0.92))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

struct FunNotchNextEventTile: View {
    @ObservedObject private var calendar = ProductivityServices.shared.calendar

    private var next: DockEvent? { calendar.upcoming.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .nextEvent, trailing: next.map { $0.start.formatted(date: .omitted, time: .shortened) })
            Text(verbatim: next?.title ?? "—")
                .font(FunNotchTheme.label(10, weight: .semibold))
                .foregroundStyle(.white.opacity(next == nil ? 0.4 : 0.92))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

/// The pixel weather tile: the current condition as a small pixel scene, fed by
/// `WeatherService` — no second Open-Meteo poller.
struct FunNotchWeatherTile: View {
    @ObservedObject private var weather = WeatherService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: WeatherState { weather.currentState }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .weather,
                               trailing: state.hasData ? String(format: "%.0f°", state.temperatureCelsius) : nil)
            if state.hasData {
                FunNotchPixelWeather(scene: FunNotchPixelWeather.scene(for: state.conditionFamily),
                                     isAnimating: !reduceMotion)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(verbatim: state.conditionText)
                    .font(FunNotchTheme.label(9, weight: .medium))
                    .foregroundStyle(.white.opacity(FunNotchTheme.dimText))
                    .lineLimit(1)
            } else {
                Spacer(minLength: 0)
                Text(verbatim: "—")
                    .font(FunNotchTheme.mono(18, weight: .bold))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer(minLength: 0)
            }
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }
}

struct FunNotchQuickActionsTile: View {
    var onNavigate: (NotchPage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FunNotchTileHeader(kind: .quickActions)
            HStack(spacing: 4) {
                action("tray.fill", "Shelf") { onNavigate(.shelf) }
                action("sparkles", "AI") { onNavigate(.aiTracker) }
                action("slider.horizontal.2.square", "Studio") { onNavigate(.studioHub) }
            }
            Spacer(minLength: 0)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }

    private func action(_ symbol: String, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(verbatim: title).font(FunNotchTheme.label(8, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// A kind KatiKati has no service for yet: named, with no invented value.
struct FunNotchUnavailableTile: View {
    let kind: FunNotchTileKind

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
            Text(verbatim: kind.title)
                .font(FunNotchTheme.label(9, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .funNotchTile()
    }
}

/// The one meter both the wattage and the stat tiles draw.
struct FunNotchMeter: View {
    let fraction: Double
    let tint: Color
    var isAnimated = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(fraction, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Color.white.opacity(0.14))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(3, geo.size.width * clamped))
                    .animation(isAnimated && !reduceMotion ? .easeOut(duration: 0.4) : nil, value: clamped)
            }
        }
        .frame(height: 4)
    }
}
