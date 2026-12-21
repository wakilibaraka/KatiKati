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
    /// `.openApp` only: the app this tile launches, and what to do while it has none yet.
    var appPath: String? = nil
    var onChooseApp: () -> Void = {}

    var body: some View {
        switch kind {
        case .nowPlaying:
            FunNotchNowPlayingTile(feed: feed, onOpen: { onNavigate(.audioDeck) })
        case .mediaScrubber:
            FunNotchMediaScrubberTile(feed: feed)
        case .calendar:
            FunNotchCalendarTile(onOpen: { onNavigate(.calendar) })
        case .mirror:
            FunNotchPageTile(kind: .mirror, page: .cameraMirror, onNavigate: onNavigate)
        case .agents:
            FunNotchPageTile(kind: .agents, page: .aiTracker, onNavigate: onNavigate)
        case .devices:
            FunNotchPageTile(kind: .devices, page: .peripherals, onNavigate: onNavigate)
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
        case .timer:
            FunNotchTimerTile()
        case .focusStreak:
            // There is no persisted session log to count yet, so this is the same
            // neutral tile the other unbuilt kinds use — never an invented streak.
            FunNotchUnavailableTile(kind: kind)
        case .weather:
            FunNotchWeatherTile()
        case .quickActions:
            FunNotchQuickActionsTile(onNavigate: onNavigate)
        case .notes:
            FunNotchNotesTile(onOpen: { onNavigate(.home) })
        case .wifi:
            FunNotchWiFiTile()
        case .openApp:
            FunNotchOpenAppTile(path: appPath, onChoose: onChooseApp)
        case .worldClock:
            FunNotchWorldClockTile()
        case .devServers:
            FunNotchDevServersTile()
        }
    }

    private var shelf: some View {
        DroppyFileTrayView(accentColor: .accentColor, expanded: true, isDropTargeted: isDropTargeted)
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
    }
}

/// The playing card: artwork, title, artist, progress and one transport button —
/// FunNotch's tile, not KatiKati's full music page, which needs the whole panel.
struct FunNotchNowPlayingTile: View {
    var feed: LiveActivityFeed
    var onOpen: () -> Void

    private var state: NowPlayingState { feed.nowPlayingState }
    private var hasTrack: Bool { !(state.title ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FunNotchTileHeader(kind: .nowPlaying, trailing: state.duration.map { FunNotchDialSession.clockLabel(seconds: Int($0)) })
            HStack(spacing: 6) {
                artwork
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: hasTrack ? (state.title ?? "") : String(localized: "Nothing playing"))
                        .font(FunNotchTheme.label(10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(hasTrack ? 0.95 : 0.45))
                        .lineLimit(1)
                    if let artist = state.artist, !artist.isEmpty {
                        Text(verbatim: artist)
                            .font(FunNotchTheme.label(9, weight: .regular))
                            .foregroundStyle(.white.opacity(FunNotchTheme.dimText))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                Button {
                    feed.togglePlayPause()
                } label: {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 20, height: 18)
                        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: state.isPlaying ? String(localized: "Pause") : String(localized: "Play")))
            }
            FunNotchMeter(fraction: progress, tint: .white.opacity(0.7), isAnimated: false)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }

    private var progress: Double {
        guard let duration = state.duration, duration > 0, let elapsed = state.elapsed else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    @ViewBuilder
    private var artwork: some View {
        if let data = state.artworkData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 26, height: 26)
                .overlay(Image(systemName: "music.note")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5)))
        }
    }
}

/// The scrubber tile: progress, the two clocks and full transport, no artwork.
struct FunNotchMediaScrubberTile: View {
    var feed: LiveActivityFeed

    private var state: NowPlayingState { feed.nowPlayingState }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .mediaScrubber)
            Text(verbatim: state.title ?? String(localized: "Nothing playing"))
                .font(FunNotchTheme.label(10, weight: .semibold))
                .foregroundStyle(.white.opacity(state.title == nil ? 0.45 : 0.95))
                .lineLimit(1)
            FunNotchMeter(fraction: progress, tint: .white.opacity(0.7), isAnimated: false)
            HStack(spacing: 2) {
                Text(verbatim: FunNotchDialSession.clockLabel(seconds: Int(state.elapsed ?? 0)))
                    .font(FunNotchTheme.mono(9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 0)
                Button { feed.previousTrack() } label: { transportIcon("backward.fill") }
                    .buttonStyle(.plain)
                Button { feed.togglePlayPause() } label: { transportIcon(state.isPlaying ? "pause.fill" : "play.fill") }
                    .buttonStyle(.plain)
                Button { feed.nextTrack() } label: { transportIcon("forward.fill") }
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
                Text(verbatim: state.duration.map { FunNotchDialSession.clockLabel(seconds: Int($0)) } ?? "--:--")
                    .font(FunNotchTheme.mono(9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
    }

    private func transportIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 18, height: 16)
    }

    private var progress: Double {
        guard let duration = state.duration, duration > 0, let elapsed = state.elapsed else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }
}

/// The calendar tile is the next event, not the month: a month grid needs twice
/// the height a two-row notch has.
struct FunNotchCalendarTile: View {
    var onOpen: () -> Void
    @ObservedObject private var calendar = ProductivityServices.shared.calendar

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let next = UpcomingEvents.select(calendar.upcoming, now: context.date, limit: 1).first
            let countdown = next.flatMap {
                EventTimeUntil.resolve(start: $0.start, end: $0.end, now: context.date).label
            }
            VStack(alignment: .leading, spacing: 3) {
                FunNotchTileHeader(kind: .calendar, trailing: countdown)
                Text(verbatim: next?.title ?? String(localized: "No events today"))
                    .font(FunNotchTheme.label(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(next == nil ? 0.45 : 0.95))
                    .lineLimit(2)
                dayProgress
                Spacer(minLength: 0)
            }
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }

    /// Phase 9.1 — how much of today has gone, from `DayProgress` alone (clock arithmetic, refreshed once
    /// a minute while the tile is on screen).
    private var dayProgress: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let progress = DayProgress.make(now: context.date)
            HStack(spacing: 4) {
                Text("Day")
                    .font(FunNotchTheme.label(8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.4))
                Capsule()
                    .fill(.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .scaleEffect(x: progress.fraction, y: 1, anchor: .leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 3, maxHeight: 3)
                Text(verbatim: "\(progress.percent)%")
                    .font(FunNotchTheme.label(8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Day"))
            .accessibilityValue(Text(verbatim: "\(progress.percent)%"))
        }
    }
}

/// A tile that is a door to a full page — the camera mirror, AI usage and the
/// peripherals hub each need the whole panel, so the tile shows what it is and opens it.
struct FunNotchPageTile: View {
    let kind: FunNotchTileKind
    let page: NotchPage
    var onNavigate: (NotchPage) -> Void

    var body: some View {
        Button { onNavigate(page) } label: {
            VStack(alignment: .leading, spacing: 3) {
                FunNotchTileHeader(kind: kind)
                Spacer(minLength: 0)
                Image(systemName: page.symbol)
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.white.opacity(0.24))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Text(verbatim: String(localized: "Open"))
                        .font(FunNotchTheme.label(10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: page.title))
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
            let state = telemetry.state
            FunNotchTileHeader(kind: .systemStats, trailing: state.memoryTotalBytes > 0
                               ? String(format: "MEM %.0f%%", state.memoryFraction * 100) : nil)
            Text(verbatim: state.cpuHistory.isEmpty ? "—" : String(format: "%.0f%%", state.cpuUsage * 100))
                .font(FunNotchTheme.mono(FunNotchTheme.metricSize, weight: .bold))
                .foregroundStyle(.white)
            if !state.cpuHistory.isEmpty {
                FunNotchMeter(fraction: state.cpuUsage, tint: .cyan, isAnimated: false)
            }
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
            if let next {
                Text(verbatim: next.title)
                    .font(FunNotchTheme.label(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(2)
            } else {
                Text(verbatim: Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(FunNotchTheme.label(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(verbatim: String(localized: "Clear schedule"))
                    .font(FunNotchTheme.label(9, weight: .regular))
                    .foregroundStyle(.white.opacity(0.45))
            }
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
        // The scene is the card, not a strip under a header: a 75 pt row leaves the art about
        // 30 pt if the header and caption take their own lines, which reads as a dark band.
        ZStack {
            if state.hasData {
                FunNotchPixelWeather(scene: FunNotchPixelWeather.scene(for: state.conditionFamily),
                                     isAnimating: !reduceMotion)
                    .overlay(alignment: .top) { scrim(from: .top) }
                    .overlay(alignment: .bottom) { scrim(from: .bottom) }
            }
            VStack(alignment: .leading, spacing: 0) {
                FunNotchTileHeader(kind: .weather,
                                   trailing: state.hasData ? String(format: "%.0f°", state.temperatureCelsius) : nil)
                Spacer(minLength: 0)
                if state.hasData {
                    Text(verbatim: state.conditionText)
                        .font(FunNotchTheme.label(9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.4)))
                } else {
                    Text(verbatim: "—")
                        .font(FunNotchTheme.mono(18, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .padding(FunNotchTheme.cardPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: FunNotchTheme.cardRadius, style: .continuous))
        .funNotchTile()
    }

    /// Keeps the header and the caption readable over a bright sky as well as a night scene.
    private func scrim(from edge: VerticalEdge) -> some View {
        LinearGradient(colors: [Color.black.opacity(0.5), .clear],
                       startPoint: edge == .top ? .top : .bottom,
                       endPoint: edge == .top ? .bottom : .top)
            .frame(height: 22)
            .allowsHitTesting(false)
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
/// Today's note, read from the same `NotesController` the notes bar writes to. Read-only: the
/// tile is a window onto the note, and a tap opens the page that can edit it.
struct FunNotchNotesTile: View {
    var onOpen: () -> Void
    @State private var note: Note?

    private var controller: NotesController? { AppDelegate.shared?.notesController }

    private var title: String {
        guard let note else { return "—" }
        if !note.title.isEmpty { return note.title }
        return note.body
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .notes,
                               trailing: note?.created.formatted(date: .omitted, time: .shortened))
            Text(verbatim: title)
                .font(FunNotchTheme.label(10, weight: .semibold))
                .foregroundStyle(.white.opacity(note == nil ? 0.35 : 0.95))
                .lineLimit(2)
            if let body = note?.body, !body.isEmpty {
                Text(verbatim: body)
                    .font(FunNotchTheme.label(9.5, weight: .regular))
                    .foregroundStyle(.white.opacity(FunNotchTheme.dimText))
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onAppear(perform: refresh)
    }

    /// The notch opens fresh each time, so reading here keeps the tile current without a poller.
    private func refresh() {
        guard let controller else { note = nil; return }
        controller.reload()
        note = controller.notes.first { !$0.archived && Calendar.current.isDateInToday($0.created) }
            ?? controller.notes.first { !$0.archived && !$0.body.isEmpty }
    }
}

/// Wi-Fi state from the same `SystemStatusService` the header reads (CoreWLAN events, ref-counted,
/// no polling and no Location prompt — the SSID is shown only when macOS already hands it over).
struct FunNotchWiFiTile: View {
    @StateObject private var power = SystemStatusService()

    private var wifi: WiFiStatus { power.status.wifi }
    /// macOS only hands the SSID over with Location permission, which this app never asks for, so
    /// the fallback states the connection instead of repeating "Wi-Fi" under a "Wi-Fi" header.
    private var name: String {
        if let ssid = wifi.ssid, !ssid.isEmpty { return ssid }
        return wifi.isConnected ? String(localized: "Connected") : String(localized: "Off")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FunNotchTileHeader(kind: .wifi,
                               trailing: wifi.isConnected ? wifi.rssi.map { "\($0) dBm" } : nil)
            HStack(spacing: 6) {
                bars
                Text(verbatim: name)
                    .font(FunNotchTheme.label(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(wifi.isConnected ? 0.95 : 0.45))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
        .onAppear { power.acquire() }
        .onDisappear { power.release() }
    }

    /// Three ascending bars, lit to the current `signalSteps`.
    private var bars: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<3, id: \.self) { index in
                RoundedRectangle(cornerRadius: 0.5, style: .continuous)
                    .fill(index < wifi.signalSteps
                          ? AnyShapeStyle(Color.accentColor)
                          : AnyShapeStyle(Color.white.opacity(0.18)))
                    .frame(width: 2.5, height: 4 + CGFloat(index) * 3)
            }
        }
        .frame(height: 10, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// One app, one click. With no app chosen the tile asks for one and writes it into the grid, so a
/// freshly added Open App slot is a real launcher rather than a card that only says its own name.
struct FunNotchOpenAppTile: View {
    var path: String?
    var onChoose: () -> Void

    private var url: URL? { path.map { URL(fileURLWithPath: $0) } }
    private var appName: String? {
        guard let url else { return nil }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }

    var body: some View {
        Button { url.map(launch) ?? onChoose() } label: {
            VStack(alignment: .leading, spacing: 3) {
                FunNotchTileHeader(kind: .openApp)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if let url {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    }
                    Text(verbatim: appName ?? FunNotchTileKind.openApp.title)
                        .font(FunNotchTheme.label(10, weight: .semibold))
                        .foregroundStyle(.white.opacity(appName == nil ? 0.55 : 0.95))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .funNotchTile()
    }

    private func launch(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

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

/// Phase 4.3 — World clocks tile reading `WorldClockStore.defaultsKey` with 60s cadence only while shown.
struct FunNotchWorldClockTile: View {
    private var zones: [TimeZone] {
        let ids = UserDefaults.standard.stringArray(forKey: WorldClockStore.defaultsKey)
            ?? Array(WorldClockModel.defaultIdentifiers.prefix(3))
        return ids.prefix(3).compactMap(TimeZone.init(identifier:))
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 4) {
                FunNotchTileHeader(kind: .worldClock)
                ForEach(zones, id: \.identifier) { zone in
                    HStack(spacing: 4) {
                        Text(verbatim: zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier)
                            .font(FunNotchTheme.label(9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(verbatim: Self.format(context.date, in: zone))
                            .font(FunNotchTheme.label(10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(FunNotchTheme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .funNotchTile()
        }
    }

    private static func format(_ date: Date, in zone: TimeZone) -> String {
        let fmt = DateFormatter()
        fmt.timeZone = zone
        fmt.timeStyle = .short
        fmt.dateStyle = .none
        return fmt.string(from: date)
    }
}

/// Phase 4.3 — On-demand local dev-server scanner (runs only on appear / refresh; zero idle timer).
struct FunNotchDevServersTile: View {
    @State private var servers: [DevServerProcess] = []
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                FunNotchTileHeader(kind: .devServers)
                Spacer(minLength: 2)
                Button { Task { await refresh() } } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            if servers.isEmpty {
                Text(verbatim: loaded ? String(localized: "No servers") : String(localized: "Searching…"))
                    .font(FunNotchTheme.label(9, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(servers.prefix(3)) { server in
                    Button {
                        if let url = URL(string: server.urlString) { NSWorkspace.shared.open(url) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: ":\(server.port)")
                                .font(FunNotchTheme.label(9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.green)
                            Text(verbatim: server.command)
                                .font(FunNotchTheme.label(9, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(FunNotchTheme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .funNotchTile()
        .task { await refresh() }
    }

    private func refresh() async {
        let found: [DevServerProcess] = await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            proc.arguments = ["-iTCP", "-sTCP:LISTEN", "-nP"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            guard (try? proc.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return DevServerScanner.parseLsof(String(decoding: data, as: UTF8.self))
        }.value
        servers = found
        loaded = true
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
