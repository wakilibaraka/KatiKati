import SwiftUI

struct DownloadsFolderArtwork: View {
    @ObservedObject private var monitor = DownloadsMonitor.shared
    @ObservedObject private var downloads = DownloadManagerService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGFloat
    let watchesFolder: Bool

    var body: some View {
        let managed = downloads.items.filter { $0.type != .browser && $0.state == .active }
        let fraction = AppActivityLiveMetrics.aggregateDownloadFraction(
            activePairs: managed.map { ($0.bytesDownloaded, $0.totalBytes) }
        )
        let active = (watchesFolder && monitor.activeCount > 0) || !managed.isEmpty
        ShelfTrayArt(size: size, state: .onePaper, tint: .blue, arrival: watchesFolder ? monitor.arrival : 0)
            .overlay(alignment: .bottom) {
                if active {
                    VStack(spacing: 1) {
                        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
                            let phase = context.date.timeIntervalSinceReferenceDate
                            Image(systemName: "arrow.down")
                                .offset(y: reduceMotion ? 0 : sin(phase * 7) * size * 0.07)
                        }
                        if let fraction {
                            Text(verbatim: LiveIconMetrics.formattedPercentage(fraction)).monospacedDigit()
                        }
                    }
                    .font(.system(size: max(7, size * 0.23), weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.bottom, size * 0.1)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: size * 0.26, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.bottom, size * 0.14)
                }
            }
            .onAppear { if watchesFolder { monitor.retain() } }
            .onDisappear { if watchesFolder { monitor.release() } }
            .onChange(of: watchesFolder) { _, watches in
                if watches { monitor.retain() } else { monitor.release() }
            }
            .accessibilityLabel("Downloads")
            .accessibilityValue(active ? String(localized: "Downloading") : "")
            .allowsHitTesting(false)
    }
}
