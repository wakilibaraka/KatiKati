import Foundation

// NR-3a — reads the live services into the plain facts the pure claim builder maps to wing claims.
// The resting view observes these same objects, so it re-renders when they publish. Reading
// `SmartHomeStore.shared.devices` does not retain the store (no poll starts while closed).

@MainActor
enum NotchRestClaims {
    static func current() -> [NotchWingClaim] {
        let live = LiveActivityFeed.shared
        let nowPlaying = live.nowPlayingState
        let musicActive = live.activity.kind == .music || nowPlaying.isPlaying
        let activeTurn = AgentUsageService.shared.snapshot.activeTurn
        let download = DownloadManagerService.shared.items.first { $0.state == .active }
        let activeDevices = SmartHomeStore.shared.devices.filter { $0.state.isOn }
        let timer = ProductivityServices.shared.timer.model
        let focus = ProductivityServices.shared.focus.model

        let facts = NotchRestActivityFacts(
            callPlatform: live.detectedMeetingPlatform,
            aiActiveName: activeTurn?.provider.displayName,
            aiSymbol: activeTurn?.provider.symbol,
            approvalPending: ClaudeApprovalService.shared.requests.first != nil,
            musicTitle: musicActive ? nowPlaying.title : nil,
            musicArtist: nowPlaying.artist,
            smartHomeOnCount: activeDevices.count,
            smartHomeSummary: activeDevices.first?.state.summary(kind: activeDevices.first?.kind ?? .light),
            smartHomeUsesWind: activeDevices.contains { $0.kind == .airConditioner },
            downloadName: download?.name,
            downloadProgress: download.flatMap { $0.totalBytes > 0 ? Double($0.bytesDownloaded) / Double($0.totalBytes) : nil },
            timerRemainingSeconds: timer.isRunning ? timer.remaining : nil,
            focusRemainingSeconds: focus.isRunning ? focus.remaining : nil
        )
        return NotchRestClaimBuilder.claims(from: facts)
    }
}
