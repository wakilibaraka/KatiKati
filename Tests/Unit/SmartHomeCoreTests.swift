import XCTest
@testable import KatiKati

// HC-8 — the smart home's arithmetic, tested by numbers.
//
// The plan format, the projection and the scene planner are pure, so they are pinned here: a decoded
// document, a drag that lands where the pointer did, and a scene that only sends what changed.

final class SmartHomeCoreTests: XCTestCase {
    // MARK: - Plan format

    func testDemoPlanCarriesEveryPromisedPiece() {
        let plan = SmartHomePlan.demo
        XCTAssertEqual(plan.rooms.count, 3)
        XCTAssertEqual(plan.lights.count, 4)
        XCTAssertEqual(plan.acs.count, 1)
        XCTAssertEqual(plan.scenes.map(\.id), ["cozy", "movie", "night"])
        XCTAssertEqual(plan.demoDevices.count, 5)
        XCTAssertFalse(plan.floorBounds.isEmpty)
    }

    func testPlanDecodesADocumentThatOmitsOptionalSections() throws {
        let json = """
        {"name":"Flat","rooms":[{"id":"a","name":"One","rect":[0,0,3,2]}],
         "lights":[{"id":"a.l","name":"Lamp","room":"a","pos":[1,1],"capabilities":["brightness","color"]}]}
        """
        let plan = try JSONDecoder().decode(SmartHomePlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.name, "Flat")
        XCTAssertEqual(plan.furniture.count, 0)
        XCTAssertEqual(plan.levels.count, 0)
        XCTAssertEqual(plan.camera.azimuth, SmartHomeCamera().azimuth)
        XCTAssertEqual(plan.lights.first?.capabilitiesSet, ["brightness", "color"])
    }

    func testPlanRoundTripsThroughTheEncoder() throws {
        let store = SmartHomePlanStore()
        let decoded = try store.decode(try store.encode(.demo))
        XCTAssertEqual(decoded.rooms.map(\.id), SmartHomePlan.demo.rooms.map(\.id))
        XCTAssertEqual(decoded.scenes.count, SmartHomePlan.demo.scenes.count)
        XCTAssertEqual(decoded.lights.first?.pos, SmartHomePlan.demo.lights.first?.pos)
    }

    func testAnEmptyPlanIsRefusedRatherThanSilentlyReplacingTheHome() {
        let store = SmartHomePlanStore()
        XCTAssertThrowsError(try store.decode(Data("{}".utf8)))
        XCTAssertThrowsError(try store.decode(Data("not json".utf8)))
    }

    // MARK: - Projection

    func testProjectionRoundTripsADragInMetres() throws {
        let plan = SmartHomePlan.demo
        let projection = SmartHomeFloorPlanLayout.projection(for: plan, size: CGSize(width: 640, height: 420))
        let origin = projection.point(0, 0)
        let moved = projection.point(0.5, 0.25)
        let offset = try XCTUnwrap(projection.planOffset(
            forScreenDelta: CGSize(width: moved.x - origin.x, height: moved.y - origin.y)))
        XCTAssertEqual(offset.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(offset.z, 0.25, accuracy: 0.0001)
    }

    func testElevationIsClampedSoThePlanNeverCollapses() {
        let plan = SmartHomePlan.demo
        let flat = SmartHomeFloorPlanLayout.projection(for: plan, size: CGSize(width: 400, height: 300),
                                                       azimuth: 0, elevation: 0)
        XCTAssertEqual(flat.elevation, 15)
        let overhead = SmartHomeFloorPlanLayout.projection(for: plan, size: CGSize(width: 400, height: 300),
                                                           azimuth: 0, elevation: 180)
        XCTAssertEqual(overhead.elevation, 85)
    }

    func testRoomsAnswerByPosition() throws {
        let plan = SmartHomePlan.demo
        XCTAssertEqual(SmartHomeFloorPlanLayout.room(at: SmartHomePoint(1, 1), in: plan)?.id, "living")
        XCTAssertEqual(SmartHomeFloorPlanLayout.room(at: SmartHomePoint(7, 1), in: plan)?.id, "kitchen")
        XCTAssertNil(SmartHomeFloorPlanLayout.room(at: SmartHomePoint(40, 40), in: plan))
    }

    // MARK: - Scenes

    func testSceneAppliesTheWildcardThenTheSpecificDevice() throws {
        let plan = SmartHomePlan.demo
        let movie = try XCTUnwrap(plan.scene("movie"))
        let planned = SmartHomeScenePlanner.plans(for: movie, devices: plan.demoDevices)
        let ceiling = try XCTUnwrap(planned.first { $0.planID == "living.main" })
        let strip = try XCTUnwrap(planned.first { $0.planID == "living.tv" })
        let ac = try XCTUnwrap(planned.first { $0.planID == "living.ac" })
        XCTAssertFalse(ceiling.state.isOn)
        XCTAssertTrue(strip.state.isOn)
        XCTAssertEqual(strip.state.brightness, 0.9, accuracy: 0.0001)
        XCTAssertEqual(strip.state.colorHex, "#6a4cff")
        XCTAssertEqual(ac.state.targetTemperature, 23, accuracy: 0.0001)
    }

    func testSceneSendsOnlyWhatChanged() throws {
        let plan = SmartHomePlan.demo
        let movie = try XCTUnwrap(plan.scene("movie"))
        let first = SmartHomeScenePlanner.commands(for: movie, devices: plan.demoDevices)
        XCTAssertTrue(first.contains(.setPower(deviceID: "demo:living.tv", on: true)))

        let settled = SmartHomeScenePlanner.plans(for: movie, devices: plan.demoDevices)
        let second = SmartHomeScenePlanner.commands(for: movie, devices: settled)
        XCTAssertTrue(second.isEmpty)
    }

    func testAllOffSceneTurnsEveryLampOff() throws {
        let plan = SmartHomePlan.demo
        let on = plan.demoDevices.map { device -> SmartHomeDevice in
            device.with(state: SmartHomeDeviceState(isOn: true, brightness: 0.6, colorHex: "#ffffff",
                                                    targetTemperature: 22, currentTemperature: nil))
        }
        let night = try XCTUnwrap(plan.scene("night"))
        let planned = SmartHomeScenePlanner.plans(for: night, devices: on)
        XCTAssertEqual(planned.filter { $0.kind == .light && $0.state.isOn }.map(\.planID), ["bedroom.lamp"])
    }

    // MARK: - Simulated backend

    func testSimulatedProviderAppliesPowerAndBrightness() async throws {
        let plan = SmartHomePlan.demo
        let provider = SimulatedProvider(plan: plan)
        let initial = try await provider.devices(in: plan)
        let lamp = try XCTUnwrap(initial.first { $0.planID == "living.main" })
        XCTAssertFalse(lamp.state.isOn)

        try await provider.send(.setPower(deviceID: lamp.id, on: true), in: plan)
        try await provider.send(.setBrightness(deviceID: lamp.id, value: 0.4), in: plan)

        let after = try await provider.devices(in: plan)
        let updated = try XCTUnwrap(after.first { $0.planID == "living.main" })
        XCTAssertTrue(updated.state.isOn)
        XCTAssertEqual(updated.state.brightness, 0.4, accuracy: 0.0001)
    }

    func testSimulatedProviderClampsTemperatureAndRefusesUnknownDevices() async throws {
        let plan = SmartHomePlan.demo
        let provider = SimulatedProvider(plan: plan)
        try await provider.send(.setTargetTemperature(deviceID: "demo:living.ac", celsius: 40), in: plan)
        let devices = try await provider.devices(in: plan)
        XCTAssertEqual(devices.first { $0.kind == .airConditioner }?.state.targetTemperature, 30)

        do {
            try await provider.send(.setPower(deviceID: "nope", on: true), in: plan)
            XCTFail("an unknown device must not be silently accepted")
        } catch {
            XCTAssertTrue(error is SmartHomeProviderError)
        }
    }

    @MainActor
    func testStoreTracksItsHoldersAndReleasesThem() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartHomeStoreTests-\(UUID().uuidString)")
        let store = SmartHomeStore(planStore: SmartHomePlanStore(directory: directory),
                                   providers: [SimulatedProvider()])
        XCTAssertFalse(store.isHeld)
        store.hold()
        XCTAssertTrue(store.isHeld)
        store.hold()
        store.release()
        XCTAssertTrue(store.isHeld)
        store.release()
        XCTAssertFalse(store.isHeld)
        XCTAssertEqual(store.plan.rooms.count, 3)
    }

    // MARK: - Providers

    func testPlanMatcherMapsABridgeNameOntoThePlan() throws {
        let match = SmartHomePlanMatcher.match(kind: .light, name: "  ceiling light ",
                                               id: "hue:4", plan: .demo)
        XCTAssertEqual(match.planID, "living.main")
        XCTAssertEqual(match.roomID, "living")
        XCTAssertEqual(match.position, SmartHomePoint(2.9, 2.3))
    }

    func testPlanMatcherKeepsAStrangerDeviceVisible() {
        let match = SmartHomePlanMatcher.match(kind: .light, name: "Guest Lamp",
                                               id: "hue:99", plan: .demo)
        XCTAssertEqual(match.planID, "hue:99")
        XCTAssertEqual(match.roomID, "living")
        XCTAssertNotNil(match.position)
    }

    func testDeviceIDPrefixesAreStrippedAtTheEdge() {
        XCTAssertEqual(HueProvider.bridgeID("hue:12"), "12")
        XCTAssertEqual(HomeAssistantProvider.entity("ha:light.hall"), "light.hall")
        XCTAssertEqual(HomebridgeProvider.uniqueID("hb:abc"), "abc")
        XCTAssertEqual(SmartLifeProvider.tuyaID("tuya:bf01"), "bf01")
    }

    func testTuyaSignatureIsCanonicalAndKeyed() {
        XCTAssertEqual(TuyaSignature.sha256Hex(""),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(TuyaSignature.stringToSign(method: "GET", path: "/v1.0/token",
                                                  query: "grant_type=1", body: ""),
                       "GET\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n\n"
                       + "/v1.0/token?grant_type=1")
        let first = TuyaSignature.sign(clientID: "id", clientSecret: "secret", accessToken: "token",
                                       timestamp: "1", nonce: "n", stringToSign: "line")
        let again = TuyaSignature.sign(clientID: "id", clientSecret: "secret", accessToken: "token",
                                       timestamp: "1", nonce: "n", stringToSign: "line")
        let other = TuyaSignature.sign(clientID: "id", clientSecret: "other", accessToken: "token",
                                       timestamp: "1", nonce: "n", stringToSign: "line")
        XCTAssertEqual(first, again)
        XCTAssertNotEqual(first, other)
        XCTAssertEqual(first, first.uppercased())
    }

    func testColourConversionsAgreeWithWhiteAndRed() throws {
        let white = try XCTUnwrap(SmartHomeColor.cieXY(hex: "#ffffff"))
        XCTAssertEqual(white.x, 0.3127, accuracy: 0.01)
        XCTAssertEqual(white.y, 0.3290, accuracy: 0.01)
        XCTAssertEqual(SmartHomeColor.hex(r: 1, g: 0, b: 0), "#ff0000")
        XCTAssertEqual(SmartHomeColor.components(hex: "#6a4cff")?.r ?? 0, 106.0 / 255, accuracy: 0.0001)
        XCTAssertNotNil(SmartHomeColor.tuyaHSV(hex: "#00ff00"))
    }

    // MARK: - Registration

    func testSmartHomePageIsInTheDefaultNotchRoster() {
        let visible = NotchPage.visible(teleprompter: false, mirror: true, layout: NotchPageLayout())
        XCTAssertTrue(visible.contains(.smartHome))
        XCTAssertEqual(NotchPage(rawValue: 15), .smartHome)
        // The owner's widget dashboard keeps its own case; the new page must not take it over.
        XCTAssertNotEqual(NotchPage.smartHome, NotchPage.home)
        XCTAssertEqual(NotchPage.smartHome.navigationPage, .smartHome)
    }

    func testHomeIsTheFirstSideDeckRailPage() {
        XCTAssertEqual(SideDeckRailLayout.pages.first, .home)
        XCTAssertEqual(SideDeckRailLayout.groupedItemCount, 17)
        XCTAssertEqual(SideDeckTab.home.title, String(localized: "Smart Home"))
        XCTAssertNotEqual(SideDeckTab.home.symbol, SideDeckTab.windows.symbol)
    }

    // MARK: - Setup sheet credentials

    /// The sheet only enables Connect once every field its backend's `isConfigured` reads is filled,
    /// so what it writes has to read back as configured — and a missing field must not.
    func testEveryBackendReadsBackTheCredentialsTheSetupSheetWrites() throws {
        let suite = "SmartHomeSetupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = SmartHomeEphemeralSecrets()
        let providers = SmartHomeProviderFactory.providers(defaults: defaults, secrets: secrets)
        func backend(_ id: SmartHomeProviderID) throws -> SmartHomeProvider {
            try XCTUnwrap(providers.first { $0.id == id })
        }

        for id in [SmartHomeProviderID.philipsHue, .homeAssistant, .homebridge] {
            let bridge = try backend(id)
            SmartHomeSettings.setEnabled(true, for: id, in: defaults)
            defaults.set("http://bridge.local", forKey: SmartHomeSettings.addressKey(id))
            XCTAssertFalse(bridge.isConfigured, "\(id) is not configured without its token")
            secrets.setSecret("secret", for: id, name: id == .philipsHue ? "username" : "token")
            XCTAssertTrue(bridge.isConfigured, "\(id) reads back the address and token the sheet saved")
        }

        let smartLife = try backend(.smartLife)
        SmartHomeSettings.setEnabled(true, for: .smartLife, in: defaults)
        secrets.setSecret("client", for: .smartLife, name: "clientID")
        secrets.setSecret("secret", for: .smartLife, name: "clientSecret")
        XCTAssertFalse(smartLife.isConfigured, "Smart Life is not configured without a device")
        defaults.set("bf123, bf456", forKey: SmartHomeSettings.extraKey(.smartLife, "devices"))
        XCTAssertTrue(smartLife.isConfigured, "Smart Life reads back its client id, secret and devices")

        SmartHomeSettings.setEnabled(false, for: .smartLife, in: defaults)
        XCTAssertFalse(smartLife.isConfigured, "switching a backend off unconfigures it")
    }

    func testTheClosedPillIsOffByDefault() {
        let suite = "SmartHomePillTests.\(UUID().uuidString)"
        let defaults = try? XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults?.removePersistentDomain(forName: suite) }
        XCTAssertEqual(defaults?.object(forKey: SmartHomePillPreferences.enabledKey) as? Bool, nil)
    }

    // MARK: - Climate readout & connection health (SH-1)

    func testClimateReadoutFormatsTemperatureAndHumidity() {
        var state = SmartHomeDeviceState.off
        XCTAssertNil(state.climateReadout)
        state.currentTemperature = 23.6
        XCTAssertEqual(state.climateReadout, "24°")
        state.currentHumidity = 51.4
        XCTAssertEqual(state.climateReadout, "24° · 51%")
        state.currentTemperature = nil
        XCTAssertEqual(state.climateReadout, "51%")
    }

    func testFailedConnectionsSummarizesOnlyFailedProvidersInOrder() {
        let map: [SmartHomeProviderID: SmartHomeConnectionState] = [
            .simulated: .simulated,
            .philipsHue: .connected,
            .homeAssistant: .failed("Timeout"),
            .homebridge: .notConfigured,
            .smartLife: .failed("Auth")
        ]
        let failed = SmartHomeStore.failedConnections(in: map)
        XCTAssertEqual(failed.map(\.id), [.homeAssistant, .smartLife])
        XCTAssertEqual(failed.map(\.message), ["Timeout", "Auth"])
    }

    func testColorHexRoundTripClampsOutOfRangeChannels() throws {
        XCTAssertEqual(SmartHomeColor.hex(r: 1.4, g: -0.2, b: 0.5), "#ff0080")
        let parsed = try XCTUnwrap(SmartHomeColor.components(hex: "#4cc9f0"))
        XCTAssertEqual(SmartHomeColor.hex(r: parsed.r, g: parsed.g, b: parsed.b), "#4cc9f0")
    }

    // MARK: - Closed-Notch Pill Action (SH-4)

    func testClosedPillActionDefaultsToTogglePrimaryLightAndPersists() throws {
        let suite = "SmartHomePillActionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SmartHomePillPreferences.action(in: defaults), .togglePrimaryLight)
        defaults.set(SmartHomeClosedPillAction.runCozyScene.rawValue, forKey: SmartHomePillPreferences.actionKey)
        XCTAssertEqual(SmartHomePillPreferences.action(in: defaults), .runCozyScene)
    }

    @MainActor
    func testPerformClosedPillActionTogglesPrimaryLightAndOpensHomePage() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartHomePillExec.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SmartHomeStore(
            planStore: SmartHomePlanStore(directory: directory),
            providers: [SimulatedProvider(plan: .demo)]
        )

        // Default action turns on first lamp when all are off, then turns it off again.
        await store.performClosedPillAction(.togglePrimaryLight)
        XCTAssertTrue(store.devices.first(where: { $0.kind == .light })?.state.isOn == true)

        await store.performClosedPillAction(.togglePrimaryLight)
        XCTAssertTrue(store.devices.filter { $0.kind == .light }.allSatisfy { !$0.state.isOn })

        var opened = false
        await store.performClosedPillAction(.openHomePage) { opened = true }
        XCTAssertTrue(opened)
    }

    // MARK: - Scene Scheduling (SH-5)

    @MainActor
    func testScheduleCoordinatorArmsOnlyWhenEnabledAndFiresDueRule() throws {
        let suite = "SmartHomeScheduleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var firedScenes: [String] = []
        let coordinator = SmartHomeScheduleCoordinator(defaults: defaults) { firedScenes.append($0) }
        XCTAssertFalse(coordinator.isTimerArmed, "zero timer when no rules exist")

        let calendar = Calendar.current
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 18, minute: 59, second: 0))!
        let disabled = SmartHomeScheduleRule(id: "r1", sceneID: "cozy", trigger: .time(hour: 19, minute: 0), isEnabled: false)
        coordinator.save([disabled], now: base)
        XCTAssertFalse(coordinator.isTimerArmed, "zero timer when all rules are disabled")

        let enabled = SmartHomeScheduleRule(id: "r1", sceneID: "cozy", trigger: .time(hour: 19, minute: 0), isEnabled: true)
        coordinator.save([enabled], now: base)
        XCTAssertTrue(coordinator.isTimerArmed, "coalesced timer arms when an enabled rule exists")

        let due = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 19, minute: 0, second: 0))!
        coordinator.fireDueRules(now: due)
        XCTAssertEqual(firedScenes, ["cozy"])

        coordinator.save([], now: due)
        XCTAssertFalse(coordinator.isTimerArmed, "timer disarms when rules are cleared")
    }

    // MARK: - SH-7 levels

    func testAddingAFirstLevelKeepsEveryRoomOnLevelOne() {
        var plan = SmartHomePlan.demo
        let second = plan.addLevel(named: "  Attic ")
        XCTAssertEqual(plan.levels.map(\.id), ["level-1", second])
        XCTAssertEqual(plan.levels.last?.name, "Attic")
        XCTAssertEqual(plan.slice(level: "level-1").rooms.count, 3)
        XCTAssertTrue(plan.slice(level: second).rooms.isEmpty)
        XCTAssertTrue(plan.slice(level: second).lights.isEmpty)
    }

    func testSliceFollowsRoomsToTheirLamps() {
        var plan = SmartHomePlan.demo
        let upstairs = plan.addLevel()
        plan.rooms[2].level = upstairs   // bedroom
        let up = plan.slice(level: upstairs)
        XCTAssertEqual(up.rooms.map(\.id), ["bedroom"])
        XCTAssertEqual(up.lights.map(\.id), ["bedroom.lamp"])
        XCTAssertFalse(plan.slice(level: "level-1").lights.contains { $0.room == "bedroom" })
    }

    func testRemovingALevelMovesItsRoomsInsteadOfDeletingThem() {
        var plan = SmartHomePlan.demo
        let upstairs = plan.addLevel()
        plan.rooms[2].level = upstairs
        plan.removeLevel(upstairs)
        XCTAssertEqual(plan.rooms.count, 3)
        XCTAssertEqual(plan.slice(level: "level-1").rooms.count, 3)
        plan.removeLevel("level-1")
        XCTAssertTrue(plan.levels.isEmpty)
        XCTAssertTrue(plan.rooms.allSatisfy { $0.level == nil })
    }

    func testSingleStoreyPlanAndUnknownLevelAreShownWhole() {
        let plan = SmartHomePlan.demo
        XCTAssertEqual(plan.slice(level: nil), plan)
        XCTAssertEqual(plan.slice(level: "nope"), plan)
    }

    func testRenameIgnoresBlankNames() {
        var plan = SmartHomePlan.demo
        let id = plan.addLevel()
        plan.renameLevel(id, to: "   ")
        XCTAssertNotEqual(plan.levels.last?.name, "")
        plan.renameLevel(id, to: "Loft")
        XCTAssertEqual(plan.levels.last?.name, "Loft")
    }

    // MARK: - SH-8 energy

    private func ledgerDevices(on: Bool, brightness: Double = 1) -> [SmartHomeDevice] {
        var devices = SmartHomePlan.demo.demoDevices
        for index in devices.indices {
            devices[index].state.isOn = on
            devices[index].state.brightness = brightness
        }
        return devices
    }

    func testEnergyAccruesOnlyBetweenSamplesAtThePreviousDraw() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let t0 = Date(timeIntervalSince1970: TimeInterval(1_799_971_200 + 3600)) // 01:00 UTC
        var ledger = SmartHomeEnergyLedger()
        let types = ["living.main": "ceiling"]
        ledger.record(devices: ledgerDevices(on: true), lightTypes: types, now: t0, calendar: calendar)
        XCTAssertEqual(ledger.wattHours(on: t0, calendar: calendar), 0)   // first sample is a baseline only
        ledger.record(devices: ledgerDevices(on: false), lightTypes: types,
                      now: t0.addingTimeInterval(3600), calendar: calendar)
        // One hour of: ceiling 12 + floor 9... demo has no `type` map for others → 8 W each, TV strip/desk 8.
        let expected = 12.0 + 8 + 8 + 8 + SmartHomeEnergyLedger.airConditionerWatts
        XCTAssertEqual(ledger.wattHours(on: t0, calendar: calendar), expected, accuracy: 0.001)
        // Nothing accrues while everything was off.
        ledger.record(devices: ledgerDevices(on: false), lightTypes: types,
                      now: t0.addingTimeInterval(7200), calendar: calendar)
        XCTAssertEqual(ledger.wattHours(on: t0, calendar: calendar), expected, accuracy: 0.001)
    }

    func testEnergySplitsAnIntervalAtMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midnight = Date(timeIntervalSince1970: TimeInterval(1_799_971_200 + 86400))
        var ledger = SmartHomeEnergyLedger()
        ledger.record(devices: ledgerDevices(on: true), lightTypes: [:],
                      now: midnight.addingTimeInterval(-1800), calendar: calendar)
        ledger.record(devices: ledgerDevices(on: false), lightTypes: [:],
                      now: midnight.addingTimeInterval(5400), calendar: calendar)
        let before = ledger.wattHours(on: midnight.addingTimeInterval(-60), calendar: calendar)
        let after = ledger.wattHours(on: midnight.addingTimeInterval(60), calendar: calendar)
        XCTAssertEqual(after / before, 3, accuracy: 0.001)   // 1.5 h after vs 0.5 h before
    }

    func testEnergyRoundTripsWithoutTheTransientBaseline() throws {
        var ledger = SmartHomeEnergyLedger()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.record(devices: ledgerDevices(on: true), lightTypes: [:], now: t)
        ledger.record(devices: ledgerDevices(on: false), lightTypes: [:], now: t.addingTimeInterval(3600))
        var decoded = try JSONDecoder().decode(SmartHomeEnergyLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(decoded.days, ledger.days)
        // Offline time is never counted: a fresh launch has no baseline.
        decoded.record(devices: ledgerDevices(on: true), lightTypes: [:], now: t.addingTimeInterval(86400 * 3))
        XCTAssertEqual(decoded.days, ledger.days)
        XCTAssertEqual(ledger.topDevices(1, endingAt: t).first?.id, "living.ac")
    }

    func testBrightnessScalesLampDrawAndOffIsZero() {
        var device = SmartHomePlan.demo.demoDevices[0]
        device.state.isOn = true
        device.state.brightness = 0.5
        XCTAssertEqual(SmartHomeEnergyLedger.watts(for: device, lightType: "ceiling"), 6, accuracy: 0.001)
        device.state.isOn = false
        XCTAssertEqual(SmartHomeEnergyLedger.watts(for: device, lightType: "ceiling"), 0)
    }

    // MARK: - Store & Provider Reliability

    @MainActor
    func testStoreIncludesAllProvidersByDefaultAndClearsStaleErrors() async throws {
        final class LateConfiguredProvider: SmartHomeProvider, @unchecked Sendable {
            let id: SmartHomeProviderID = .philipsHue
            var isConfigured = false
            var shouldFail = true

            func devices(in plan: SmartHomePlan) async throws -> [SmartHomeDevice] {
                if shouldFail { throw SmartHomeProviderError("Offline") }
                return [SmartHomeDevice(
                    id: "hue:1", planID: "living.main", name: "Ceiling Light",
                    roomID: "living", kind: .light, capabilities: [.brightness],
                    state: .off, provider: .philipsHue, position: SmartHomePoint(1, 1)
                )]
            }

            func send(_ command: SmartHomeCommand, in plan: SmartHomePlan) async throws {}
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartHomeLateProvider.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "SmartHomeLateProvider.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Default init registers every backend so unconfigured providers connect once configured.
        let defaultStore = SmartHomeStore(
            planStore: SmartHomePlanStore(directory: dir),
            providerDefaults: defaults,
            providerSecrets: SmartHomeEphemeralSecrets(),
            energyDefaults: defaults
        )
        await defaultStore.refresh()
        XCTAssertEqual(defaultStore.connections[.philipsHue], .notConfigured)

        let late = LateConfiguredProvider()
        let store = SmartHomeStore(
            planStore: SmartHomePlanStore(directory: dir),
            providers: [SimulatedProvider(plan: .demo), late],
            energyDefaults: defaults
        )
        late.isConfigured = true
        await store.refresh()
        XCTAssertEqual(store.lastError, "Offline")
        XCTAssertTrue(store.isShowingDemoDevices)

        // Simulated control must succeed without rolling back while a real provider had an error.
        let demoLamp = try XCTUnwrap(store.devices.first(where: { $0.kind == .light }))
        await store.setPower(demoLamp, on: true)
        XCTAssertTrue(store.devices.first(where: { $0.id == demoLamp.id })?.state.isOn == true)

        late.shouldFail = false
        await store.refresh()
        XCTAssertNil(store.lastError)
        XCTAssertFalse(store.isShowingDemoDevices)
        XCTAssertEqual(store.connections[.philipsHue], .connected)
    }

    @MainActor
    func testEnergySnapshotDoesNotMutateOrPersistDefaults() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartHomeSnapshot.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "SmartHomeSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SmartHomeStore(
            planStore: SmartHomePlanStore(directory: dir),
            providers: [SimulatedProvider(plan: .demo)],
            energyDefaults: defaults
        )
        let lamp = try XCTUnwrap(store.devices.first(where: { $0.kind == .light }))
        await store.setPower(lamp, on: true)
        let baselineData = defaults.data(forKey: SmartHomeStore.energyDefaultsKey)

        let future = Date().addingTimeInterval(3600)
        let snapshot = store.energySnapshot(now: future)
        XCTAssertGreaterThan(snapshot.wattHours(on: future), 0)
        XCTAssertEqual(defaults.data(forKey: SmartHomeStore.energyDefaultsKey), baselineData)
    }

    @MainActor
    func testInitDoesNotWriteEnergyDefaultsOrPostSyncNotification() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartHomeInitNoWrite.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "SmartHomeInitNoWrite.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var notificationCount = 0
        let token = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in notificationCount += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        _ = SmartHomeStore(
            planStore: SmartHomePlanStore(directory: dir),
            providers: [SimulatedProvider(plan: .demo)],
            energyDefaults: defaults
        )
        XCTAssertNil(defaults.data(forKey: SmartHomeStore.energyDefaultsKey))
        XCTAssertEqual(notificationCount, 0)
    }

    @MainActor
    func testScheduleCoordinatorUsesInjectedSunTimes() throws {
        let suite = "SmartHomeSolarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        let customSunset = calendar.date(byAdding: .hour, value: 17, to: day)!
        var fired: [String] = []
        let coordinator = SmartHomeScheduleCoordinator(
            defaults: defaults,
            sunTimesProvider: { _ in SunTimes(sunrise: day.addingTimeInterval(6 * 3600), sunset: customSunset) },
            onFire: { fired.append($0) }
        )
        let rule = SmartHomeScheduleRule(id: "solar", sceneID: "night", trigger: .sunset(offsetMinutes: 0))
        coordinator.save([rule], now: customSunset.addingTimeInterval(-60))
        coordinator.fireDueRules(now: customSunset)
        XCTAssertEqual(fired, ["night"])
    }

    func testSmartLifeACUses22CDefaultAndSwitchPowerCode() {
        let parsed = SmartLifeProvider.parseDevice(
            result: ["name": "Bedroom AC", "category": "kt", "status": []],
            identifier: "ac1",
            plan: .demo
        )
        XCTAssertEqual(parsed.device.kind, .airConditioner)
        XCTAssertEqual(parsed.device.state.targetTemperature, 22, accuracy: 0.001)
        XCTAssertEqual(parsed.powerCode, "switch")
        XCTAssertEqual(SmartLifeProvider.powerCode(for: "tuya:living.ac", knownCode: nil, in: .demo), "switch")
        XCTAssertEqual(SmartLifeProvider.powerCode(for: "tuya:living.main", knownCode: nil, in: .demo), "switch_led")
    }

    func testNextIDSkipsCollisionsAfterDeletionAndLevelSliceFiltersRooms() {
        XCTAssertEqual(SmartHomePlan.nextID(prefix: "room", existing: ["room-2"]), "room-1")
        XCTAssertEqual(SmartHomePlan.nextID(prefix: "room", existing: ["room-1", "room-2"]), "room-3")

        var plan = SmartHomePlan.demo
        let second = plan.addLevel(named: "Upstairs")
        plan.rooms[1].level = second
        XCTAssertEqual(plan.slice(level: "level-1").rooms.map(\.id), ["living", "bedroom"])
        XCTAssertEqual(plan.slice(level: second).rooms.map(\.id), ["kitchen"])
    }

    // MARK: - SH-6 offline alerts

    func testConnectionWatchUsesTheFirstMapAsABaseline() {
        var watch = SmartHomeConnectionWatch()
        XCTAssertTrue(watch.observe([.philipsHue: .failed("Down")]).isEmpty,
                      "an already-absent bridge is not news at launch")
    }

    func testConnectionWatchReportsOneEdgePerFailureAndRecovery() {
        var watch = SmartHomeConnectionWatch()
        _ = watch.observe([.philipsHue: .connected])

        let offline = watch.observe([.philipsHue: .failed("Timeout")])
        XCTAssertEqual(offline.map(\.provider), [.philipsHue])
        XCTAssertEqual(offline.first?.kind, .offline)
        XCTAssertEqual(offline.first?.message, "Timeout")

        XCTAssertTrue(watch.observe([.philipsHue: .failed("Timeout")]).isEmpty,
                      "a repeated failure is the same outage")

        let recovered = watch.observe([.philipsHue: .connected])
        XCTAssertEqual(recovered.map(\.provider), [.philipsHue])
        XCTAssertEqual(recovered.first?.kind, .recovered)
    }

    func testConnectionWatchIgnoresUnconfiguredAndConnecting() {
        var watch = SmartHomeConnectionWatch()
        _ = watch.observe([.homeAssistant: .connected])
        XCTAssertTrue(watch.observe([.homeAssistant: .notConfigured]).isEmpty)
        XCTAssertTrue(watch.observe([.homeAssistant: .connecting]).isEmpty)
        XCTAssertTrue(watch.observe([.homeAssistant: .connected]).isEmpty)
    }

    func testOfflineAlertsAreOffByDefault() throws {
        let suite = "SmartHomeOfflineTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(SmartHomeOfflineAlertPreferences.isEnabled(in: defaults))
        defaults.set(true, forKey: SmartHomeOfflineAlertPreferences.enabledKey)
        XCTAssertTrue(SmartHomeOfflineAlertPreferences.isEnabled(in: defaults))
    }
}
