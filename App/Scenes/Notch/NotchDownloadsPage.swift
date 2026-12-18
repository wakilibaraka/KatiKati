import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Phase 11.3 — the notch Downloads page: one queue, two views.
///
/// Direct URLs, browser transfers, magnets and `.torrent` files all come from the shared
/// `DownloadManagerService`; each row offers only the controls its source can honour (browser rows can
/// only be revealed). Media resolver setup, advanced torrent operations and destructive removal stay in
/// the Side Deck, and the page retains the queue only while it is visible, so closing it leaves active
/// transfers running.
struct NotchDownloadsPage: View {
    @ObservedObject private var service = DownloadManagerService.shared
    @AppStorage("com.katikati.notch.downloads.view") private var paneRaw = DownloadsPaneView.downloads.rawValue
    @State private var input = ""
    @State private var rejection: String?
    @State private var engineAvailable = TorrentEngine.shared.isAvailable

    private var pane: DownloadsPaneView { DownloadsPaneView(rawValue: paneRaw) ?? .downloads }
    private var summary: DownloadsPageSummary { DownloadsPageSummary(items: service.items) }

    var body: some View {
        VStack(spacing: 6) {
            header
            inputRow
            if let rejection {
                Text(verbatim: rejection)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            }
            if pane == .torrents, !engineAvailable {
                Text(verbatim: engineUnavailableText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            }
            list
        }
        .onAppear {
            service.retain()
            engineAvailable = TorrentEngine.shared.isAvailable
        }
        .onDisappear { service.release() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Picker("View", selection: Binding(get: { pane }, set: { paneRaw = $0.rawValue })) {
                Text("Downloads").tag(DownloadsPaneView.downloads)
                Text("Torrents").tag(DownloadsPaneView.torrents)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 176)
            .accessibilityLabel(Text("View"))

            summaryView
            Spacer(minLength: 0)
            Button {
                AppDelegate.shared?.showSideDeck(.downloads)
            } label: {
                Label("Review in Side Deck", systemImage: "sidebar.right")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var summaryView: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(summary.hasActiveTransfers ? .mint : .white.opacity(0.35))
            Text(verbatim: "\(summary.activeCount)")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            Text("Active")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.5))
            if summary.downloadingBytesPerSecond > 0 {
                Text(verbatim: "↓ " + DownloadItem.formatBytes(summary.downloadingBytesPerSecond) + "/s")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.mint)
            }
            if summary.uploadingBytesPerSecond > 0 {
                Text(verbatim: "↑ " + DownloadItem.formatBytes(summary.uploadingBytesPerSecond) + "/s")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.cyan)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Active Transfers"))
    }

    // MARK: - Input

    private var inputRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.4))
                TextField("Paste magnet or link", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: .rounded))
                    .onSubmit(submit)
                Button {
                    if let string = NSPasteboard.general.string(forType: .string) {
                        input = string.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Paste"))
                .help(Text("Paste"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    )
            )

            if pane == .torrents {
                iconButton("folder", label: Text("Browse"), action: browseForTorrent)
                    .disabled(!engineAvailable)
            }

            Button(action: submit) {
                Text("Download")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
            .buttonStyle(.plain)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
        }
    }

    private func browseForTorrent() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rejection = nil
        engineAvailable = TorrentEngine.shared.isAvailable
        if !service.addTorrentFile(url) {
            rejection = engineAvailable ? "Only magnet, .torrent or http(s) links can be downloaded" : engineUnavailableText
        }
    }

    private func submit() {
        rejection = nil
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        engineAvailable = TorrentEngine.shared.isAvailable
        if service.addDownload(input: text) {
            input = ""
            return
        }
        rejection = text.lowercased().hasPrefix("magnet:") && !engineAvailable
            ? engineUnavailableText
            : "Only magnet, .torrent or http(s) links can be downloaded"
    }

    private var engineUnavailableText: String { "Install aria2 to download magnet links" }

    // MARK: - List

    private var rows: [DownloadItem] { pane.items(from: service.items) }

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 5) {
                if rows.isEmpty {
                    Text("No Active Transfers")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 18)
                } else {
                    ForEach(rows) { item in
                        row(item)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ item: DownloadItem) -> some View {
        let caps = TransferRowCapabilities.forItem(item, torrentEngineAvailable: engineAvailable)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: item.type.iconName)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 14)
                Text(verbatim: item.name)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if DownloadsPageRules.isIndeterminate(item) {
                    ProgressView().controlSize(.mini).scaleEffect(0.65)
                }
                stateChip(item.state)
                controls(item, caps)
            }

            if !DownloadsPageRules.isIndeterminate(item), item.totalBytes > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(item.state == .completed ? Color.green : Color.mint)
                            .frame(width: max(2, geo.size.width * CGFloat(item.fraction)))
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }

            HStack(spacing: 6) {
                Text(verbatim: item.formattedSizeProgress)
                    .font(.system(size: 9, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 4)
                if let swarm = DownloadsPageRules.swarmText(for: item) {
                    Text(verbatim: swarm)
                        .font(.system(size: 9, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.cyan.opacity(0.8))
                }
                if item.state == .active, !DownloadsPageRules.isIndeterminate(item) {
                    if let eta = item.etaSeconds, eta > 0 {
                        Text(verbatim: remainingText(eta))
                            .font(.system(size: 9, design: .monospaced).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Text(verbatim: item.formattedSpeed)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.mint)
                }
            }

            if case .failed(let reason) = item.state {
                Text(verbatim: reason)
                    .font(.system(size: 9))
                    .foregroundStyle(.red.opacity(0.85))
                    .lineLimit(1)
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private func stateChip(_ state: DownloadItemState) -> some View {
        Group {
            switch state {
            case .initializing: Text("Connecting")
            case .active: Text("Active")
            case .paused: Text("Paused")
            case .completed: Text("Completed")
            case .failed: Text("Failed")
            }
        }
        .font(.system(size: 8.5, weight: .semibold))
        .foregroundStyle(.white.opacity(0.55))
        .lineLimit(1)
    }

    @ViewBuilder
    private func controls(_ item: DownloadItem, _ caps: TransferRowCapabilities) -> some View {
        HStack(spacing: 4) {
            if caps.canPause {
                iconButton("pause.fill", label: Text("Pause")) { service.pause(id: item.id) }
            }
            if caps.canResume {
                iconButton("play.fill", label: Text("Resume")) { service.resume(id: item.id) }
            }
            if caps.canRetry {
                iconButton("arrow.clockwise", label: Text("Retry")) { service.retry(id: item.id) }
            }
            if caps.canReveal {
                iconButton("folder", label: Text("Reveal")) { service.revealInFinder(id: item.id) }
            }
        }
    }

    private func iconButton(_ symbol: String, label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 17, height: 17)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func remainingText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
}
