import SwiftUI

/// SD-7: the deck's dashboard — the four bento widgets the plan lists, on the deck's own cards and surfaces.
/// Feeds are acquired on appear and released on disappear, so an off-screen dashboard polls nothing.
struct SideDeckDashboardView: View {
    let columnCount: Int
    let onOpenTab: (SideDeckTab) -> Void

    @ObservedObject private var downloads = DownloadManagerService.shared
    @ObservedObject private var mirror = NotificationMirrorService.shared
    @ObservedObject private var weather = WeatherService.shared
    @ObservedObject private var calendar = DockCalendarFeed.shared
    @AppStorage(WeatherUnits.temperatureKey) private var tempUnit: TemperatureUnit = .celsius
    @State private var freeBytes: Int64 = 0
    /// SD-3d/SD-7: what the Storage page last measured, read from preferences — the dashboard never scans.
    @State private var reclaimableBytes: Int64?
    /// SV-6: the hero wash follows the owner's Weather hero style, exactly as the Weather page does.
    @AppStorage(WeatherHeroStyle.storageKey) private var heroStyle: WeatherHeroStyle = SideDeckWeatherStyle.defaultHero
    /// SV-7: the controls row is a vivid affordance; classic keeps today's four-card dashboard.
    @Environment(\.sideDeckStyle) private var stylePreset

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                weatherHeroCard
                if stylePreset == .vivid {
                    // SV-7: at the deck's default width the vertical strip has no room, so the same controls
                    // live here rather than being unavailable until the deck is expanded.
                    SideDeckEdgeControlsRow()
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    downloadsCard
                    clearDiskCard
                    digestCard
                    todayCard
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            downloads.retain()
            calendar.retain()
            freeBytes = StorageScanService.freeBytes()
            reclaimableBytes = DevCacheSnapshotStore.load()?.reclaimableBytes
            Task { await weather.refresh() }
        }
        .onDisappear {
            downloads.release()
            calendar.release()
        }
    }

    // MARK: - Flagship Weather Card

    private var weatherHeroCard: some View {
        let state = weather.currentState
        let c = WeatherModernSpec.accent(condition: state.conditionFamily, isNight: state.isNight)
        let accent = Color(red: c.r, green: c.g, blue: c.b)
        let today = state.detail?.daily.first
        let hours = Array((state.detail?.hourly ?? []).prefix(6))

        return Button { onOpenTab(.weather) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(accent).frame(width: 7, height: 7)
                            Text(verbatim: state.hasData ? state.cityName : String(localized: "Weather"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Text(verbatim: state.hasData ? state.conditionText : String(localized: "Tap to configure location"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if state.hasData {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(verbatim: WeatherUnits.degrees(state.temperatureCelsius, tempUnit))
                                    .font(.system(size: 32, weight: .light, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                                if let today {
                                    Text(verbatim: "H:\(WeatherUnits.degrees(today.high, tempUnit)) L:\(WeatherUnits.degrees(today.low, tempUnit))")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Image(systemName: state.glyphName)
                                .font(.system(size: 24, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(accent)
                        }
                    } else {
                        Image(systemName: "cloud.sun.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                    }
                }

                if hours.count >= 2 {
                    // SV-6: the 6-hour temperature curve, the same reading the Weather page's hourly card draws.
                    SideDeckWeatherCurve(temperatures: hours.map(\.temperature), accent: accent)
                        .frame(height: 16)
                }

                if !hours.isEmpty {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    HStack(spacing: 6) {
                        ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                            VStack(spacing: 3) {
                                Text(index == 0 ? String(localized: "Now") : hour.hourLabel)
                                    .font(.system(size: 9, weight: index == 0 ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(index == 0 ? .primary : .secondary)
                                Image(systemName: WeatherResponseParsing.mapWeatherCode(code: hour.code).symbol)
                                    .font(.system(size: 11))
                                    .foregroundStyle(index == 0 ? accent : .secondary)
                                Text(verbatim: WeatherUnits.degrees(hour.temperature, tempUnit))
                                    .font(.system(size: 10, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                                if hour.precipProbability >= 10 {
                                    Text(verbatim: "\(Int(hour.precipProbability.rounded()))%")
                                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Color.cyan)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // SV-6: the hero honours the Weather hero style — the scene wash when the owner chose Scene,
                // the flat accent otherwise — so the card and the page never disagree about the sky.
                SideDeckWeatherWash(accent: accent, style: heroStyle, condition: state.conditionFamily,
                                    isNight: state.isNight, hasData: state.hasData)
            }
            .sideDeckCard()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Weather"))
    }

    // MARK: - Active downloads

    private var downloadsCard: some View {
        let active = downloads.items.filter { $0.bytesDownloaded < $0.totalBytes }
        return card(title: "Downloads", symbol: SideDeckTab.downloads.symbol) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: DownloadItem.formatBytes(downloads.aggregateDownloadBps) + "/s")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Spacer(minLength: 0)
                Text(verbatim: "\(active.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
            }
            if let first = active.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: first.name)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    ProgressView(value: first.totalBytes > 0
                                 ? Double(first.bytesDownloaded) / Double(first.totalBytes) : 0)
                        .progressViewStyle(.linear)
                }
            } else {
                Text("Nothing downloading.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            openButton("Downloads", tab: .downloads)
        }
    }

    // MARK: - ClearDisk

    private var clearDiskCard: some View {
        card(title: "Storage", symbol: SideDeckTab.storage.symbol) {
            // SD-7: the ClearDisk card and the Storage page must state the same number for the same bytes,
            // so both figures here use the page's formatter (`SystemMonitorFormat.bytes`, 1000-based).
            Text(verbatim: SystemMonitorFormat.bytes(Double(freeBytes)))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.8)
            if let reclaimableBytes {
                HStack(spacing: 5) {
                    Image(systemName: "hammer")
                        .font(.system(size: 10))
                    Text("Reclaimable")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                    Spacer(minLength: 0)
                    Text(verbatim: SystemMonitorFormat.bytes(Double(reclaimableBytes)))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            openButton("Storage", tab: .storage)
        }
    }

    // MARK: - Notification digest

    private var digestCard: some View {
        let entries = mirror.historyStore.entries
        let unread = NotificationDigest.unreadCount(entries)
        return card(title: "Notifications", symbol: SideDeckTab.notifications.symbol) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(unread)")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("Unread")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            ForEach(NotificationDigest.previews(entries, limit: 3)) { entry in
                HStack(spacing: 6) {
                    Circle()
                        .fill(entry.isRead ? Color.clear : Color.accentColor)
                        .frame(width: 5, height: 5)
                    Text(verbatim: entry.title)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: NotificationDigest.label(for: entry.appBundleId))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            if entries.isEmpty {
                Text("No notifications yet.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { mirror.clearHistoryStore() } label: {
                    Text("Clear").font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .buttonStyle(.plain)
                .disabled(entries.isEmpty)
                openButton("Open", tab: .notifications)
            }
        }
    }

    // MARK: - Today glance

    private var todayCard: some View {
        card(title: "Today", symbol: "clock") {
            // A one-minute timeline, only while this card is on screen: an off-screen dashboard schedules nothing.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(verbatim: context.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
            }
            let state = weather.currentState
            if !state.cityName.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: state.symbolName)
                        .font(.system(size: 12))
                    Text(verbatim: "\(WeatherUnits.degrees(state.temperatureCelsius, tempUnit)) \(state.conditionText)")
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
            }
            if let next = calendar.upcoming.first {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(verbatim: next.title)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: next.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            openButton("Weather", tab: .weather)
        }
    }

    // MARK: - Chrome

    private func card<Content: View>(title: LocalizedStringKey, symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(.primary.opacity(0.82))
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    private func openButton(_ title: LocalizedStringKey, tab: SideDeckTab) -> some View {
        Button { onOpenTab(tab) } label: {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }
}

/// SV-6: the dashboard's 6-hour curve, extracted into its own view so the card's body stays small enough for
/// the type checker — a `GeometryReader` with inline `let`s inside a `Button` label was enough to hang it.
private struct SideDeckWeatherCurve: View {
    let temperatures: [Double]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let low = temperatures.min() ?? 0
                let span = max(1, (temperatures.max() ?? 1) - low)
                for (index, value) in temperatures.enumerated() {
                    let x = geo.size.width * (CGFloat(index) + 0.5) / CGFloat(temperatures.count)
                    let y = geo.size.height * (1 - CGFloat((value - low) / span))
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(accent.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// SV-6: the hero wash, in one place so the dashboard and the Weather page read the same rule.
private struct SideDeckWeatherWash: View {
    let accent: Color
    let style: WeatherHeroStyle
    let condition: WeatherCondition
    let isNight: Bool
    let hasData: Bool

    var body: some View {
        if style == .scene, hasData {
            WeatherArt.gradient(condition: condition, isNight: isNight).opacity(0.30)
        } else {
            LinearGradient(colors: [accent.opacity(0.14), accent.opacity(0.02)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}
