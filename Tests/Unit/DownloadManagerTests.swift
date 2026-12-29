import Foundation
import Network
import XCTest
@testable import KatiKati

final class DownloadManagerTests: XCTestCase {

    @MainActor
    func testLiveURLSessionReplacesSuccessfulDownloadAndPreservesFailedDestination() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let successful = directory.appendingPathComponent("success.txt")
        let failed = directory.appendingPathComponent("failure.txt")
        let interrupted = directory.appendingPathComponent("interrupted.txt")
        let original = Data("previous".utf8)
        for url in [successful, failed, interrupted] { try original.write(to: url) }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        defer { listener.cancel() }
        let queue = DispatchQueue(label: "KatiKatiTests.download-loopback")
        let ready = XCTestExpectation(description: "Loopback HTTP listener is ready")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.serveHTTP(connection)
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port?.rawValue)
        let service = DownloadManagerService(downloadsDirectory: directory)
        for url in [successful, failed, interrupted] {
            XCTAssertTrue(service.addDownload(input: "http://127.0.0.1:\(port)/\(url.lastPathComponent)"))
        }
        for _ in 0..<200 {
            if service.items.filter({ $0.type == .directUrl && $0.state.isTerminal }).count == 3 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(service.items.first { $0.name == successful.lastPathComponent }?.state, .completed)
        for url in [failed, interrupted] {
            guard case .failed? = service.items.first(where: { $0.name == url.lastPathComponent })?.state else {
                XCTFail("Expected a failed transfer for \(url.lastPathComponent)")
                continue
            }
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        XCTAssertEqual(try Data(contentsOf: successful), Data("new payload".utf8))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                       Set([successful, failed, interrupted].map(\.lastPathComponent)))
    }

    private static func serveHTTP(_ connection: NWConnection, request: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { data, _, complete, error in
            var request = request
            request.append(data ?? Data())
            guard let end = request.range(of: Data("\r\n\r\n".utf8)) else {
                if complete || error != nil || request.count > 16_384 {
                    connection.cancel()
                } else {
                    serveHTTP(connection, request: request)
                }
                return
            }
            let headers = String(decoding: request[..<end.lowerBound], as: UTF8.self)
            let head = headers.hasPrefix("HEAD ")
            let failed = headers.contains(" /failure.txt ")
            let interrupted = headers.contains(" /interrupted.txt ")
            let status = failed ? "404 Not Found" : "200 OK"
            let body = "new payload"
            let length = interrupted ? body.utf8.count + 100 : body.utf8.count
            let response = "HTTP/1.1 \(status)\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n" + (head ? "" : body)
            connection.send(content: Data(response.utf8), contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    func testSegmentPlannerSplitsContiguouslyAndDeterministically() {
        let plan = DownloadSegmentPlanner.plan(contentLength: 10_000_000, acceptRanges: true, segmentCount: 4)
        XCTAssertTrue(plan.isMultiSegment)
        XCTAssertEqual(plan.segments.count, 4)
        XCTAssertEqual(plan.segments.map { $0.rangeHeader },
                       ["bytes=0-2499999", "bytes=2500000-4999999", "bytes=5000000-7499999", "bytes=7500000-9999999"])
        XCTAssertEqual(plan.totalBytes, 10_000_000)
    }

    func testSegmentPlannerFallsBackForUnknownOrUnsupportedRanges() {
        XCTAssertFalse(DownloadSegmentPlanner.plan(contentLength: nil, acceptRanges: true).isMultiSegment)
        XCTAssertFalse(DownloadSegmentPlanner.plan(contentLength: 10_000_000, acceptRanges: false).isMultiSegment)
        XCTAssertFalse(DownloadSegmentPlanner.plan(contentLength: 100, acceptRanges: true).isMultiSegment)
        let unknown = DownloadSegmentPlanner.plan(contentLength: nil, acceptRanges: true)
        XCTAssertTrue(unknown.segments.isEmpty)
    }

    func testSegmentProgressAndETA() {
        let segments = [
            DownloadSegment(index: 0, start: 0, end: 499, completedBytes: 250),
            DownloadSegment(index: 1, start: 500, end: 999, completedBytes: 100)
        ]
        let plan = DownloadSegmentPlan(segments: segments, isMultiSegment: true)
        XCTAssertEqual(plan.completedBytes, 350)
        XCTAssertEqual(plan.remainingBytes, 650)
        XCTAssertEqual(plan.speedAndETA(bytesPerSecond: 100).eta, 6)
    }

    func testMagnetURIParserValid() {
        let uri = "magnet:?xt=urn:btih:c12fe1c06bba254a9dc9f519b335380dc1f74c38&dn=Ubuntu+24.04+LTS&tr=https%3A%2F%2Ftorrent.ubuntu.com%2Fannounce&xl=5400000000"
        let parsed = MagnetURIParser.parse(uri)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.displayName, "Ubuntu 24.04 LTS")
        XCTAssertEqual(parsed?.infoHash, "C12FE1C06BBA254A9DC9F519B335380DC1F74C38")
        XCTAssertEqual(parsed?.exactLength, 5400000000)
        XCTAssertEqual(parsed?.trackers.count, 1)
        XCTAssertEqual(parsed?.trackers.first, "https://torrent.ubuntu.com/announce")
    }

    func testMagnetURIParserInvalid() {
        let invalid = "https://example.com/file.iso"
        XCTAssertNil(MagnetURIParser.parse(invalid))

        let noHash = "magnet:?dn=Something"
        XCTAssertNil(MagnetURIParser.parse(noHash))
    }

    func testDownloadItemCalculations() {
        var item = DownloadItem(
            name: "test.zip",
            type: .directUrl,
            state: .active,
            bytesDownloaded: 500_000_000,
            totalBytes: 1_000_000_000,
            downloadSpeedBps: 10_000_000,
            etaSeconds: 50
        )

        XCTAssertEqual(item.fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(item.formattedETA, "50s")
        XCTAssertTrue(item.formattedSpeed.contains("/s"))
        XCTAssertTrue(item.formattedSizeProgress.contains("/"))

        item.etaSeconds = 125
        XCTAssertEqual(item.formattedETA, "2m 5s")

        item.etaSeconds = 3665
        XCTAssertEqual(item.formattedETA, "1h 1m")
    }

    /// Phase 44: the hub starts empty and refuses BitTorrent input only when no engine is installed on the
    /// machine; an http(s) link still goes through pause / resume / cancel. (The magnet's real path is
    /// covered below with a fake engine, so no test ever spawns `aria2c`.)
    @MainActor
    func testDownloadManagerStartsEmptyAndRefusesTorrentsWithoutAnEngine() {
        let service = isolatedService(torrent: FakeTorrentEngine(available: false))
        XCTAssertTrue(service.items.isEmpty)

        let magnet = "magnet:?xt=urn:btih:FEDCBA9876543210FEDCBA9876543210FEDCBA98&dn=TestTorrent"
        XCTAssertFalse(service.addDownload(input: magnet))
        XCTAssertFalse(service.addDownload(input: "https://example.com/ubuntu-24.04.iso.torrent"))
        XCTAssertFalse(service.addDownload(input: "not a link"))
        XCTAssertTrue(service.items.isEmpty)

        // `.invalid` is reserved (RFC 2606), so the transfer itself never reaches a real host.
        XCTAssertTrue(service.addDownload(input: "https://download.invalid/test.zip"))
        XCTAssertEqual(service.items.count, 1)
        let item = service.items[0]
        XCTAssertEqual(item.type, .directUrl)
        XCTAssertEqual(item.name, "test.zip")
        XCTAssertEqual(item.downloadSpeedBps, 0)   // no invented rate before the delegate reports one
        XCTAssertNil(item.etaSeconds)

        service.pause(id: item.id)
        XCTAssertEqual(service.items.first(where: { $0.id == item.id })?.state, .paused)

        service.resume(id: item.id)
        XCTAssertEqual(service.items.first(where: { $0.id == item.id })?.state, .active)

        service.cancel(id: item.id)
        XCTAssertNil(service.items.first(where: { $0.id == item.id }))
        XCTAssertTrue(service.items.isEmpty)
    }

    /// Phase 11.3: Retry on a failed torrent keeps its row and hands the URI to the engine again.
    @MainActor
    func testRetryReaddsAFailedTorrentOnTheSameRow() async throws {
        let engine = FakeTorrentEngine(available: true)
        engine.addError = .unreachable("no engine")
        let service = isolatedService(torrent: engine)

        let magnet = "magnet:?xt=urn:btih:FEDCBA9876543210FEDCBA9876543210FEDCBA98&dn=TestTorrent"
        XCTAssertTrue(service.addDownload(input: magnet))
        let id = try XCTUnwrap(service.items.first?.id)

        for _ in 0..<200 {
            if let state = service.items.first?.state, case .failed = state { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        guard let failed = service.items.first?.state, case .failed = failed else {
            return XCTFail("the engine failure should mark the row failed")
        }
        XCTAssertEqual(engine.addedURIs.count, 1)

        engine.addError = nil
        service.retry(id: id)
        XCTAssertEqual(service.items.count, 1, "Retry reuses the row instead of adding a second one")
        XCTAssertEqual(service.items.first?.id, id)
        XCTAssertEqual(service.items.first?.state, .initializing)

        for _ in 0..<200 where engine.addedURIs.count < 2 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(engine.addedURIs.count, 2)
        XCTAssertEqual(engine.addedURIs.last, magnet)
    }

    // MARK: - Aria2RPC mapping (payloads captured from a live aria2c 1.37.0, 2026-10-16)

    /// The magnet's own GID describes only the metadata block it fetches: 21 307 bytes in the capture. The
    /// row must stay CONNECTING with no size at all rather than showing that as the download.
    func testMagnetStagePayloadMapsToConnectingWithoutInventingASize() throws {
        let status = try XCTUnwrap(Aria2RPC.status(from: Self.metadataPayload))

        XCTAssertEqual(status.gid, "ece738d8a6098dd9")
        XCTAssertNil(status.payloadGID)
        XCTAssertEqual(status.state, .initializing)
        XCTAssertEqual(status.totalBytes, 0)
        XCTAssertEqual(status.completedBytes, 0)
        XCTAssertNil(status.name)                  // the [METADATA] path is the engine's, not a name
        XCTAssertTrue(status.filePaths.isEmpty)
        XCTAssertEqual(status.seeders, 3)          // real swarm counts are available even this early
        XCTAssertEqual(status.connections, 44)
        XCTAssertEqual(status.infoHash, "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c")
    }

    /// Once the metadata lands, the same GID points at the payload: still CONNECTING (the numbers below
    /// would be the metadata block's), until that payload GID is polled instead.
    func testMetadataCompleteWithFollowedByStaysConnecting() throws {
        var payload = Self.metadataPayload
        payload["followedBy"] = ["40d4fc03ecf33ee3"]
        payload["status"] = "complete"
        payload["completedLength"] = "21307"

        let status = try XCTUnwrap(Aria2RPC.status(from: payload))
        XCTAssertEqual(status.payloadGID, "40d4fc03ecf33ee3")
        XCTAssertEqual(status.state, .initializing)
        XCTAssertEqual(status.totalBytes, 0)
    }

    /// The payload GID: the torrent's real name, size, swarm counts and file paths.
    func testPayloadMapsTheRealTransfer() throws {
        let status = try XCTUnwrap(Aria2RPC.status(from: Self.payload))

        XCTAssertEqual(status.gid, "40d4fc03ecf33ee3")
        XCTAssertEqual(status.state, .active)
        XCTAssertEqual(status.name, "Big Buck Bunny")
        XCTAssertEqual(status.totalBytes, 276_445_467)
        XCTAssertEqual(status.completedBytes, 3_455_259)
        XCTAssertEqual(status.downloadBps, 1_884_659)
        XCTAssertEqual(status.seeders, 10)
        XCTAssertEqual(status.connections, 44)
        XCTAssertEqual(status.filePaths.count, 3)
        XCTAssertEqual(status.filePaths.last, "/tmp/kkt-wire/dl/Big Buck Bunny/poster.jpg")
    }

    func testTerminalAndFailedStatuses() throws {
        var complete = Self.payload
        complete["status"] = "complete"
        complete["downloadSpeed"] = "0"
        XCTAssertEqual(Aria2RPC.status(from: complete)?.state, .completed)

        var paused = Self.payload
        paused["status"] = "paused"
        XCTAssertEqual(Aria2RPC.status(from: paused)?.state, .paused)

        var failed = Self.payload
        failed["status"] = "error"
        failed["errorCode"] = "1"
        failed["errorMessage"] = "No such file or directory"
        XCTAssertEqual(Aria2RPC.status(from: failed)?.state, .failed("No such file or directory"))

        XCTAssertNil(Aria2RPC.status(from: ["status": "active"]))   // no GID: not a status
    }

    func testErrorEnvelopeBecomesAFailure() {
        let body = Data(#"{"id":"p","jsonrpc":"2.0","error":{"code":1,"message":"GID 0123456789abcdef is not found"}}"#.utf8)
        guard case .failure(let message) = Aria2RPC.outcome(from: body) else {
            return XCTFail("an error envelope must not read as a result")
        }
        XCTAssertEqual(message, "GID 0123456789abcdef is not found")

        let ok = Data(#"{"id":"p","jsonrpc":"2.0","result":"OK"}"#.utf8)
        guard case .result(let value) = Aria2RPC.outcome(from: ok) else {
            return XCTFail("a result envelope must read as a result")
        }
        XCTAssertEqual(value as? String, "OK")

        guard case .failure = Aria2RPC.outcome(from: Data("not json".utf8)) else {
            return XCTFail("garbage is a failure, not a crash")
        }
    }

    /// The exact param shapes the live engine accepted in the capture: `[token, [uri], {dir}]`.
    func testRequestShapes() throws {
        let body = try XCTUnwrap(Aria2RPC.body(id: 7, method: "aria2.tellStatus",
                                              params: Aria2RPC.statusParams(secret: "s", gid: "g")))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(object["id"] as? String, "7")
        XCTAssertEqual(object["method"] as? String, "aria2.tellStatus")
        let params = try XCTUnwrap(object["params"] as? [Any])
        XCTAssertEqual(params.first as? String, "token:s")
        XCTAssertEqual(params[1] as? String, "g")
        XCTAssertEqual(params[2] as? [String], Aria2RPC.statusKeys)

        let add = Aria2RPC.addParams(secret: "s", uri: "magnet:?xt=urn:btih:AA", directory: "/tmp/dl")
        XCTAssertEqual(add[0] as? String, "token:s")
        XCTAssertEqual(add[1] as? [String], ["magnet:?xt=urn:btih:AA"])
        XCTAssertEqual(add[2] as? [String: String], ["dir": "/tmp/dl"])
        XCTAssertEqual(Aria2RPC.gidParams(secret: "s", gid: "g") as? [String], ["token:s", "g"])
    }

    // MARK: - Hub ↔ engine (fake engine: no process, no transfer)

    @MainActor
    func testLocalTorrentUsesTheQueueAndRestoresWithoutAcceptingPastedFileURLs() async {
        let context = isolatedContext()
        let engine = FakeTorrentEngine(available: true)
        let service = DownloadManagerService(torrent: engine, sessionDefaults: context.defaults, downloadsDirectory: context.directory)
        let file = URL(fileURLWithPath: "/tmp/Local Fixture.TORRENT")
        XCTAssertFalse(service.addDownload(input: file.absoluteString))
        XCTAssertFalse(service.addTorrentFile(file.deletingPathExtension().appendingPathExtension("zip")))
        XCTAssertTrue(service.addTorrentFile(file))
        await waitUntil({ engine.addedURIs == [file.absoluteString] })
        XCTAssertEqual(service.items.first?.name, "Local Fixture.TORRENT")

        let restoredEngine = FakeTorrentEngine(available: true)
        let restored = DownloadManagerService(torrent: restoredEngine, sessionDefaults: context.defaults, downloadsDirectory: context.directory)
        restored.restoreTorrentSession()
        await waitUntil({ restoredEngine.addedURIs == [file.absoluteString] })
        let params = Aria2RPC.localTorrentParams(secret: "fixture", data: Data([0, 1, 2]), directory: "/tmp")
        XCTAssertEqual(params[1] as? String, "AAEC")
        XCTAssertEqual(params[2] as? [String], [])
        XCTAssertEqual(params[3] as? [String: String], ["dir": "/tmp"])
    }

    @MainActor
    func testPausedLocalTorrentRestoresWithoutStartingItsTransfer() async throws {
        let context = isolatedContext()
        let engine = FakeTorrentEngine(available: true)
        engine.metadataStatus = Self.payloadStatus()
        let service = DownloadManagerService(torrent: engine, sessionDefaults: context.defaults, downloadsDirectory: context.directory)
        XCTAssertTrue(service.addTorrentFile(URL(fileURLWithPath: "/tmp/Paused.torrent")))
        await waitUntil({ service.items.first?.state == .active })
        let original = try XCTUnwrap(service.items.first)
        service.pause(id: original.id)
        await waitUntil({ engine.pausedGIDs == ["metagid"] })

        let restoredEngine = FakeTorrentEngine(available: true)
        let restored = DownloadManagerService(torrent: restoredEngine, sessionDefaults: context.defaults, downloadsDirectory: context.directory)
        restored.restoreTorrentSession()
        await waitUntil({ restoredEngine.startedPaused == [true] })
        XCTAssertEqual(restored.items.first?.addedAt, original.addedAt)
        XCTAssertEqual(restored.items.first?.sourceURL, original.sourceURL)

        let params = Aria2RPC.localTorrentParams(secret: "fixture", data: Data([0]), directory: "/tmp", paused: true)
        XCTAssertEqual(params[3] as? [String: String], ["dir": "/tmp", "pause": "true"])
    }

    @MainActor
    func testLocalTorrentRoundTripWithInstalledEngine() async throws {
        let engine = TorrentEngine()
        try XCTSkipUnless(engine.isAvailable, "aria2c is not installed")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "LocalTransfer.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            engine.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        let source = folder.appendingPathComponent("Fixture.torrent")
        try Data("invalid fixture".utf8).write(to: source)
        let service = DownloadManagerService(torrent: engine, sessionDefaults: defaults, downloadsDirectory: folder)
        XCTAssertTrue(service.addTorrentFile(source))
        await waitUntil({ service.items.first?.state.isTerminal == true })
        let id = try XCTUnwrap(service.items.first?.id)
        // Private, trackerless and without peers or web seeds.
        let prefix = Data("d4:infod6:lengthi8e4:name11:fixture.txt12:piece lengthi16384e6:pieces20:".utf8)
        let fixture = prefix + Data(repeating: 1, count: 20) + Data("7:privatei1eee".utf8)
        try fixture.write(to: source, options: .atomic)
        service.retry(id: id)
        await waitUntil({ service.items.first?.state == .active }, timeout: 8)
        XCTAssertEqual(service.items.first?.id, id)
        service.pause(id: id)
        await waitUntil({ service.items.first?.state == .paused })
        engine.shutdown()

        let restored = DownloadManagerService(torrent: engine, sessionDefaults: defaults, downloadsDirectory: folder)
        restored.restoreTorrentSession()
        await waitUntil({ restored.items.first?.state == .paused }, timeout: 8)
        let restoredID = try XCTUnwrap(restored.items.first?.id)
        restored.resume(id: restoredID)
        await waitUntil({ restored.items.first?.state == .active })
        restored.cancel(id: restoredID)
        XCTAssertTrue(restored.items.isEmpty)
    }

    @MainActor
    func testCancellingWhileTorrentIsBeingAddedDropsTheLateGID() async throws {
        let engine = FakeTorrentEngine(available: true)
        var settle: CheckedContinuation<Void, Never>?
        engine.beforeAddCompletes = { await withCheckedContinuation { settle = $0 } }
        let service = isolatedService(torrent: engine)
        XCTAssertTrue(service.addTorrentFile(URL(fileURLWithPath: "/tmp/Fixture.torrent")))
        let id = try XCTUnwrap(service.items.first?.id)
        await waitUntil({ settle != nil })
        service.cancel(id: id)
        let shutdowns = engine.shutdowns
        settle?.resume()
        await waitUntil({ engine.removedGIDs == ["metagid"] && engine.shutdowns > shutdowns })
        XCTAssertTrue(service.items.isEmpty)
    }

    /// The row's whole life: magnet in, CONNECTING with no size, then the engine's real numbers, then done.
    /// Also witnesses that cancelling drops both GIDs and that the engine stops when the last row goes.
    @MainActor
    func testTorrentRowFollowsTheEngineFromMagnetToCompletion() async {
        let engine = FakeTorrentEngine(available: true)
        engine.metadataStatus = Self.metadataStatus(seeders: 3, connections: 44)
        let service = isolatedService(torrent: engine)

        let magnet = "magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny"
        XCTAssertTrue(service.addDownload(input: magnet))
        await waitUntil({ engine.addedURIs == [magnet] }, "the engine was never handed the magnet")

        let id = try? XCTUnwrap(service.items.first { $0.type == .torrent }?.id)
        guard let id else { return }   // the failed unwrap already recorded the failure
        await waitUntil({ service.items.first { $0.id == id }?.state == .initializing })
        XCTAssertEqual(service.items.first { $0.id == id }?.totalBytes, 0)
        XCTAssertEqual(service.items.first { $0.id == id }?.name, "Big Buck Bunny")   // the magnet's dn

        // The engine has followed the magnet into the payload: the row now reports the real transfer.
        engine.payloadStatus = Self.payloadStatus()
        service.refreshTorrents()
        await waitUntil({ service.items.first { $0.id == id }?.totalBytes == 276_445_467 },
                        "the row never picked up the payload")
        guard let item = service.items.first(where: { $0.id == id }) else { return XCTFail("row vanished") }
        XCTAssertEqual(item.name, "Big Buck Bunny")
        XCTAssertEqual(item.seeders, 10)
        XCTAssertEqual(item.peers, 44)
        XCTAssertEqual(item.downloadSpeedBps, 1_884_659)
        XCTAssertEqual(item.uploadSpeedBps, 0)
        XCTAssertEqual(item.state, .active)
        XCTAssertEqual(item.etaSeconds, (276_445_467 - 3_455_259) / 1_884_659)
        XCTAssertEqual(item.destinationURL?.path, "/tmp/kkt-wire/dl/Big Buck Bunny")
        XCTAssertEqual(item.infoHash, "DD8255ECDC7CA55FB0BBF81323D87062DB1F6D1C")

        service.pause(id: id)
        await waitUntil({ engine.pausedGIDs == ["payloadgid"] }, "pause never reached the engine")
        service.resume(id: id)
        await waitUntil({ engine.unpausedGIDs == ["payloadgid"] }, "resume never reached the engine")

        engine.payloadStatus = Self.payloadStatus(state: .completed, completedBytes: 276_445_467, downloadBps: 0)
        service.refreshTorrents()
        await waitUntil({ service.items.first { $0.id == id }?.state == .completed }, "the completed row never settled")
        XCTAssertNotNil(service.items.first { $0.id == id }?.completedAt)

        service.cancel(id: id)
        await waitUntil({ engine.removedGIDs.sorted() == ["metagid", "payloadgid"] }, "the engine GIDs were never dropped")
        XCTAssertTrue(service.items.filter { $0.type == .torrent }.isEmpty)
        // The engine is stopped once the last torrent row is gone (after its removals landed).
        await waitUntil({ engine.shutdowns == 1 }, "the engine was left running")
    }

    /// Opt-in end-to-end witness for the real thing (`KK_LIVE_TORRENT=1`): detection, spawn, RPC and the
    /// magnet→payload hand-off against `aria2c` on this machine. Skipped by default — it starts a real
    /// transfer, which an ordinary test run must never do.
    @MainActor
    func testLiveEngineFollowsAMagnetIntoItsPayload() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KK_LIVE_TORRENT"] == "1",
                          "set KK_LIVE_TORRENT=1 to drive the real aria2c")
        let engine = TorrentEngine.shared
        try XCTSkipUnless(engine.isAvailable, "aria2c is not installed")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kkt-live-torrent")
        try? FileManager.default.removeItem(at: directory)
        defer {
            engine.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }

        let magnet = "magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337"
        let gid = try await engine.add(uri: magnet, directory: directory)

        var payload: Aria2RPC.Status?
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, payload == nil {
            if let child = (try? await engine.status(gid: gid))?.payloadGID,
               let followed = try? await engine.status(gid: child), followed.totalBytes > 0 {
                payload = followed
                break
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let followed = try XCTUnwrap(payload, "the engine never followed the magnet into a payload")
        XCTAssertEqual(followed.infoHash?.uppercased(), "DD8255ECDC7CA55FB0BBF81323D87062DB1F6D1C")
        XCTAssertFalse(followed.name?.isEmpty ?? true)
        XCTAssertGreaterThan(followed.totalBytes, 1_000_000)
        XCTAssertFalse(followed.filePaths.isEmpty)

        await engine.remove(gid: gid)
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    /// Opt-in end-to-end witness for the delivered artifact (`KK_LIVE_TORRENT=1`): the magnet goes in
    /// through `addDownload` — the same call the notch hub's input bar makes — and comes out as a row with
    /// the engine's real numbers. Cleans up after itself in the user's Downloads folder.
    @MainActor
    func testLiveHubDownloadsAMagnetThroughTheRealEngine() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KK_LIVE_TORRENT"] == "1",
                          "set KK_LIVE_TORRENT=1 to drive the real aria2c")
        try XCTSkipUnless(TorrentEngine.shared.isAvailable, "aria2c is not installed")

        let service = DownloadManagerService()   // the shared engine, exactly what the hub uses
        let magnet = "magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337"
        XCTAssertTrue(service.addDownload(input: magnet))
        defer { service.release() }

        await waitUntil({ service.items.first { $0.type == .torrent }?.totalBytes ?? 0 > 0 },
                        "the hub never showed the torrent's real size", timeout: 60)
        guard let row = service.items.first(where: { $0.type == .torrent }) else { return XCTFail("no torrent row") }
        XCTAssertEqual(row.infoHash, "DD8255ECDC7CA55FB0BBF81323D87062DB1F6D1C")
        XCTAssertEqual(row.name, "Big Buck Bunny")
        XCTAssertGreaterThan(row.totalBytes, 1_000_000)
        XCTAssertTrue([.active, .completed].contains(row.state))

        service.cancel(id: row.id)
        await waitUntil({ service.items.filter { $0.type == .torrent }.isEmpty }, "the row was not dropped")
        // The engine must not outlive the hub (the live run found it doing exactly that before
        // `--stop-with-process` was added).
        await waitUntil({ Self.engineChildCount() == 0 }, "the engine outlived the hub", timeout: 10)

        if let target = row.destinationURL { try? FileManager.default.removeItem(at: target) }
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: row.destinationURL?.path ?? "").appendingPathExtension("aria2"))
    }

    /// A poll that was already in flight when the user paused must not flip the row back to active.
    @MainActor
    func testStalePollDoesNotUnpauseAPausedTorrent() async throws {
        let engine = FakeTorrentEngine(available: true)
        engine.metadataStatus = Self.metadataStatus(seeders: 1, connections: 2)
        engine.payloadStatus = Self.metadataStatus(seeders: 1, connections: 2)
        let service = isolatedService(torrent: engine)
        let magnet = "magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny"
        XCTAssertTrue(service.addDownload(input: magnet))
        await waitUntil({ engine.addedURIs == [magnet] && service.items.first?.state == .initializing })
        try await Task.sleep(nanoseconds: 50_000_000)
        let id = try XCTUnwrap(service.items.first?.id)
        service.pause(id: id)
        XCTAssertEqual(service.items.first?.state, .paused)
        // The fake engine keeps reporting the metadata status as initializing: a late poll must keep the row paused.
        service.refreshTorrents()
        await waitUntil({ engine.pausedGIDs == ["payloadgid"] })
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(service.items.first?.state, .paused, "a stale poll must not flip a paused row back")
    }

    // MARK: - Phase 44b: policy + session restore

    func testTorrentSettingsResolveBinaryPrefersCustomPath() {
        let url = TorrentSettings.resolveBinary(custom: "/custom/aria2c") { $0 == "/custom/aria2c" }
        XCTAssertEqual(url?.path, "/custom/aria2c")
        XCTAssertNil(TorrentSettings.resolveBinary(custom: "", isExecutable: { _ in false }))
        let fallback = TorrentSettings.resolveBinary(custom: "/missing", isExecutable: { $0 == "/usr/bin/aria2c" })
        XCTAssertEqual(fallback?.path, "/usr/bin/aria2c")
    }

    func testTorrentSettingsClampAndQuietWindow() {
        XCTAssertEqual(TorrentSettings.clampedSeedRatio(nil), 0)
        XCTAssertEqual(TorrentSettings.clampedSeedRatio(.nan), 0)
        XCTAssertEqual(TorrentSettings.clampedSeedRatio(-1), 0)
        XCTAssertEqual(TorrentSettings.clampedSeedRatio(99), 50)
        // Day window: 1–7, hour 3 inside, hour 8 outside.
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 1, quietEnd: 7, quietKBps: 10, hour: 3), 10)
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 1, quietEnd: 7, quietKBps: 10, hour: 8), 100)
        // Overnight wrap: 22–6, hour 23 and 5 inside, hour 12 outside.
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 22, quietEnd: 6, quietKBps: 10, hour: 23), 10)
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 22, quietEnd: 6, quietKBps: 10, hour: 5), 10)
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 22, quietEnd: 6, quietKBps: 10, hour: 12), 100)
        // Disabled window and unset quiet limit fall back to the normal limit.
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 0, quietEnd: 0, quietKBps: 10, hour: 3), 100)
        XCTAssertEqual(TorrentSettings.effectiveUploadLimit(maxKBps: 100, quietStart: 1, quietEnd: 7, quietKBps: 0, hour: 3), 100)
        let options = TorrentSettings.globalOptions(seedRatio: 1.5, seedMinutes: 30, uploadKBps: 200)
        XCTAssertEqual(options, ["seed-ratio": "1.5", "seed-time": "30", "max-upload-limit": String(200 * 1024)])
        let defaults = TorrentSettings.globalOptions(seedRatio: 0, seedMinutes: 0, uploadKBps: 0)
        XCTAssertEqual(defaults, ["seed-ratio": "0.0", "seed-time": "0", "max-upload-limit": "0"])
    }

    /// Session round-trip: unfinished rows persist, restore re-adds their URIs, terminal rows are dropped.
    @MainActor
    func testTorrentSessionRestoreReAddsUnfinishedRows() async {
        let suite = "com.katikati.tests.torrent-session.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kk-download-restore-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let engine = FakeTorrentEngine(available: true)
        engine.metadataStatus = Self.metadataStatus(seeders: 1, connections: 2)
        let first = DownloadManagerService(torrent: engine, sessionDefaults: defaults, downloadsDirectory: directory)
        let magnet = "magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny"
        XCTAssertTrue(first.addDownload(input: magnet))
        await waitUntil({ engine.addedURIs == [magnet] })
        XCTAssertNotNil(defaults.data(forKey: DownloadManagerService.torrentSessionKey))

        let secondEngine = FakeTorrentEngine(available: true)
        secondEngine.metadataStatus = Self.metadataStatus(seeders: 1, connections: 2)
        let second = DownloadManagerService(torrent: secondEngine, sessionDefaults: defaults, downloadsDirectory: directory)
        second.restoreTorrentSession()
        await waitUntil({ secondEngine.addedURIs == [magnet] }, "restore never re-added the URI")
        XCTAssertEqual(second.items.filter { $0.type == .torrent }.count, 1)
        // The restored row re-saves its session (it is unfinished again), so a crash after
        // restore still resumes; cancelling drops it.
        XCTAssertNotNil(defaults.data(forKey: DownloadManagerService.torrentSessionKey))
        second.cancel(id: second.items.first { $0.type == .torrent }!.id)
        XCTAssertNil(defaults.data(forKey: DownloadManagerService.torrentSessionKey))
    }

    func testTransferMathSanitizesTraversalRelativeResumeAndSubSecondSpeed() {
        XCTAssertEqual(DownloadTransferMath.sanitizedFilename(for: URL(string: "https://example.com/")!), "file.download")
        XCTAssertEqual(DownloadTransferMath.sanitizedFilename(for: URL(string: "https://example.com/a/..")!), "file.download")
        XCTAssertEqual(DownloadTransferMath.sanitizedFilename(for: URL(string: "https://example.com/%2e%2e")!), "file.download")
        XCTAssertEqual(DownloadTransferMath.sanitizedFilename(for: URL(string: "https://example.com/archive.zip")!), "archive.zip")

        let segLen: Int64 = 10_000
        XCTAssertEqual(DownloadTransferMath.nextRelativeCompleted(previous: 0, writtenBytes: 4_000, segmentLength: segLen), 4_000)
        XCTAssertEqual(DownloadTransferMath.nextRelativeCompleted(previous: 7_500, writtenBytes: 4_000, segmentLength: segLen), 10_000)
        XCTAssertEqual(DownloadTransferMath.bytesPerSecond(bytesDelta: 500_000, elapsed: 0.5), 1_000_000)
        XCTAssertEqual(DownloadTransferMath.bytesPerSecond(bytesDelta: 500_000, elapsed: 0), 0)
    }

    /// How many `aria2c` children this process still has — the orphan check.
    private static func engineChildCount() -> Int {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-P", String(getpid()), "-f", "aria2c"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return 0 }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.split(separator: "\n").filter { !$0.isEmpty }.count
    }

    // MARK: - Helpers

    /// Every service in this suite gets its own Downloads directory and defaults domain. The real
    /// ~/Downloads is scanned for browser partials when the ticker starts, so a stray `.download`
    /// file there would inject a row into `items` and make `.first` assertions depend on the user's
    /// folder; shared defaults would let one test's saved torrent session leak into the next.
    @MainActor
    private func isolatedContext() -> (defaults: UserDefaults, directory: URL) {
        let suite = "DownloadManagerTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kk-download-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return (defaults, directory)
    }

    @MainActor
    private func isolatedService(torrent: TorrentEngineClient? = nil) -> DownloadManagerService {
        let context = isolatedContext()
        return DownloadManagerService(torrent: torrent, sessionDefaults: context.defaults, downloadsDirectory: context.directory)
    }

    /// Payloads captured from a live `aria2c` 1.37.0 (2026-10-16) fetching a real magnet.
    private static let metadataPayload: [String: Any] = [
        "bittorrent": ["announceList": [["udp://tracker.opentrackr.org:1337"], ["udp://explodie.org:6969"]]],
        "completedLength": "0", "connections": "44", "downloadSpeed": "0",
        "files": [["completedLength": "0", "index": "1", "length": "21307",
                   "path": "[METADATA]Big+Buck+Bunny", "selected": "true", "uris": []]],
        "gid": "ece738d8a6098dd9", "infoHash": "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c",
        "numSeeders": "3", "seeder": "false", "status": "active",
        "totalLength": "21307", "uploadSpeed": "0"
    ]

    private static let payload: [String: Any] = [
        "bittorrent": ["announceList": [["udp://tracker.opentrackr.org:1337"]],
                       "info": ["name": "Big Buck Bunny"], "mode": "multi"],
        "completedLength": "3455259", "connections": "44", "downloadSpeed": "1884659",
        "files": [
            ["completedLength": "0", "index": "1", "length": "140",
             "path": "/tmp/kkt-wire/dl/Big Buck Bunny/Big Buck Bunny.en.srt", "selected": "true", "uris": []],
            ["completedLength": "2097152", "index": "2", "length": "276134947",
             "path": "/tmp/kkt-wire/dl/Big Buck Bunny/Big Buck Bunny.mp4", "selected": "true", "uris": []],
            ["completedLength": "145691", "index": "3", "length": "310380",
             "path": "/tmp/kkt-wire/dl/Big Buck Bunny/poster.jpg", "selected": "true", "uris": []]
        ],
        "gid": "40d4fc03ecf33ee3", "infoHash": "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c",
        "numSeeders": "10", "seeder": "false", "status": "active",
        "totalLength": "276445467", "uploadSpeed": "0"
    ]

    /// The magnet's own GID once the engine has followed it — `payloadGID` set, no payload numbers yet.
    private static func metadataStatus(seeders: Int, connections: Int) -> Aria2RPC.Status {
        Aria2RPC.Status(gid: "metagid", payloadGID: "payloadgid", infoHash: nil, name: nil,
                        state: .initializing, totalBytes: 0, completedBytes: 0, downloadBps: 0,
                        uploadBps: 0, connections: connections, seeders: seeders, filePaths: [])
    }

    private static func payloadStatus(state: DownloadItemState = .active, completedBytes: Int64 = 3_455_259,
                                     downloadBps: Int64 = 1_884_659) -> Aria2RPC.Status {
        Aria2RPC.Status(gid: "payloadgid", payloadGID: nil,
                        infoHash: "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c",
                        name: "Big Buck Bunny", state: state, totalBytes: 276_445_467,
                        completedBytes: completedBytes, downloadBps: downloadBps, uploadBps: 0,
                        connections: 44, seeders: 10,
                        filePaths: ["/tmp/kkt-wire/dl/Big Buck Bunny/Big Buck Bunny.en.srt",
                                    "/tmp/kkt-wire/dl/Big Buck Bunny/Big Buck Bunny.mp4",
                                    "/tmp/kkt-wire/dl/Big Buck Bunny/poster.jpg"])
    }

    /// Spins the main actor until `condition` holds, then asserts it — the hub applies engine responses in
    /// its own `Task`s, so a test cannot read the result synchronously. The `await` is why `XCTAssertTrue`
    /// cannot wrap the call (an autoclosure cannot be async), so the assert lives in here.
    private func waitUntil(_ condition: () -> Bool, _ message: String = "", timeout: TimeInterval = 3,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }
}

/// A BitTorrent engine with no process behind it: hands out canned statuses so the hub's magnet →
/// payload → completion path is testable without spawning `aria2c` or transferring anything.
@MainActor
private final class FakeTorrentEngine: TorrentEngineClient {
    var isAvailable: Bool
    /// Set to make `add` fail the way an unreachable engine does, so Retry has a failed row to act on.
    var addError: TorrentEngineError?
    var beforeAddCompletes: (() async -> Void)?
    var metadataStatus: Aria2RPC.Status?
    var payloadStatus: Aria2RPC.Status?
    private(set) var addedURIs: [String] = []
    private(set) var startedPaused: [Bool] = []
    private(set) var removedGIDs: [String] = []
    private(set) var pausedGIDs: [String] = []
    private(set) var unpausedGIDs: [String] = []
    private(set) var shutdowns = 0

    init(available: Bool) { isAvailable = available }

    func add(uri: String, directory: URL, paused: Bool) async throws -> String {
        startedPaused.append(paused)
        addedURIs.append(uri)
        await beforeAddCompletes?()
        if let addError { throw addError }
        return "metagid"
    }

    func status(gid: String) async throws -> Aria2RPC.Status {
        guard let status = gid == "metagid" ? metadataStatus : payloadStatus else {
            throw TorrentEngineError.engine("GID \(gid) is not found")
        }
        return status
    }

    func pause(gid: String) async throws { pausedGIDs.append(gid) }
    func unpause(gid: String) async throws { unpausedGIDs.append(gid) }
    func remove(gid: String) async { removedGIDs.append(gid) }
    func shutdown() { shutdowns += 1 }
}
