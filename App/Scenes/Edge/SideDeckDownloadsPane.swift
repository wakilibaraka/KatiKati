import AppKit
import SwiftUI

// SD-3a: the deck's Downloads & Torrents pane, moved out of the notch (it wore `.notchCard()` there and read
// as a notch page sitting inside the deck). Two cards: browser/direct in-flight transfers, and the torrent
// and link ingestion hub. The bento reskin lands in SD-4; this move changes ownership and surface only.

struct SideDeckDownloadsPane: View {
    @ObservedObject var feed: LiveActivityFeed
    let columnCount: Int
    @ObservedObject private var downloadService = DownloadManagerService.shared

    @State private var inputURLText: String = ""
    @State private var inputError: String? = nil
    @State private var successToast: String? = nil

    // SD-5: the URL resolver is opt-in and owner-supplied — a yt-dlp they installed, or an endpoint they host.
    @AppStorage(MediaResolveService.enabledKey) private var resolverEnabled = false
    @AppStorage(MediaResolveService.toolKey) private var resolverTool = ""
    @ObservedObject private var resolver = MediaResolveService.shared
    @State private var resolveQuality: MediaQuality = .best
    @State private var resolveMute = false
    @State private var resolveName = ""

    @Environment(\.sideDeckStyle) private var stylePreset

    var body: some View {
        Group {
            if stylePreset == .graphite {
                SideDeckPageSkeleton(wide: columnCount > 1, hero: { throughputHero }, strip: { transferStrip },
                    main: { cardABrowserDownloads },
                    cards: [
                        AnyView(torrentContent.padding(SideDeckGraphite.cardPadding)
                            .frame(maxWidth: .infinity, alignment: .topLeading)),
                        AnyView(resolverContent.padding(SideDeckGraphite.cardPadding)
                            .frame(maxWidth: .infinity, alignment: .leading))
                    ])
            } else {
        let layout = columnCount > 1 ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        ScrollView {
            VStack(spacing: 12) {
                layout {
                    cardABrowserDownloads
                    cardBTorrentIngestion
                }
                resolverBar
            }
            .padding(2)
        }
            }
        }
        .onAppear {
            downloadService.retain()
        }
        .onDisappear {
            downloadService.release()
        }
    }

    // MARK: - GR-2: hero + strip

    private var activeItems: [DownloadItem] {
        downloadService.items.filter { !$0.state.isTerminal }
    }

    /// The page's primary reading: what the machine is pulling right now, and how many transfers that is.
    private var throughputHero: some View {
        let active = activeItems
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "DOWNLOADING")
                        .font(SideDeckGraphite.eyebrowFont)
                        .foregroundStyle(.secondary)
                    Text(verbatim: DownloadItem.formatBytes(downloadService.aggregateDownloadBps) + "/s")
                        .font(SideDeckGraphite.heroFont(wide: columnCount > 1))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: "ACTIVE")
                        .font(SideDeckGraphite.eyebrowFont)
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(active.count)")
                        .font(SideDeckGraphite.valueFont)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 4)
            if let first = active.first {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: first.name).font(.system(size: 11)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(verbatim: first.formattedSizeProgress)
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    ProgressView(value: first.totalBytes > 0
                                 ? Double(first.bytesDownloaded) / Double(first.totalBytes) : 0)
                        .progressViewStyle(.linear)
                }
            } else {
                Text(verbatim: "No Active Transfers")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    /// The strip: the transfers themselves, one hairline-separated cell each, capped to what a strip can hold.
    @ViewBuilder private var transferStrip: some View {
        let active = Array(downloadService.items.sorted { $0.addedAt > $1.addedAt }.prefix(columnCount > 1 ? 5 : 3))
        SideDeckPageStrip {
            if active.isEmpty {
                SideDeckStripCell(label: Text("History"), value: Text("Nothing downloading."), showsRule: false)
            }
                ForEach(Array(active.enumerated()), id: \.element.id) { index, item in
                    SideDeckStripCell(
                        label: Text(verbatim: item.name),
                        value: Text(verbatim: item.formattedSizeProgress),
                        showsRule: index > 0
                    )
                }
        }
    }

    // MARK: - SD-5: media URL resolver (opt-in)

    private var resolverBar: some View {
        resolverContent
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
    }

    /// GR-3: the resolver body without its surface, shared with the Graphite stat column.
    private var resolverContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle(isOn: $resolverEnabled) {
                    Text(verbatim: "URL RESOLVER")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.primary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityIdentifier("SideDeckURLResolver")
                Spacer(minLength: 0)
                if resolverEnabled {
                    Button {
                        resolver.resolve(url: resolveTarget, options: resolveOptions)
                    } label: {
                        if resolver.isResolving {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(verbatim: "Resolve")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(resolver.isResolving || !resolveTargetIsValid)
                }
            }
            if resolverEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    TextField(toolPrompt, text: $resolverTool)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .frame(maxWidth: 280)

                    HStack {
                        Menu {
                            ForEach(MediaQuality.allCases, id: \.self) { quality in
                                Button(quality.label) { resolveQuality = quality }
                            }
                        } label: {
                            Text(verbatim: resolveQuality.label)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        Toggle(isOn: $resolveMute) {
                            Text(verbatim: "MUTE")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(resolveQuality == .audio)
                    }

                    TextField(namePrompt, text: $resolveName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .frame(maxWidth: 180)
                }

                if let failure = resolver.lastFailure {
                    Text(verbatim: failure)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.orange)
                } else if let file = resolver.lastFile {
                    Text(verbatim: file.lastPathComponent)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.green)
                } else if !resolver.hasTool {
                    Text(verbatim: "Point it at a yt-dlp you installed or an endpoint you host.")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Plain `String` placeholders (a literal would become a localized key): the tool path is technical text.
    private var toolPrompt: String { "yt-dlp path or https endpoint" }
    private var namePrompt: String { "file name (optional)" }

    /// The link the resolver would use: whatever the owner typed into the pane's ingestion field.
    private var resolveTarget: URL {
        URL(string: inputURLText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? URL(string: "about:blank")!
    }

    private var resolveTargetIsValid: Bool { MediaResolver.isSupported(resolveTarget) }

    private var resolveOptions: MediaResolveOptions {
        MediaResolveOptions(quality: resolveQuality, mute: resolveMute, fileName: resolveName)
    }

    // MARK: - Card A: Browser Downloads & In-Flight Transfers

    private var cardABrowserDownloads: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: Title & Total Down Throughput
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.green)
                    Text(verbatim: "IN-FLIGHT TRANSFERS")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()
                if stylePreset != .graphite {
                // Aggregate download speed badge
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 9, weight: .bold))
                    Text(verbatim: DownloadItem.formatBytes(downloadService.aggregateDownloadBps) + "/s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(.green)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.green.opacity(0.15)))
                }
            }

            // Transfer list
            let browserItems = downloadService.items.filter { $0.type == .browser || $0.type == .directUrl }
            if browserItems.isEmpty {
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    Text(verbatim: "No Active Browser Downloads")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "Downloads from Safari or Chrome appear here live")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LazyVStack(spacing: 6) { ForEach(browserItems) { transferRow($0) } }
            }
        }
        .padding(SideDeckWidgetSize.medium.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sideDeckCard(radius: SideDeckWidgetSize.medium.radius)
    }

    @ViewBuilder
    private func transferRow(_ item: DownloadItem) -> some View {
        let torrent = item.type == .torrent
        let size = SideDeckWidgetSize.compact
        let row = VStack(alignment: .leading, spacing: size.spacing) {
            HStack(spacing: 6) {
                Image(systemName: torrent ? "bolt.fill" : fileIconName(for: item.name))
                    .foregroundStyle(.secondary)
                Text(verbatim: item.name).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 0)
                Button { downloadService.revealInFinder(id: item.id) } label: {
                    Image(systemName: "folder").accessibilityLabel(Text("Show in Finder"))
                }
                if item.state == .active || (torrent && item.state == .initializing) {
                    Button { downloadService.pause(id: item.id) } label: {
                        Image(systemName: "pause.fill").accessibilityLabel(Text("Pause"))
                    }
                } else if item.state == .paused {
                    Button { downloadService.resume(id: item.id) } label: {
                        Image(systemName: "play.fill").accessibilityLabel(Text("Resume"))
                    }
                }
                if torrent {
                    Button { downloadService.cancel(id: item.id) } label: {
                        Image(systemName: "xmark").accessibilityLabel(Text("Cancel"))
                    }
                }
            }
            .buttonStyle(.borderless)
            ProgressView(value: item.state == .completed ? 1 : item.fraction).controlSize(.small)
                .accessibilityLabel(Text(verbatim: item.formattedSizeProgress))
            HStack {
                Text(verbatim: item.formattedSizeProgress)
                Spacer(minLength: 4)
                if item.state == .active {
                    Text(verbatim: item.formattedSpeed)
                    Text(verbatim: item.formattedETA)
                } else if item.state == .completed {
                    Text("Done")
                }
            }
            .foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            if torrent, item.state == .active {
                Text(verbatim: "↑ \(DownloadItem.formatBytes(item.uploadSpeedBps))/s · \(item.seeders)S · \(item.peers)P")
                    .foregroundStyle(.secondary)
            }
            if case .failed(let reason) = item.state {
                Text(verbatim: reason).foregroundStyle(.red)
            }
        }
        .font(.caption)
        .padding(size.padding)
        // GR-3: inside a card, a transfer row is a row — not a second card stacked on the first.
        if stylePreset == .graphite {
            row.background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045)))
        } else {
            row.sideDeckCard(radius: size.radius)
        }
    }

    // MARK: - Card B: Torrent & Link Ingestion Hub

    /// GR-3: the Torrent Hub card in the legacy layout — the Graphite column wraps `torrentContent` itself.
    private var cardBTorrentIngestion: some View {
        torrentContent
            .padding(SideDeckWidgetSize.medium.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .sideDeckCard(radius: SideDeckWidgetSize.medium.radius)
    }

    private var uploadBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up")
                .font(.system(size: 9, weight: .bold))
            Text(verbatim: DownloadItem.formatBytes(downloadService.aggregateUploadBps) + "/s")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
        }
        .foregroundStyle(.cyan)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.cyan.opacity(0.15)))
    }

    /// GR-3: the Torrent Hub body without its surface, shared with the Graphite stat column.
    private var torrentContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: Title & Total Up Throughput
            if stylePreset == .graphite {
                SideDeckCardHeader(Text(verbatim: "Torrent Hub"),
                                   symbol: "point.3.connected.trianglepath.dotted",
                                   trailing: AnyView(uploadBadge))
            } else {
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.cyan)
                        Text(verbatim: "TORRENT HUB")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    uploadBadge
                }
            }

            // Input deck for magnet / direct URL paste
            inputBar

            // Feedback toast if present
            if let toast = successToast {
                Text(verbatim: toast)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            } else if let error = inputError {
                Text(verbatim: error)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.red)
                    .transition(.opacity)
            }

            // Active Torrents List
            let torrentItems = downloadService.items.filter { $0.type == .torrent }
            if torrentItems.isEmpty {
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    Text(verbatim: "No Active Torrents")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: TorrentEngine.shared.isAvailable
                         ? "Paste a magnet link or .torrent URL above"
                         : "Install aria2 to download magnet links")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LazyVStack(spacing: 6) { ForEach(torrentItems) { transferRow($0) } }
            }
        }
    }

    // MARK: - Input Bar

    private var inputBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)

                TextField(
                    String(""),
                    text: $inputURLText,
                    prompt: Text(verbatim: "Paste magnet or link")
                )
                .textFieldStyle(.plain)
                .accessibilityIdentifier("SideDeckDownloadInput")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.primary)

                if !inputURLText.isEmpty {
                    Button {
                        inputURLText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 10))
                            .foregroundStyle(.cyan)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
            )

            Button {
                submitLink()
            } label: {
                Text(verbatim: "Download")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("SideDeckDownloadSubmit")
        }
    }

    // MARK: - Helpers

    private func pasteFromClipboard() {
        if let string = NSPasteboard.general.string(forType: .string) {
            inputURLText = string.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func submitLink() {
        inputError = nil
        successToast = nil
        let text = inputURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let success = downloadService.addDownload(input: text)
        if success {
            inputURLText = ""
            successToast = "Download queued successfully"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation { successToast = nil }
            }
        } else {
            inputError = text.lowercased().hasPrefix("magnet:") && !TorrentEngine.shared.isAvailable
                ? "Install aria2 to download magnet links"
                : "Only magnet, .torrent or http(s) links can be downloaded"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                withAnimation { inputError = nil }
            }
        }
    }

    private func fileIconName(for filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "dmg", "iso", "img": return "opticaldisc.fill"
        case "zip", "tar", "gz", "7z", "bz2": return "doc.zipper"
        case "mp4", "mkv", "mov", "avi": return "film"
        case "mp3", "flac", "wav", "m4a": return "music.note"
        case "pdf": return "doc.text.fill"
        case "pkg", "app": return "shippingbox.fill"
        default: return "doc.fill"
        }
    }
}
