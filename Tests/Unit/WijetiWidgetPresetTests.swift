import XCTest

/// Phase 3: the Wijeti preset catalog, its `wijeti://add-widget` route, and what a preset writes.
final class WijetiWidgetPresetTests: XCTestCase {
    // MARK: - Catalog

    func testCatalogIdsAreUniqueAndLowercase() {
        let ids = WijetiWidgetPresetCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "two presets share an id, so a URL is ambiguous")
        XCTAssertEqual(WijetiWidgetPresetCatalog.all.count, 4)
        for preset in WijetiWidgetPresetCatalog.all {
            XCTAssertEqual(preset.id, preset.id.lowercased())
            XCTAssertFalse(preset.title.isEmpty)
            XCTAssertFalse(preset.styleName.isEmpty)
            XCTAssertNotNil(WijetiWidgetPresetCatalog.preset(id: preset.id))
        }
    }

    func testEachPresetHasItsOwnLook() {
        // The aesthetic pack is the point: if two presets render identically it is not a pack.
        let looks = WijetiWidgetPresetCatalog.all.map {
            "\($0.material)-\($0.accentHex)-\($0.cornerRadius)"
        }
        XCTAssertEqual(Set(looks).count, looks.count, "presets must not collapse onto one look")
        let accents = WijetiWidgetPresetCatalog.all.compactMap(\.accentHex)
        XCTAssertEqual(Set(accents).count, accents.count)
    }

    // MARK: - URL routing

    func testAddWidgetURLResolvesToItsPreset() throws {
        let url = try XCTUnwrap(URL(string: "wijeti://add-widget?id=clock-paper"))
        guard case .success(.addWidget(let preset)) = WijetiWidgetCommandRouter.command(from: url) else {
            return XCTFail("widget link did not resolve")
        }
        XCTAssertEqual(preset.id, "clock-paper")
        XCTAssertEqual(preset.kind, .clock)
    }

    func testPresetIDIsCaseAndWhitespaceTolerant() throws {
        for raw in ["wijeti://add-widget?id=WEATHER-GLASS", "wijeti://add-widget?id=%20vinyl-noir%20"] {
            let url = try XCTUnwrap(URL(string: raw))
            guard case .success(.addWidget(let preset)) = WijetiWidgetCommandRouter.command(from: url) else {
                return XCTFail("\(raw) did not resolve")
            }
            XCTAssertTrue(["weather-glass", "vinyl-noir"].contains(preset.id))
        }
    }

    func testMalformedLinksAreRejectedWithAReason() throws {
        let cases: [(String, WijetiWidgetCommandFailure)] = [
            ("https://example.com/add-widget?id=clock-paper", .notAWijetiURL),
            ("katikati://add-widget?id=clock-paper", .notAWijetiURL),
            ("wijeti://add-widget", .missingPresetID),
            ("wijeti://add-widget?id=", .missingPresetID),
            ("wijeti://add-widget?id=%20%20", .missingPresetID),
            ("wijeti://add-widget?id=not-a-preset", .unknownPreset("not-a-preset")),
            ("wijeti://library?category=weather", .notAddWidget),
            ("wijeti://wallpaper", .notAddWidget)
        ]
        for (raw, expected) in cases {
            let url = try XCTUnwrap(URL(string: raw), "could not build \(raw)")
            guard case .failure(let failure) = WijetiWidgetCommandRouter.command(from: url) else {
                return XCTFail("\(raw) was accepted, it must not be")
            }
            XCTAssertEqual(failure, expected, raw)
        }
    }

    func testRejectedCommandCarriesNoPreset() throws {
        // The rejection path must not hand back a preset the caller could install anyway.
        let url = try XCTUnwrap(URL(string: "wijeti://add-widget?id=nope"))
        var installed: WijetiWidgetPreset?
        switch WijetiWidgetCommandRouter.command(from: url) {
        case .success(.addWidget(let preset)): installed = preset
        case .failure: break
        }
        XCTAssertNil(installed)
    }

    // MARK: - Cold-launch queue

    func testQueuedURLWaitsForTheCanvas() throws {
        let url = try XCTUnwrap(URL(string: "wijeti://add-widget?id=clock-paper"))
        var queue = WijetiURLQueue()
        XCTAssertTrue(queue.isEmpty)
        queue.enqueue(url)
        XCTAssertFalse(queue.isEmpty)
        // Nothing was applied before the drain: a cold start does not touch the store early.
        XCTAssertEqual(queue.pending, [url])

        var applied: [URL] = []
        queue.drain { applied.append($0); return true }
        XCTAssertEqual(applied, [url])
        XCTAssertTrue(queue.isEmpty)
    }

    func testDrainKeepsOrderAndDropsRefusedLinks() throws {
        let first = try XCTUnwrap(URL(string: "wijeti://add-widget?id=weather-glass"))
        let bad = try XCTUnwrap(URL(string: "wijeti://add-widget?id=nope"))
        let last = try XCTUnwrap(URL(string: "wijeti://add-widget?id=clock-paper"))
        var queue = WijetiURLQueue()
        [first, bad, last].forEach { queue.enqueue($0) }

        var applied: [String] = []
        queue.drain { url in
            guard case .success(.addWidget(let preset)) = WijetiWidgetCommandRouter.command(from: url) else {
                return false
            }
            applied.append(preset.id)
            return true
        }
        XCTAssertEqual(applied, ["weather-glass", "clock-paper"])
        XCTAssertTrue(queue.isEmpty, "a refused link must not stay queued and block the next one")
    }

    // MARK: - What a preset writes

    func testPresetLookOverridesTheAppearance() throws {
        let preset = try XCTUnwrap(WijetiWidgetPresetCatalog.preset(id: "glance-dusk"))
        var base = DesktopWidgetAppearance.standard
        base.accentHex = "#111111"
        let styled = preset.appearance(appliedTo: base)
        XCTAssertEqual(styled.materialOverride, preset.material)
        XCTAssertEqual(styled.cornerRadiusOverride, preset.cornerRadius)
        XCTAssertNotEqual(styled.accentHex, "#111111", "a stale accent must not survive the pack")
        XCTAssertNotNil(styled.accentHex)
    }

    @MainActor
    func testPresetAppearanceSurvivesARelaunch() throws {
        let preset = try XCTUnwrap(WijetiWidgetPresetCatalog.preset(id: "clock-paper"))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-preset-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = DesktopBoxStore(storageURL: url)
        var item = DesktopWidgetItem(title: preset.title)
        item.kind = preset.kind
        item.appearance = preset.appearance(appliedTo: item.appearance)
        store.add(item)

        let relaunched = DesktopBoxStore(storageURL: url)
        let restored = try XCTUnwrap(relaunched.items.first { $0.kind == preset.kind })
        XCTAssertEqual(restored.appearance.materialOverride, preset.material)
        XCTAssertEqual(restored.appearance.cornerRadiusOverride, preset.cornerRadius)
        XCTAssertEqual(restored.appearance.accentHex, item.appearance.accentHex)
    }
}
