import XCTest
@testable import KatiKati

final class SkyPaletteTests: XCTestCase {
    func testAllThirtyLooksAreDistinctAndInRange() {
        var seen = Set<String>()
        for phase in SolarPhase.allCases {
            for sky in WallpaperSky.allCases {
                let s = SkyPalette.stops(phase: phase, sky: sky)
                for c in [s.top, s.bottom] {
                    XCTAssertTrue((0...1).contains(c.r) && (0...1).contains(c.g) && (0...1).contains(c.b))
                }
                seen.insert("\(s.top)\(s.bottom)")
            }
        }
        XCTAssertEqual(seen.count, 30)
    }

    func testClearKeepsBaseAndStormIsDarkerThanClearByDay() {
        let clear = SkyPalette.stops(phase: .day, sky: .clear)
        XCTAssertEqual(clear.top, SkyRGB(r: 48.0 / 255, g: 140.0 / 255, b: 236.0 / 255))
        let storm = SkyPalette.stops(phase: .day, sky: .storm)
        XCTAssertLessThan(storm.top.b, clear.top.b)
    }

    func testSunTimesParse() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let t = try XCTUnwrap(SunTimes.parse(sunrise: "2026-10-11T07:12", sunset: "2026-10-11T18:22", calendar: cal))
        XCTAssertEqual(cal.component(.hour, from: t.sunrise!), 7)
        XCTAssertEqual(cal.component(.minute, from: t.sunset!), 22)
        XCTAssertNil(SunTimes.parse(sunrise: nil, sunset: "2026-10-11T18:22", calendar: cal))
        XCTAssertNil(SunTimes.parse(sunrise: "garbage", sunset: "x", calendar: cal))
    }

    // DW-12 — the painted sky the renderer uses.
    func testVividStaysInRangeAndPushesSaturation() {
        let flat = SkyRGB(r: 0.40, g: 0.50, b: 0.60)
        let vivid = WallpaperArt.vivid(flat, 0.24)
        for c in [vivid, WallpaperArt.vivid(SkyRGB(r: 0, g: 0, b: 1), 0.9),
                  WallpaperArt.vivid(SkyRGB(r: 1, g: 1, b: 0.98), 0.9)] {
            XCTAssertTrue((0...1).contains(c.r) && (0...1).contains(c.g) && (0...1).contains(c.b))
        }
        XCTAssertLessThan(vivid.r, flat.r)
        XCTAssertGreaterThan(vivid.b, flat.b)
    }

    func testLightIsBuiltFromTheEnvironmentAndHorizonTakesTheGlow() {
        let env = TerrainMimicCatalog.environment(scene: .alpine, phase: .golden, sky: .clear)
        let light = WallpaperArt.light(for: env)
        XCTAssertEqual(light.light, env.glow)
        // The horizon is the brightest stop and sits above the warmed sky bottom.
        XCTAssertGreaterThan(light.horizon.r + light.horizon.g + light.horizon.b,
                             light.haze.r + light.haze.g + light.haze.b)
        XCTAssertGreaterThan(light.horizon.g, env.skyBottom.g)
        // Zenith is the darkest stop.
        XCTAssertLessThan(light.zenith.r + light.zenith.g + light.zenith.b,
                          light.upper.r + light.upper.g + light.upper.b)
    }

    func testCrestFadesTowardTheNearestBandAndHazeGrowsWithDistance() {
        let count = 3
        let crests = (0..<count).map { WallpaperArt.crestStrength(index: $0, of: count, glow: 0.6) }
        XCTAssertEqual(crests, crests.sorted(by: >))
        XCTAssertTrue(crests.allSatisfy { (0...1).contains($0) })
        let hazes = (0..<count).map { WallpaperArt.hazeStrength(index: $0, of: count) }
        XCTAssertEqual(hazes, hazes.sorted(by: >))
        XCTAssertTrue(hazes.allSatisfy { (0...0.5).contains($0) })
    }

    func testMaterialKeepsLuminanceAndTakesTheSceneHue() {
        let band = SkyRGB(r: 0.30, g: 0.42, b: 0.62)
        func luma(_ c: SkyRGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        for scene in WallpaperScene.allCases {
            let m = WallpaperArt.material(band, scene: scene)
            XCTAssertTrue((0...1).contains(m.r) && (0...1).contains(m.g) && (0...1).contains(m.b))
            XCTAssertEqual(luma(m), luma(band), accuracy: 0.18)
        }
        // Countryside foliage is greener than the blue band it comes from; alpine rock is the same family.
        let grass = WallpaperArt.material(band, scene: .countryside)
        XCTAssertGreaterThan(grass.g, band.g)
        XCTAssertLessThan(grass.b, band.b)
    }

    func testEachSceneGivesItsBandsTheirOwnSummit() {
        for scene in WallpaperScene.allCases {
            let peaks = (0..<3).map { WallpaperArt.peakX(scene: scene, layer: $0, of: 3) }
            XCTAssertTrue(peaks.allSatisfy { (0...1).contains($0) })
            if scene != .city { XCTAssertEqual(Set(peaks).count, 3) }
        }
    }

    func testCragReliefIsBoundedAndDiffersPerBand() {
        let xs = stride(from: 0.0, through: 1.0, by: 0.01)
        for layer in 0..<3 {
            let values = xs.map { WallpaperArt.crag(x: $0, layer: layer) }
            XCTAssertTrue(values.allSatisfy { $0 >= -1.001 && $0 <= 1.001 })
        }
        XCTAssertNotEqual(WallpaperArt.crag(x: 0.42, layer: 0), WallpaperArt.crag(x: 0.42, layer: 1))
    }
    // MARK: - DW-13 · nature scenes, per-display rotation and the clock widget

    func testEveryPinnedNatureSceneResolvesToItsOwnPicture() {
        let pins: [(WallpaperTerrain, WallpaperScene)] = [
            (.forest, .forest), (.river, .river), (.mountain, .mountain), (.hill, .hill),
            (.plain, .plain), (.grass, .grass), (.flower, .flower)
        ]
        for (pin, scene) in pins {
            XCTAssertEqual(TerrainMimicCatalog.resolve(pin), scene)
        }
    }

    func testAutoResolvesPlaceNamesToNatureScenes() {
        XCTAssertEqual(TerrainMimicCatalog.resolve(.auto, cityName: "Black Forest"), .forest)
        XCTAssertEqual(TerrainMimicCatalog.resolve(.auto, cityName: "River Nile Camp"), .river)
        XCTAssertEqual(TerrainMimicCatalog.resolve(.auto, cityName: "Mountain View"), .mountain)
        XCTAssertEqual(TerrainMimicCatalog.resolve(.auto, cityName: "Lavender Fields"), .flower)
    }

    func testDisplaysRotateThroughTheNatureListByDefault() {
        let scenes = TerrainMimicCatalog.scenes(for: .auto, latitude: 0, cityName: "Nairobi", displayCount: 3)
        XCTAssertEqual(scenes.count, 3)
        XCTAssertEqual(Set(scenes).count, 3, "each display must get a different scene")
        XCTAssertTrue(scenes.allSatisfy { TerrainMimicCatalog.natureRotation.contains($0) })
    }

    func testAPinnedSceneStaysOnEveryDisplay() {
        XCTAssertEqual(TerrainMimicCatalog.scenes(for: .forest, displayCount: 2), [.forest, .forest])
        XCTAssertEqual(TerrainMimicCatalog.scenes(for: .flower, displayCount: 1), [.flower])
    }

    func testEverySceneProducesThreeLayersAndAccentHues() {
        for scene in WallpaperScene.allCases {
            for phase in SolarPhase.allCases {
                let environment = TerrainMimicCatalog.environment(scene: scene, phase: phase, sky: .clear)
                XCTAssertEqual(environment.layers.count, 3)
                XCTAssertEqual(environment.accent.count, 3)
                for colour in environment.layers + environment.accent + [environment.skyTop, environment.skyBottom, environment.glow] {
                    XCTAssertTrue((0...1).contains(colour.r) && (0...1).contains(colour.g) && (0...1).contains(colour.b))
                }
            }
        }
    }

    func testSceneSignatureSeparatesNatureScenes() {
        let atmosphere = SkyAtmosphere.plan(phase: .day, sky: .clear, date: Date(timeIntervalSince1970: 0), seed: 1)
        let signatures = WallpaperScene.allCases.map {
            WallpaperFrameSignature.of(TerrainMimicCatalog.environment(scene: $0, phase: .day, sky: .clear), atmosphere)
        }
        XCTAssertEqual(Set(signatures).count, WallpaperScene.allCases.count)
    }

    private func fixedDate() -> Date {
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 29
        components.hour = 18; components.minute = 5
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)!
    }

    func testClockFormatterIsLocaleAndTimeZoneStable() throws {
        let date = fixedDate()
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(WallpaperClockFormatter.time(date, uses24Hour: false, locale: locale, timeZone: utc), "6:05")
        XCTAssertEqual(WallpaperClockFormatter.time(date, uses24Hour: true, locale: locale, timeZone: utc), "18:05")
        XCTAssertEqual(WallpaperClockFormatter.meridiem(date, uses24Hour: false, locale: locale, timeZone: utc), "PM")
        XCTAssertEqual(WallpaperClockFormatter.meridiem(date, uses24Hour: true, locale: locale, timeZone: utc), "")
        XCTAssertEqual(WallpaperClockFormatter.day(date, locale: locale, timeZone: utc), "Sunday, 29 November")
    }

    func testWeatherLineReadsLikeTheWidget() {
        XCTAssertEqual(WallpaperClockFormatter.weather(temperatureCelsius: 18.4, condition: "Partly cloudy"),
                       "18° · Partly cloudy")
        XCTAssertEqual(WallpaperClockFormatter.weather(temperatureCelsius: 18.4, condition: ""), "18°")
        XCTAssertNil(WallpaperClockFormatter.weather(temperatureCelsius: nil, condition: "Rain"))
    }

    func testGeneratedCaptureSurvivesPruningViaTheOriginalsArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-original-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = WallpaperCache.generatedDirectory(in: root)
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        let frame = generated.appendingPathComponent("terrain-mountain-dawn-clear-100x100-abc123.png")
        try Data([1, 2, 3]).write(to: frame)
        let originals = WallpaperCache.originalsDirectory(in: root)

        let saved = WallpaperOriginalArchive.preserve(
            frame, screenKey: "screen-1", generatedDirectory: generated, originalsDirectory: originals
        )
        XCTAssertNotEqual(saved, frame)
        XCTAssertTrue(WallpaperOriginalArchive.isRestorable(saved))

        try FileManager.default.removeItem(at: frame) // the cache rotation prunes it
        XCTAssertFalse(WallpaperOriginalArchive.isRestorable(frame))
        XCTAssertTrue(WallpaperOriginalArchive.isRestorable(saved))
        XCTAssertEqual(try Data(contentsOf: saved), Data([1, 2, 3]))
    }

    func testUserFileOutsideTheCacheIsReferencedInPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-original-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = WallpaperCache.generatedDirectory(in: root)
        let userPicture = root.appendingPathComponent("me.jpg")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([9]).write(to: userPicture)
        XCTAssertEqual(WallpaperOriginalArchive.preserve(
            userPicture, screenKey: "screen-1",
            generatedDirectory: generated, originalsDirectory: WallpaperCache.originalsDirectory(in: root)
        ), userPicture)
    }

    func testWidgetConfigRoundTripsThroughUserDefaults() throws {
        let suite = "wallpaper.widgets.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(WallpaperWidgetStore.load(defaults: defaults), .default)
        var config = WallpaperWidgetConfig.default
        config.lockScreenClock = false
        config.uses24Hour = true
        config.showsWeather = false
        config.style = .bold
        WallpaperWidgetStore.save(config, defaults: defaults)
        XCTAssertEqual(WallpaperWidgetStore.load(defaults: defaults), config)
    }

}
