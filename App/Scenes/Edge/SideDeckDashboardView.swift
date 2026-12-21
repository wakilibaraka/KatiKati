import SwiftUI

/// SD-7: the deck's dashboard — the four bento widgets the plan lists, on the deck's own cards and surfaces.
/// Feeds are acquired on appear and released on disappear, so an off-screen dashboard polls nothing.
struct SideDeckDashboardView: View {
    let columnCount: Int
    /// SV-10: the controls appear *once*. The edge strip is the wide deck's surface; below it, this row is the
    /// surface. Both at once was the deck saying the same thing twice in two visual languages.
    let showsEdgeControls: Bool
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

    var body: some View {
        Group {
            if stylePreset == .graphite {
                SideDeckPageSkeleton(wide: columnCount > 1, featuredHero: true, hero: {
                    weatherHeroCard
                }, strip: {
                    hoursStrip
                }, main: {
                    VStack(spacing: 12) {
                        if showsEdgeControls { SideDeckEdgeControlsRow() }
                        todayCard
                        upcomingCard
                    }
                }, cards: [
                    AnyView(downloadsCard(carded: false)),
                    AnyView(clearDiskCard(carded: false)),
                    AnyView(digestCard(carded: false)),
                    AnyView(translationCard(carded: false))
                ])
            } else {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                legacyWeatherHeroCard
                if stylePreset != .classic, showsEdgeControls {
                    // SV-7/SV-10: at the deck's default width the vertical strip has no room, so the same
                    // controls live here instead of being unavailable until the deck is expanded.
                    SideDeckEdgeControlsRow()
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    downloadsCard()
                    clearDiskCard()
                    digestCard()
                    translationCard()
                    todayCard
                    upcomingCard
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
            }
        }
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

    private func translationCard(carded: Bool = true) -> some View {
        card(title: "Translation", symbol: SideDeckTab.translation.symbol,
             opens: .translation, carded: carded) {
            TranslationToolView(compact: true)
        }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)
    }

    private var hoursStrip: some View {
        let state = weather.currentState
        let hours = Array((state.detail?.hourly ?? []).prefix(columnCount > 1 ? 8 : 5))
        let c = WeatherModernSpec.accent(condition: state.conditionFamily, isNight: state.isNight)
        let accent = Color(red: c.r, green: c.g, blue: c.b)
        return Group {
            SideDeckPageStrip {
                if hours.isEmpty {
                    SideDeckStripCell(label: Text("Hourly"), value: Text("Weather data unavailable"), showsRule: false)
                }
                    ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                        SideDeckStripCell(
                            label: Text(verbatim: index == 0 ? String(localized: "Now") : hour.hourLabel),
                            value: Text(verbatim: WeatherUnits.degrees(hour.temperature, tempUnit)),
                            accent: index == 0 ? accent : nil,
                            showsRule: index > 0
                        )
                    }
            }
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
                                // GR-2: the hero is the page's primary number, so it is allowed to be one.
                                Text(verbatim: WeatherUnits.degrees(state.temperatureCelsius, tempUnit))
                                    .font(SideDeckGraphite.heroFont(wide: columnCount > 1))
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

                // GR-2: the hours moved out of the hero and into the page's strip band, where the
                // screenshot puts them. The hero keeps the curve, because the curve is the shape of the
                // page's primary reading and not a second series.
                Spacer(minLength: 6)
                if hours.count >= 2 {
                    SideDeckWeatherCurve(temperatures: hours.map(\.temperature), accent: accent)
                        .frame(height: columnCount > 1 ? 34 : 20)
                }
            }
            .padding(14)
            .frame(maxHeight: .infinity, alignment: .top)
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

    private var legacyWeatherHeroCard: some View {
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

    private var metricNumberFont: Font {
        stylePreset == .graphite ? SideDeckGraphite.metricFont : .system(size: 26, weight: .semibold, design: .rounded)
    }

    private func downloadsCard(carded: Bool = true) -> some View {
        let active = downloads.items.filter { $0.bytesDownloaded < $0.totalBytes }
        return card(title: "Downloads", symbol: SideDeckTab.downloads.symbol, opens: .downloads, carded: carded) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: DownloadItem.formatBytes(downloads.aggregateDownloadBps) + "/s")
                    .font(metricNumberFont)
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
        }
    }

    // MARK: - ClearDisk

    private func clearDiskCard(carded: Bool = true) -> some View {
        card(title: "Storage", symbol: SideDeckTab.storage.symbol, opens: .storage, carded: carded) {
            // SD-7: the ClearDisk card and the Storage page must state the same number for the same bytes,
            // so both figures here use the page's formatter (`SystemMonitorFormat.bytes`, 1000-based).
            Text(verbatim: SystemMonitorFormat.bytes(Double(freeBytes)))
                .font(metricNumberFont)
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
        }
    }

    // MARK: - Notification digest

    private func digestCard(carded: Bool = true) -> some View {
        let entries = mirror.historyStore.entries
        let unread = NotificationDigest.unreadCount(entries)
        return card(title: "Notifications", symbol: SideDeckTab.notifications.symbol, opens: .notifications, carded: carded) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(unread)")
                    .font(metricNumberFont)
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
            if !entries.isEmpty {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button { mirror.clearHistoryStore() } label: {
                        Text("Clear").font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Today glance

    private var todayCard: some View {
        card(title: "Today", symbol: "clock", opens: .weather) {
            // A one-minute timeline, only while this card is on screen: an off-screen dashboard schedules nothing.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(verbatim: context.date.formatted(date: .omitted, time: .shortened))
                    .font(metricNumberFont)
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
        }
    }

    /// The calendar the Today card already retains, at the size a three-column deck can afford: the next few
    /// events instead of one. Drawn only when something is scheduled, so no new empty-state sentence is needed.
    @ViewBuilder private var upcomingCard: some View {
        let events = Array(calendar.upcoming.prefix(5))
        if !events.isEmpty {
            card(title: "Upcoming", symbol: "calendar", opens: .dashboard) {
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: event.title)
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Text(verbatim: event.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    // MARK: - Chrome

    /// SV-10: the way into the page is the header's chevron, not a repeat of the card's own title at the bottom.
    /// The footer wording was the duplicate the live pass kept reading as a dead row, and pushing it down with a
    /// `Spacer` is what made every card half empty. Cards now hug their content (`minHeight` only), so a short
    /// card is short and a three-column deck is dense instead of sparse.
    @ViewBuilder
    private func cardHeader(title: LocalizedStringKey, symbol: String, opens: SideDeckTab?) -> some View {
        if stylePreset == .graphite {
            let trailing: AnyView? = opens.map { tab in
                AnyView(Button { onOpenTab(tab) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: tab.title))
                .accessibilityLabel(Text(verbatim: tab.title)))
            }
            SideDeckCardHeader(Text(title), symbol: symbol, trailing: trailing)
        } else {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(.primary.opacity(0.82))
                Spacer(minLength: 0)
                if let opens {
                    Button { onOpenTab(opens) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: opens.title))
                    .accessibilityLabel(Text(verbatim: opens.title))
                }
            }
        }
    }

    /// GR-3: `carded: false` returns the card's body for the Graphite stat column, where the skeleton draws
    /// the one shared surface instead of stacking a card inside a card.
    @ViewBuilder
    private func card<Content: View>(title: LocalizedStringKey, symbol: String,
                                     opens: SideDeckTab? = nil,
                                     carded: Bool = true,
                                     @ViewBuilder content: () -> Content) -> some View {
        let body = VStack(alignment: .leading, spacing: 6) {
            cardHeader(title: title, symbol: symbol, opens: opens)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: stylePreset == .graphite ? 76 : 150, alignment: .topLeading)
        if carded || stylePreset != .graphite {
            body.sideDeckCard()
        } else {
            body
        }
    }
}

/// SV-6: the dashboard's 6-hour curve, extracted into its own view so the card's body stays small enough for
/// the type checker — a `GeometryReader` with inline `let`s inside a `Button` label was enough to hang it.
struct SideDeckWeatherCurve: View {
    let temperatures: [Double]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            // A flat forecast draws a flat line, and at 1.6 pt that line is indistinguishable from the card's
            // own hairline divider — the reading looked missing. Two points of accent plus a dot on every hour
            // keeps it a chart even when every hour is the same degree.
            let points = SideDeckWeatherCurveGeometry.points(in: geo.size, temperatures: temperatures)
            ZStack(alignment: .topLeading) {
                Path { path in
                    for (index, point) in points.enumerated() {
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    Circle()
                        .fill(accent)
                        .frame(width: 3.5, height: 3.5)
                        .position(point)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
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
