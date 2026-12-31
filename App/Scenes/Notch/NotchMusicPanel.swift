import AppKit
import SwiftUI

/// Left card of the full notch skin when music is the winning activity or nothing is active: album art,
/// title / artist, a thin progress bar (no time readout), and the transport row. Idle shows
/// "Not Playing" with a quick-actions row instead of the progress bar.
struct NotchMusicPanel: View {
    @ObservedObject var feed: LiveActivityFeed
    @ObservedObject private var lyricsStore = LyricsStore.shared
    @AppStorage(LyricsTrack.enabledKey) private var lyricsAllowed = false
    @AppStorage(LyricsPresentation.modeKey) private var lyricsModeRaw = LyricsViewMode.off.rawValue
    @AppStorage(LyricsPresentation.offsetKey) private var lyricsOffset = 0.0

    /// Provider consent and the chosen presentation are separate: turning lyrics off keeps the consent,
    /// and the mode remembers where the listener left it.
    private var lyrics: LyricsPresentation {
        LyricsPresentation(mode: LyricsViewMode.stored(lyricsModeRaw), offset: lyricsOffset)
    }

    private var showsLyrics: Bool { lyricsAllowed && lyrics.showsLyrics }
    @State private var showQueuePopover = false
    @State private var upcomingQueue: [NowPlayingQueueItem] = []
    @AppStorage(NotchTransportControl.defaultsKey) private var transportRaw = NotchTransportControl.initialRaw
    @AppStorage(NotchSkipStep.defaultsKey) private var skipStepRaw = NotchSkipStep.defaultValue.rawValue
    @AppStorage(PlayerPresentation.defaultsKey) private var playerVariantRaw = PlayerVariant.standard.rawValue
    @ObservedObject private var queueFetcher = MusicQueueFetcher.shared
    /// AUD-2/AUD-3: discovery lives while the card is on screen and stops with it; AUD-3 draws the
    /// source pill and secondary strip from the same registry, with no timer of its own.
    @ObservedObject private var audioSessions = AudioSessionsCoordinator.shared
    var isIdle = false
    var compact = false
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artworkSize: CGFloat { NotchLayoutSpec.albumArtSize }
    private var skipStep: NotchSkipStep { .resolved(skipStepRaw) }
    private var playerVariant: PlayerVariant { .stored(playerVariantRaw) }

    /// The artwork's reduced colour, or the generated sleeve's primary when the art is missing.
    private func accent(_ state: NowPlayingState) -> Color {
        if let cached = ArtworkAccentCache.accent(for: state.artworkData) {
            return Color(red: cached.red, green: cached.green, blue: cached.blue)
        }
        guard !(state.title ?? "").isEmpty else { return .white }
        let fallback = MissingArtwork(state: state).primary
        return Color(red: fallback.r, green: fallback.g, blue: fallback.b)
    }

    var body: some View {
        let state = feed.nowPlayingState
        // A player we may not read says so, instead of the card claiming nothing is playing (Phase 45).
        let unreadable = isIdle ? feed.playerAccess.unreadableMessage : nil
        let audioMix = AudioMixerPresentation(registry: audioSessions.registry, soloID: audioSessions.soloedID)
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                art(isIdle ? nil : state.artworkData, isPlaying: !isIdle && state.isPlaying)
            }
            VStack(alignment: .leading, spacing: 6) {
                if isIdle {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(unreadable ?? "Not Playing").font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1)
                        if unreadable == nil {
                            Text("Play something to see it here").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        } else {
                            Button("Open System Settings") {
                                if let url = PlayerAccess.automationSettingsURL { NSWorkspace.shared.open(url) }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    transport(state)
                    NotchQuickActions()
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            if showsLyrics && lyrics.mode == .lyricOnly {
                                let lines = currentLyrics(state)
                                if lines.isEmpty {
                                    (lyricStatusText(state) ?? Text(verbatim: state.title ?? ""))
                                        .font(.system(size: compact ? 13 : 15, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.primary.opacity(surface.secondaryInkOpacity))
                                        .lineLimit(compact ? 2 : 1)
                                } else {
                                    TimelineView(.periodic(from: .now, by: state.isPlaying ? 1 : 3600)) { context in
                                        let elapsed = (state.progress(at: context.date) ?? 0) * (state.duration ?? 0)
                                        LyricWindow(lines: lines, elapsed: elapsed, presentation: lyrics,
                                                    surface: surface,
                                                    size: compact ? 2 : 3, font: compact ? 12 : 15, activeFont: compact ? 13 : 16.5)
                                    }
                                }
                            } else {
                            if !compact {
                                if playerVariant == .standard {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(state.isPlaying ? accent(state) : Color.orange)
                                            .frame(width: 5, height: 5)
                                        Text(verbatim: state.isPlaying ? "PLAYING" : "PAUSED")
                                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(state.isPlaying ? accent(state) : Color.orange)
                                    }
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill((state.isPlaying ? accent(state) : Color.orange).opacity(0.16)))
                                } else {
                                    // Phase 7.3: the richer variants trade the state badge for the facts the
                                    // player actually publishes (remaining time, owning app, known queue).
                                    TimelineView(.periodic(from: .now, by: state.isPlaying ? 1 : 3600)) { context in
                                        Text(verbatim: statsText(state, at: context.date))
                                            .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.6))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                }
                            }
                            // NP-3: a still title that shrinks before it truncates. The marquee started
                            // scrolling after 1.2 s, so every capture clipped the title on both edges.
                            Text(verbatim: state.title ?? "")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(compact ? 2 : 1)
                                .minimumScaleFactor(0.8)
                            Text(verbatim: artistLine(state))
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                            }
                        }
                                        .opensSourceApp(state.bundleIdentifier)
                        Spacer(minLength: 0)
                        MusicEqualizerBars(isActive: state.isPlaying && !reduceMotion, tint: accent(state))
                            .frame(width: 22, height: 18)
                    }
                    if let pill = audioMix.pill {
                        AudioSourcePill(pill: pill) { audioSessions.cyclePrimary() }
                    }
                    Spacer(minLength: 0)
                    progress(state)
                    if !compact, !audioMix.rows.isEmpty {
                        SecondaryAudioStrip(rows: audioMix.rows, overflowCount: audioMix.overflowCount,
                                            onPin: { audioSessions.pin($0) },
                                            onMute: { audioSessions.toggleMute($0) },
                                            onVolume: { audioSessions.setVolume($1, for: $0) })
                    }
                    transport(state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(minHeight: compact ? 104 : NotchLayoutSpec.albumArtSize, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .onAppear {
            refreshQueueIfNeeded(state)
            // AUD-2/AUD-3: discovery runs only while this card is on screen and stops with it.
            audioSessions.acquire()
        }
        .onDisappear { audioSessions.release() }
        .onChange(of: state.title) { _, _ in refreshQueueIfNeeded(state) }
        .onChange(of: queueFetcher.upcoming) { _, upcoming in
            upcomingQueue = upcoming.map {
                NowPlayingQueueItem(id: $0.id, title: $0.title, artist: $0.artist ?? "")
            }
        }
        .background {
            let cardShape = RoundedRectangle(cornerRadius: NotchDesignSpec.cardCornerRadius, style: .continuous)
            ZStack {
                if !isIdle, playerVariant == .coverShelf, let data = state.artworkData, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .blur(radius: 22).opacity(0.45)
                        .allowsHitTesting(false)
                }
                if !isIdle {
                    // Fill the full outer card bounds and fade out before all edges so the wash never leaves a hard rectangular seam.
                    LinearGradient(
                        colors: [accent(state).opacity(compact ? 0.34 : 0.28), accent(state).opacity(0.08), .clear],
                        startPoint: compact ? .topLeading : .leading,
                        endPoint: compact ? .bottomTrailing : .trailing
                    )
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.6), value: state.artworkData?.count)
                }
            }
            .padding(-NotchDesignSpec.cardPadding)
            .clipShape(cardShape)
        }
    }

    /// The player's own artwork when it hands one over; the vinyl otherwise, spinning only while the
    /// track is playing (Phase 43 — it used to be a static note glyph either way).
    @ViewBuilder
    private func art(_ data: Data?, isPlaying: Bool) -> some View {
        let artState = isIdle ? NowPlayingState(isPlaying: false) : feed.nowPlayingState
        let glow: Color = {
            if let cached = ArtworkAccentCache.accent(for: data) {
                return Color(red: cached.red, green: cached.green, blue: cached.blue)
            }
            if isIdle { return .black }
            let primary = MissingArtwork(state: artState).primary
            return Color(red: primary.r, green: primary.g, blue: primary.b)
        }()
        let size = artworkSize
        if playerVariant == .vinyl {
            VinylArtwork(state: artState, data: data, isPlaying: isPlaying, glow: glow, size: size)
                .opensSourceApp(isIdle ? nil : feed.nowPlayingState.bundleIdentifier)
        } else {
            Group {
                if let data, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    MissingArtworkView(state: artState, isPlaying: isPlaying)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: NotchLayoutSpec.albumArtCorner, style: .continuous))
            .shadow(color: glow.opacity(0.55), radius: 12, y: 3)
            .opensSourceApp(isIdle ? nil : feed.nowPlayingState.bundleIdentifier)
        }
    }

    @ViewBuilder
    private func progress(_ state: NowPlayingState) -> some View {
        // Ticks once a second only while the bar can move. A paused track draws the same fraction
        // every second, and each tick re-laid out the open notch for nothing.
        TimelineView(.periodic(from: .now, by: state.isPlaying ? 1 : 3600)) { context in
            let fraction = state.progress(at: context.date) ?? 0
            let duration = state.duration ?? 0
            let elapsed = fraction * duration
            let lyricLines = showsLyrics && !compact && lyrics.mode == .songAndLyric
                ? lyricsStore.lines(for: state) : []
            VStack(alignment: .leading, spacing: 3) {
                if !lyricLines.isEmpty {
                    LyricWindow(lines: lyricLines, elapsed: elapsed, presentation: lyrics, surface: surface, size: 2, font: 9, activeFont: 10.5)
                } else if lyrics.mode == .songAndLyric, showsLyrics, let status = lyricStatusText(state) {
                    status
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(verbatim: Self.clock(elapsed)).frame(minWidth: 30, alignment: .trailing)
                    MusicScrubBar(progress: fraction, duration: duration, trackHeight: 4, tint: accent(state),
                                  onSeek: { feed.seek(to: $0) })
                    Text(verbatim: duration > 0 ? "-" + Self.clock(max(0, duration - elapsed)) : "–:––").frame(minWidth: 30, alignment: .leading)
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
            .onAppear {
                if showsLyrics { lyricsStore.loadIfNeeded(for: state) }
            }
            .onChange(of: LyricsRecording(state)) { _, _ in
                if showsLyrics { lyricsStore.loadIfNeeded(for: state) }
            }
        }
    }

    /// The card's facts line: only values the player and the shared queue fetcher actually returned.
    private func statsText(_ state: NowPlayingState, at now: Date) -> String {
        let elapsed = (state.progress(at: now) ?? 0) * (state.duration ?? 0)
        let facts = PlayerStats.make(
            state: state,
            elapsed: elapsed,
            lyrics: lyricsStore.state(for: state),
            upNextCount: queueFetcher.upcoming.count
        )
        var parts: [String] = []
        if let remaining = facts.remaining {
            parts.append(String(localized: "Remaining") + " " + Self.clock(remaining))
        }
        if let source = facts.sourceName { parts.append(source) }
        if facts.hasUpNext {
            parts.append(String(localized: "Upcoming") + " " + String(facts.upNextCount))
        }
        return parts.joined(separator: " · ")
    }

    /// Compact cards have one line for artist; the remaining time rides on it so the stat is still
    /// visible in the home overview, where the variants render too.
    private func artistLine(_ state: NowPlayingState) -> String {
        let artist = state.artist ?? ""
        guard let duration = state.duration, duration > 0 else { return artist }
        let elapsed = (state.progress(at: Date()) ?? 0) * duration
        let clock = Self.clock(max(0, duration - elapsed))
        return artist.isEmpty ? clock : artist + " · " + clock
    }

    private func refreshQueueIfNeeded(_ state: NowPlayingState) {
        guard playerVariant == .coverShelf else { return }
        queueFetcher.refreshIfNeeded(appName: state.appName, currentTitle: state.title)
    }

    private func currentLyrics(_ state: NowPlayingState) -> [LyricsLine] {
        lyricsStore.lines(for: state)
    }

    /// Why there is no lyric text yet: searching, nothing published, or a failed lookup. `nil` when
    /// there is text to draw or lyrics are off.
    private func lyricStatusText(_ state: NowPlayingState) -> Text? {
        guard showsLyrics else { return nil }
        switch lyricsStore.state(for: state) {
        case .searching: return Text("Searching…")
        case .notFound: return Text("No lyrics found")
        case .unavailable: return Text("Lyrics Unavailable")
        case .unsynced: return Text("Unsynced Lyrics")
        case .synced, .idle: return nil
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func transport(_ state: NowPlayingState) -> some View {
        ViewThatFits(in: .horizontal) {
            transportRow(state: state, spacing: compact ? 10 : 14)
            transportRow(state: state, spacing: 5)
        }
        .frame(maxWidth: .infinity)
    }

    private func transportRow(state: NowPlayingState, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            // Always available: Spotify, browsers and other players often report no mode at all.
            // An unreported mode reads as off, and the tap still sends the shuffle command.
            if MediaTransportControls.showsModes(isIdle: isIdle) {
                let isShuffled = MediaTransportControls.isShuffled(state.shuffleMode)
                Button { feed.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isShuffled ? accent(state) : .white.opacity(0.6))
                        .frame(width: 18, height: 24)
                }
                .help(Text("Shuffle"))
                .accessibilityLabel(Text("Shuffle"))
                .accessibilityAddTraits(isShuffled ? .isSelected : [])
            }
            ForEach(NotchTransportControl.decode(transportRaw)) { control in
                transportButton(control, state: state)
            }
            if MediaTransportControls.showsModes(isIdle: isIdle) {
                let repeatMode = MediaTransportControls.repeatMode(state.repeatMode)
                Button { feed.cycleRepeat() } label: {
                    Image(systemName: repeatMode.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(repeatMode != .off ? accent(state) : .white.opacity(0.6))
                        .frame(width: 18, height: 24)
                }
                .help(Text(verbatim: repeatMode.title))
                .accessibilityLabel(Text(verbatim: repeatMode.title))
                .accessibilityAddTraits(repeatMode != .off ? .isSelected : [])
            }
            if !compact {
                Button {
                    showQueuePopover.toggle()
                    if showQueuePopover {
                        queueFetcher.refreshIfNeeded(appName: state.appName, currentTitle: state.title)
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(showQueuePopover ? 1.0 : 0.6))
                }
                .popover(isPresented: $showQueuePopover) {
                    NotchQueuePopoverView(queue: $upcomingQueue)
                }
                LyricsModeMenu(presentation: lyrics, isAllowed: lyricsAllowed, tint: accent(state))
                PlayerVariantMenu(variant: playerVariant)
                AudioOutputMenu {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Moves the position by whole skip steps, clamped inside the track.
    private func skip(_ direction: Double, state: NowPlayingState) {
        guard let duration = state.duration, let progress = state.progress(at: Date()) else { return }
        feed.seek(to: min(duration, max(0, progress * duration + direction * skipStep.seconds)))
    }

    private func transportButton(_ control: NotchTransportControl, state: NowPlayingState) -> some View {
        let isPrimary = control == .playPause
        let isPlaying = state.isPlaying && !isIdle
        let step = skipStep
        return Button {
            switch control {
            case .previous: feed.previousTrack()
            case .playPause: feed.togglePlayPause()
            case .next: feed.nextTrack()
            case .backward, .forward:
                skip(control == .backward ? -1 : 1, state: state)
            }
        } label: {
            Image(systemName: isPrimary && isPlaying ? "pause.fill" : control.symbol(step: step))
                .font(.system(size: isPrimary ? 14 : 13, weight: isPrimary ? .bold : .medium))
                .frame(width: isPrimary ? 30 : 16, height: 30)
                .background {
                    if isPrimary {
                        Circle().fill(Color.white.opacity(0.16))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    }
                }
        }
        .disabled((control == .backward || control == .forward) && state.progress(at: Date()) == nil)
        .help(Text(verbatim: isPrimary ? (isPlaying ? String(localized: "Pause") : String(localized: "Play")) : control.title(step: step)))
        .accessibilityLabel(Text(verbatim: isPrimary ? (isPlaying ? String(localized: "Pause") : String(localized: "Play")) : control.title(step: step)))
    }

}

/// AUD-3: a small capsule naming the app that owns the card and how many apps are making sound.
/// Pressing it switches the card to the next stream in the registry's own order.
private struct AudioSourcePill: View {
    let pill: AudioMixerPresentation.Pill
    let onSwitch: () -> Void

    var body: some View {
        Button(action: onSwitch) {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 8.5, weight: .bold))
                Text(verbatim: pill.sourceName)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(verbatim: "· \(pill.streamCount)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.14)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(Text("Switch Audio Source"))
        .accessibilityLabel(Text(verbatim: "\(String(localized: "Switch Audio Source")): \(pill.sourceName)"))
        .accessibilityValue(Text(verbatim: "\(pill.streamCount)"))
    }
}

/// AUD-3: one compact row per secondary stream — app, what it is playing, level and mute. Pressing
/// the name makes that stream the card's primary. Drawn only while the music card is on screen.
private struct SecondaryAudioStrip: View {
    let rows: [AudioMixerPresentation.Row]
    let overflowCount: Int
    let onPin: (String) -> Void
    let onMute: (String) -> Void
    let onVolume: (String, Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Circle()
                        .fill(row.isPlaying ? Color.green : Color.white.opacity(0.35))
                        .frame(width: 5, height: 5)
                    Button { onPin(row.id) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: row.appName)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if row.title != row.appName {
                                Text(verbatim: row.title)
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(Text("Switch Audio Source"))
                    .accessibilityLabel(Text(verbatim: row.appName))
                    Spacer(minLength: 0)
                    Slider(value: Binding(get: { row.volume }, set: { onVolume(row.id, $0) }), in: 0...1)
                        .controlSize(.mini)
                        .frame(width: 56)
                        .accessibilityLabel(Text("Volume"))
                    Button { onMute(row.id) } label: {
                        Image(systemName: row.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(row.isMuted ? Color.orange : Color.white.opacity(0.7))
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: row.isMuted ? String(localized: "Muted") : String(localized: "Mute Audio")))
                    .accessibilityLabel(Text(verbatim: row.isMuted ? String(localized: "Muted") : String(localized: "Mute Audio")))
                }
            }
            if overflowCount > 0 {
                Text(verbatim: "+\(overflowCount)")
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Audio Sources"))
    }
}

/// Dedicated full-width Music page (split from Calendar): full-width player card with optional
/// synchronized LRC lyrics & audio output companion panel.
struct NotchMusicPageView: View {
    @ObservedObject var feed: LiveActivityFeed
    var compact = false
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    @AppStorage(LyricsTrack.enabledKey) private var lyricsAllowed = false
    @AppStorage(LyricsPresentation.modeKey) private var lyricsModeRaw = LyricsViewMode.off.rawValue
    @AppStorage(LyricsPresentation.offsetKey) private var lyricsOffset = 0.0

    private var presentation: LyricsPresentation {
        LyricsPresentation(mode: LyricsViewMode.stored(lyricsModeRaw), offset: lyricsOffset)
    }

    var body: some View {
        let state = feed.nowPlayingState
        let isIdle = (state.title ?? "").isEmpty
        if !compact, lyricsAllowed, presentation.mode == .expanded {
            ExpandedLyricsPage(feed: feed, presentation: presentation, surface: surface)
        } else {
            // NP-3: one full-width player. The 175 pt companion squeezed the title and, when only the
            // output picker filled it, drew an almost-empty card; the output menu already lives in transport.
            NotchMusicPanel(feed: feed, isIdle: isIdle, compact: compact, surface: surface)
                .padding(NotchDesignSpec.cardPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .notchCard()
        }
    }
}

/// Phase 7.3 — the cover as a record. Real artwork when the player hands one over; the shipped
/// `TurntableView` glyph otherwise. It turns only while the track plays, and never with Reduce Motion.
private struct VinylArtwork: View {
    let state: NowPlayingState
    let data: Data?
    let isPlaying: Bool
    let glow: Color
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation: Double = 0

    var body: some View {
        ZStack {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(Color(white: 0.12))
                MissingArtworkView(state: state, isPlaying: isPlaying, labelOnly: true)
                    .frame(width: size * 0.42, height: size * 0.42)
                    .clipShape(Circle())
            }
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .stroke(Color.black.opacity(0.25), lineWidth: 0.5)
                    .padding(CGFloat(index) * 6 + size * 0.08)
            }
            Circle().fill(Color.black.opacity(0.55)).frame(width: size * 0.16, height: size * 0.16)
            Circle().fill(Color.black).frame(width: size * 0.05, height: size * 0.05)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: glow.opacity(0.55), radius: 12, y: 3)
        .rotationEffect(.degrees(rotation))
        .animation(isPlaying && !reduceMotion
                   ? Animation.linear(duration: 8).repeatForever(autoreverses: false)
                   : .default,
                   value: isPlaying)
        .onChange(of: isPlaying) { playing in
            if playing, !reduceMotion {
                rotation += 360
            }
        }
        .accessibilityHidden(true)
    }
}

/// Standard / Vinyl / Cover Shelf, persisted. Matches the lyric menu's shape: a checkmark on the
/// current choice, plain labels otherwise.
private struct PlayerVariantMenu: View {
    let variant: PlayerVariant

    var body: some View {
        Menu {
            ForEach(PlayerVariant.allCases) { candidate in
                Button {
                    PlayerPresentation(variant: candidate).save()
                } label: {
                    if candidate == variant {
                        Label { Text(verbatim: Self.title(candidate)) } icon: { Image(systemName: "checkmark") }
                    } else {
                        Text(verbatim: Self.title(candidate))
                    }
                }
            }
        } label: {
            Image(systemName: "square.on.square")
                .font(.system(size: 12))
                .foregroundStyle(variant == .standard ? .white.opacity(0.6) : .white)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("Player Style"))
        .accessibilityLabel(Text("Player Style"))
    }

    private static func title(_ variant: PlayerVariant) -> String {
        switch variant {
        case .standard: return String(localized: "Standard")
        case .vinyl: return String(localized: "Vinyl")
        case .coverShelf: return String(localized: "Cover Shelf")
        }
    }
}

/// Phase 7.2 — Lyric Only / Song + Lyric / Expanded on the same provider consent and cache.
private struct LyricWindow: View {
    let lines: [LyricsLine]
    let elapsed: TimeInterval
    let presentation: LyricsPresentation
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    var size = 2
    var font: CGFloat = 9
    var activeFont: CGFloat = 10.5

    var body: some View {
        let style = LyricSurfaceStyle.load()
        let scale = CGFloat(style.fontSize / 13.0)
        let window = presentation.window(in: lines, at: elapsed, size: size)
        let active = presentation.activeLine(in: lines, at: elapsed)?.text
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(window.enumerated()), id: \.offset) { _, line in
                let isActive = line.text == active
                Text(verbatim: line.text)
                    .font(.system(size: (isActive ? activeFont : font) * scale,
                                  weight: isActive ? .semibold : .regular, design: .rounded))
                    .foregroundStyle(isActive ? Color.primary.opacity(surface.primaryInkOpacity) : Color.primary.opacity(surface.tertiaryInkOpacity))
                    .lineLimit(1)
            }
        }
        .frame(width: CGFloat(style.width))
        .opacity(style.opacity)
        .allowsHitTesting(!style.clickThrough)
    }
}

/// The lyric presentation picker plus the listener's timing offset. Earlier/Later are half-second
/// steps; Reset clears the offset without changing the mode.
private struct LyricsModeMenu: View {
    let presentation: LyricsPresentation
    let isAllowed: Bool
    let tint: Color

    var body: some View {
        Menu {
            ForEach(LyricsViewMode.allCases) { mode in
                Button {
                    presentation.withMode(mode).save()
                } label: {
                    if mode == presentation.mode {
                        Label { Text(verbatim: Self.title(mode)) } icon: { Image(systemName: "checkmark") }
                    } else {
                        Text(verbatim: Self.title(mode))
                    }
                }
            }
            Divider()
            Button("Sync Earlier") { presentation.shifted(bySteps: -1).save() }
            Button("Sync Later") { presentation.shifted(bySteps: 1).save() }
            Button("Reset Sync") { LyricsPresentation(mode: presentation.mode, offset: 0).save() }
        } label: {
            Image(systemName: "quote.bubble.fill")
                .font(.system(size: 12))
                .foregroundStyle(presentation.showsLyrics ? tint : .white.opacity(0.55))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!isAllowed)
        .help(Text("Lyrics"))
    }

    private static func title(_ mode: LyricsViewMode) -> String {
        switch mode {
        case .off: return String(localized: "Lyrics Off")
        case .songAndLyric: return String(localized: "Song + Lyric")
        case .lyricOnly: return String(localized: "Lyric Only")
        case .expanded: return String(localized: "Expanded")
        }
    }
}

/// The full page: a slim player row and the whole lyric list, scrolled to the active line once a second.
struct ExpandedLyricsPage: View {
    @ObservedObject var feed: LiveActivityFeed
    let presentation: LyricsPresentation
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    var isFloating = false
    @ObservedObject private var lyricsStore = LyricsStore.shared

    var body: some View {
        let state = feed.nowPlayingState
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ExpandedArtwork(state: state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: state.title ?? "Not Playing")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary.opacity(surface.primaryInkOpacity)).lineLimit(1)
                    Text(verbatim: state.artist ?? "")
                        .font(.system(size: 10.5)).foregroundStyle(.primary.opacity(surface.secondaryInkOpacity)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if presentation.offset != 0 {
                    Text(verbatim: String(format: "%+.1fs", presentation.offset))
                        .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary.opacity(surface.tertiaryInkOpacity))
                }
                Button { feed.togglePlayPause() } label: {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.primary.opacity(surface.primaryInkOpacity))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(state.isPlaying ? "Pause" : "Play"))
                if !isFloating {
                    Button { LyricsWindowController.shared.show() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary.opacity(surface.secondaryInkOpacity))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Floating Lyrics"))
                    .accessibilityLabel(Text("Floating Lyrics"))
                }
            }

            ExpandedLyricList(state: state, presentation: presentation, surface: surface)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: CGFloat(LyricSurfaceStyle.load().width))
        .opacity(LyricSurfaceStyle.load().opacity)
        .allowsHitTesting(!LyricSurfaceStyle.load().clickThrough)
        .padding(NotchDesignSpec.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchCard()
        .onAppear { lyricsStore.loadIfNeeded(for: state) }
        .onChange(of: LyricsRecording(state)) { _, _ in
            lyricsStore.loadIfNeeded(for: state)
        }
    }
}

private struct ExpandedArtwork: View {
    let state: NowPlayingState
    var body: some View {
        Group {
            if let data = state.artworkData, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                MissingArtworkView(state: state)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private struct ExpandedLyricList: View {
    let state: NowPlayingState
    let presentation: LyricsPresentation
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    @ObservedObject private var lyricsStore = LyricsStore.shared

    private var emptyStateText: String {
        switch lyricsStore.state(for: state) {
        case .searching: return String(localized: "Searching…")
        case .notFound: return String(localized: "No lyrics found")
        case .unavailable: return String(localized: "Lyrics Unavailable")
        case .unsynced: return String(localized: "Unsynced Lyrics")
        case .synced, .idle: return String(localized: "No lyrics available")
        }
    }

    var body: some View {
        let lines = lyricsStore.lines(for: state)
        TimelineView(.periodic(from: .now, by: state.isPlaying ? 1 : 3600)) { context in
            let elapsed = (state.progress(at: context.date) ?? 0) * (state.duration ?? 0)
            let activeIndex = LyricTimelineMatcher.activeIndex(in: lines, at: presentation.adjusted(elapsed))
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        if lines.isEmpty {
                            Text(verbatim: emptyStateText)
                                .font(.system(size: 10)).foregroundStyle(.primary.opacity(surface.secondaryInkOpacity))
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Text(verbatim: line.text)
                                .font(.system(size: index == activeIndex ? 12 : 10.5,
                                              weight: index == activeIndex ? .semibold : .regular, design: .rounded))
                                .foregroundStyle(index == activeIndex ? Color.primary.opacity(surface.primaryInkOpacity) : Color.primary.opacity(surface.tertiaryInkOpacity))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                }
                .onChange(of: activeIndex) { _, index in
                    guard let index else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
    }
}

/// Left half when something other than music is winning (timer, focus, stopwatch, countdown, clock):
/// the activity's glyph, label and value, large.
struct NotchActivityPanel: View {
    let activity: LiveActivity
    private let services = ProductivityServices.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: LiveIslandStyle.symbolName(for: activity.kind))
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(LiveIslandStyle.tint(for: activity.kind))
                .frame(width: NotchLayoutSpec.albumArtSize, height: NotchLayoutSpec.albumArtSize)
                .background(RoundedRectangle(cornerRadius: NotchLayoutSpec.albumArtCorner, style: .continuous).fill(Color.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                LiveIslandStyle.labelText(for: activity.kind).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                if let value = LiveIslandStyle.valueText(for: activity) {
                    value.font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                }
                controls
            }
            Spacer(minLength: 0)
        }
        .frame(height: NotchLayoutSpec.albumArtSize)
    }
}

extension NotchActivityPanel {
    /// Pause/resume and stop for the activities KatiKati owns; the event countdown has nothing to control.
    @ViewBuilder fileprivate var controls: some View {
        switch activity.kind {
        case .focus: controlRow(toggle: { services.focus.toggle() }, stop: { services.focus.reset() })
        case .timer: controlRow(toggle: { services.timer.toggle() }, stop: { services.timer.reset() })
        case .stopwatch: controlRow(toggle: { services.stopwatch.toggle() }, stop: { services.stopwatch.reset() })
        default: EmptyView()
        }
    }

    private func controlRow(toggle: @escaping () -> Void, stop: @escaping () -> Void) -> some View {
        HStack(spacing: 18) {
            Button(action: toggle) { Image(systemName: "playpause.fill").font(.system(size: 16)) }
            Button(action: stop) { Image(systemName: "stop.fill").font(.system(size: 16)) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.top, 4)
    }
}

/// Idle extras under the Now Playing placeholder (instead of a clock): start a Pomodoro or a 5-minute
/// timer. (Volume lives in the header's right cluster.)
struct NotchQuickActions: View {
    private let services = ProductivityServices.shared

    var body: some View {
        HStack(spacing: 8) {
            chip("timer", Text("Timer")) { services.timer.set(seconds: 300); services.timer.toggle() }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
    }

    private func chip(_ symbol: String, _ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11))
                title.font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Queue Popover & Detachable Floating Player (Slice 2.4)

struct NotchQueuePopoverView: View {
    @Binding var queue: [NowPlayingQueueItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "Playing Next")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
            if queue.isEmpty {
                Text(verbatim: "No upcoming tracks")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 8)
            } else {
                ForEach(queue) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            if !item.artist.isEmpty {
                                Text(verbatim: item.artist)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                queue = NowPlayingQueueReorderPlan.promoteTrackToTop(in: queue, id: item.id)
                            }
                        } label: {
                            Image(systemName: "arrow.up.to.line")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help("Promote to top of queue")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(10)
        .frame(width: 180)
    }
}

/// Phase 7.2 / Tear-Off — Floating Lyrics panel hosting the shared `ExpandedLyricsPage` with
/// click-through support and dock-back handoff via `PresenterHandoffStack`.
// INPUT-HYGIENE: INTERACTIVE
@MainActor
final class LyricsWindowController: NSObject, NSWindowDelegate {
    static let shared = LyricsWindowController()
    private var window: NSPanel?
    private let presenter = UUID()
    private(set) var handoff = PresenterHandoffStack()
    var isClickThrough = false {
        didSet { window?.ignoresMouseEvents = isClickThrough }
    }

    func show() {
        if window == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 240),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            w.title = String(localized: "Floating Lyrics")
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.hidesOnDeactivate = false
            w.backgroundColor = NSColor(white: SideDeckGraphite.panel, alpha: 0.96)
            w.contentView = NSHostingView(rootView: FloatingLyricsRootView(onDockBack: { [weak self] in
                self?.dockBack()
            }))
            w.setFrameAutosaveName("KatiKatiFloatingLyrics")
            w.center()
            window = w
        }
        window?.ignoresMouseEvents = isClickThrough
        window?.makeKeyAndOrderFront(nil)
        handoff.present(presenter, takeOver: true)
    }

    func hide() {
        window?.orderOut(nil)
        handoff.dismiss(presenter)
    }

    func dockBack() {
        hide()
        AppDelegate.shared?.openNotchPage(.audioDeck)
    }

    func windowWillClose(_ notification: Notification) {
        handoff.dismiss(presenter)
    }
}

private struct FloatingLyricsRootView: View {
    let onDockBack: () -> Void
    @AppStorage(LyricsPresentation.modeKey) private var modeRaw = LyricsViewMode.expanded.rawValue
    @AppStorage(LyricsPresentation.offsetKey) private var offset = 0.0

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Spacer()
                Button { onDockBack() } label: {
                    Label("Dock Back", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            ExpandedLyricsPage(
                feed: LiveActivityFeed.shared,
                presentation: LyricsPresentation(mode: LyricsViewMode(rawValue: modeRaw) ?? .expanded, offset: offset),
                isFloating: true
            )
        }
        .padding(8)
        .preferredColorScheme(.dark)
    }
}
