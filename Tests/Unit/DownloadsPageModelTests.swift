import XCTest

/// Phase 11.3 — the notch Downloads page offers only the controls each transfer source can honour.
final class DownloadsPageModelTests: XCTestCase {
    private func item(_ type: DownloadType, _ state: DownloadItemState,
                      total: Int64 = 1_000, done: Int64 = 100,
                      down: Int64 = 0, up: Int64 = 0) -> DownloadItem {
        DownloadItem(name: "fixture.bin", type: type, state: state,
                     bytesDownloaded: done, totalBytes: total,
                     downloadSpeedBps: down, uploadSpeedBps: up)
    }

    func testViewsSplitBrowserDirectFromTorrents() {
        let items = [item(.browser, .active), item(.directUrl, .active), item(.torrent, .active)]
        XCTAssertEqual(DownloadsPaneView.downloads.items(from: items).map(\.type), [.browser, .directUrl])
        XCTAssertEqual(DownloadsPaneView.torrents.items(from: items).map(\.type), [.torrent])
    }

    func testBrowserRowsOnlyReveal() {
        let caps = TransferRowCapabilities.forItem(item(.browser, .active), torrentEngineAvailable: true)
        XCTAssertFalse(caps.canPause)
        XCTAssertFalse(caps.canResume)
        XCTAssertFalse(caps.canRetry)
        XCTAssertTrue(caps.canReveal)
    }

    func testDirectRowsPauseResumeRetryAndRevealByState() {
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.directUrl, .active), torrentEngineAvailable: true),
                       TransferRowCapabilities(canPause: true, canReveal: true))
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.directUrl, .paused), torrentEngineAvailable: true),
                       TransferRowCapabilities(canResume: true, canReveal: true))
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.directUrl, .failed("boom")), torrentEngineAvailable: true),
                       TransferRowCapabilities(canRetry: true, canReveal: true))
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.directUrl, .completed), torrentEngineAvailable: true),
                       TransferRowCapabilities(canReveal: true))
    }

    func testTorrentRowsCarryNoControlsWithoutAnEngine() {
        let caps = TransferRowCapabilities.forItem(item(.torrent, .active), torrentEngineAvailable: false)
        XCTAssertEqual(caps, TransferRowCapabilities())
        let completed = TransferRowCapabilities.forItem(item(.torrent, .completed), torrentEngineAvailable: false)
        XCTAssertEqual(completed, TransferRowCapabilities(canReveal: true))
    }

    func testTorrentRowsWithAnEnginePauseAndRetry() {
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.torrent, .active), torrentEngineAvailable: true),
                       TransferRowCapabilities(canPause: true, canReveal: true))
        XCTAssertEqual(TransferRowCapabilities.forItem(item(.torrent, .failed("dead swarm")), torrentEngineAvailable: true),
                       TransferRowCapabilities(canRetry: true, canReveal: true))
    }

    func testSummaryCountsOnlyActiveTransfersAndUnknownLengths() {
        let summary = DownloadsPageSummary(items: [
            item(.directUrl, .active, total: 0, done: 40, down: 1_200, up: 0),
            item(.torrent, .active, total: 5_000, done: 1_000, down: 800, up: 200),
            item(.browser, .paused, total: 0, done: 10, down: 0, up: 0),
            item(.directUrl, .completed)
        ])
        XCTAssertEqual(summary.activeCount, 2)
        XCTAssertEqual(summary.downloadingBytesPerSecond, 2_000)
        XCTAssertEqual(summary.uploadingBytesPerSecond, 200)
        XCTAssertEqual(summary.unknownLengthCount, 1)
        XCTAssertTrue(summary.hasActiveTransfers)
    }

    func testUnknownLengthIsIndeterminateNotZeroPercent() {
        let unknown = item(.directUrl, .active, total: 0, done: 500)
        XCTAssertTrue(DownloadsPageRules.isIndeterminate(unknown))
        XCTAssertNil(DownloadsPageRules.detailText(for: unknown))
        let known = item(.directUrl, .active, total: 1_000, done: 500, down: 4_096)
        XCTAssertFalse(DownloadsPageRules.isIndeterminate(known))
        XCTAssertEqual(DownloadsPageRules.detailText(for: known), known.formattedSpeed)
    }

    func testSwarmTextOnlyForActiveTorrents() {
        var torrent = item(.torrent, .active)
        torrent.seeders = 4
        torrent.peers = 9
        XCTAssertEqual(DownloadsPageRules.swarmText(for: torrent), "4S · 9P")
        XCTAssertNil(DownloadsPageRules.swarmText(for: item(.directUrl, .active)))
        XCTAssertNil(DownloadsPageRules.swarmText(for: item(.torrent, .paused)))
    }
}
