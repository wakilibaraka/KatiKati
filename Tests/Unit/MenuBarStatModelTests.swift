import XCTest
@testable import KatiKati

final class MenuBarStatModelTests: XCTestCase {
    /// A fresh UUID suite is empty by construction — no teardown needed.
    private func cleanDefaults() -> UserDefaults {
        UserDefaults(suiteName: "MenuBarStatModelTests.\(UUID().uuidString)")!
    }

    func testEveryMetricHasAStyleDomainThatFitsIt() {
        XCTAssertEqual(MenuBarStatModel.styles(for: .cpu), [.percentage, .barGraph, .pieChart])
        XCTAssertEqual(MenuBarStatModel.styles(for: .memory), [.percentage, .barGraph, .pieChart])
        XCTAssertEqual(MenuBarStatModel.styles(for: .gpu), [.percentage, .barGraph, .pieChart])
        XCTAssertEqual(MenuBarStatModel.styles(for: .storage), [.percentage, .available, .used])
        XCTAssertEqual(MenuBarStatModel.styles(for: .battery), [.percentage, .nestedPill, .remainingTime, .watts, .iconOnly])
        XCTAssertEqual(MenuBarStatModel.styles(for: .network), [], "the network readout is speed text, no style")
        for metric in MenuBarMetric.allCases {
            XCTAssertTrue(MenuBarStatModel.styles(for: metric).contains(MenuBarStatModel.defaultStyle(for: metric)) || MenuBarStatModel.styles(for: metric).isEmpty)
        }
    }

    func testUnknownStyleFallsBackToTheDefault() {
        XCTAssertEqual(MenuBarStatModel.style(nil, for: .cpu), .percentage)
        XCTAssertEqual(MenuBarStatModel.style("nonsense", for: .cpu), .percentage)
        XCTAssertEqual(MenuBarStatModel.style("pieChart", for: .battery), .percentage, "battery has no pie")
        XCTAssertEqual(MenuBarStatModel.style("iconOnly", for: .battery), .iconOnly)
        XCTAssertEqual(MenuBarStatModel.style("nestedPill", for: .battery), .nestedPill)
    }

    func testUnsetKeyReadsTheDefaultNotFalse() {
        let defaults = cleanDefaults()
        XCTAssertTrue(MenuBarStatModel.isEnabled(.cpu, defaults: defaults), "the old readout was CPU+MEM: keep it")
        XCTAssertTrue(MenuBarStatModel.isEnabled(.memory, defaults: defaults))
        XCTAssertFalse(MenuBarStatModel.isEnabled(.gpu, defaults: defaults))
        defaults.set(false, forKey: MenuBarStatModel.enabledKey(.cpu))
        XCTAssertFalse(MenuBarStatModel.isEnabled(.cpu, defaults: defaults))
    }

    func testStatusTextFollowsStyleAndMissingReaders() {
        var values = MenuBarStatValues()
        values.cpu = 0.124
        values.memory = 0.61
        values.storageUsed = 0.5
        values.storageFreeBytes = 320_000_000_000
        values.storageTotalBytes = 500_000_000_000
        values.battery = MenuBarBattery(fraction: 0.86, isCharging: true, secondsRemaining: 5040, watts: 18.2)
        values.down = 1_200_000
        values.up = 300_000

        XCTAssertEqual(MenuBarStatModel.statusText(metric: .cpu, style: .percentage, values: values), "12%")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .cpu, style: .barGraph, values: values), "", "drawing styles render an image, no text")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .memory, style: .percentage, values: values), "61%")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .storage, style: .available, values: values), "320.00 GB")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .storage, style: .used, values: values), "180.00 GB")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .iconOnly, values: values), "")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .gpu, style: .percentage, values: values), "–", "no GPU reader result must not read as 0%")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .percentage, values: values), "86%")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .remainingTime, values: values), "1h 24m")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .watts, values: values), "18.2 W")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .network, style: .percentage, values: values), "↓1.2 MB/s ↑300 KB/s")
        // A battery with no estimate reads as missing, never as 0.
        values.battery = MenuBarBattery(fraction: 0.86, isCharging: false)
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .remainingTime, values: values), "–")
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .watts, values: values), "–")
    }

    func testMenuRowsReadNaturally() {
        var values = MenuBarStatValues()
        values.cpu = 0.5
        values.down = 1_200_000
        values.up = 300_000
        XCTAssertEqual(MenuBarStatModel.menuRowText(metric: .cpu, values: values), "50%")
        XCTAssertEqual(MenuBarStatModel.menuRowText(metric: .network, values: values), "↓1.2 MB/s ↑300 KB/s")
        XCTAssertEqual(MenuBarStatModel.menuRowText(metric: .gpu, values: values), "–")
    }

    func testBatterySymbolTracksLevelAndCharger() {
        XCTAssertEqual(MenuBarStatModel.batterySymbol(nil), "battery.0")
        XCTAssertEqual(MenuBarStatModel.batterySymbol(MenuBarBattery(fraction: 0.1, isCharging: false)), "battery.0")
        XCTAssertEqual(MenuBarStatModel.batterySymbol(MenuBarBattery(fraction: 0.95, isCharging: false)), "battery.100")
        XCTAssertEqual(MenuBarStatModel.batterySymbol(MenuBarBattery(fraction: 0.95, isCharging: true)), "battery.100.bolt")
    }

    func testNestedBatteryPillModelAndDynamicSymbol() {
        var values = MenuBarStatValues()
        values.battery = MenuBarBattery(fraction: 0.87, isCharging: false)
        XCTAssertEqual(MenuBarStatModel.statusText(metric: .battery, style: .nestedPill, values: values), "")
        XCTAssertEqual(MenuBarStatModel.batteryPillLabel(values.battery), "87%")
        XCTAssertEqual(MenuBarStatModel.batteryPillLabel(nil), "–")
        XCTAssertEqual(MenuBarStatModel.symbolName(metric: .battery, values: values), "battery.75")

        values.battery = MenuBarBattery(fraction: 0.12, isCharging: true)
        XCTAssertEqual(MenuBarStatModel.symbolName(metric: .battery, values: values), "battery.0.bolt")
        XCTAssertEqual(MenuBarStatModel.symbolName(metric: .cpu, values: values), "cpu")

        XCTAssertEqual(MenuBarStatModel.batteryPillTone(nil), .critical)
        XCTAssertEqual(MenuBarStatModel.batteryPillTone(MenuBarBattery(fraction: 0.15, isCharging: false)), .critical)
        XCTAssertEqual(MenuBarStatModel.batteryPillTone(MenuBarBattery(fraction: 0.20, isCharging: false)), .warning)
        XCTAssertEqual(MenuBarStatModel.batteryPillTone(MenuBarBattery(fraction: 0.44, isCharging: false)), .warning)
        XCTAssertEqual(MenuBarStatModel.batteryPillTone(MenuBarBattery(fraction: 0.45, isCharging: false)), .healthy)
        XCTAssertEqual(MenuBarStatModel.batteryPillTone(MenuBarBattery(fraction: 0.10, isCharging: true)), .charging)
    }

    func testStatusTrioRenderKeyAndHubConfigs() {
        let defaults = cleanDefaults()
        XCTAssertEqual(MenuBarIconMode.current(defaults), .statusTrio)
        XCTAssertEqual(StatusTrioStrokeWeight.current(defaults), .regular)
        XCTAssertEqual(StatusTrioStrokeWeight.bold.lineWidth, 2.0, accuracy: 0.01)

        let s1 = SystemStatus(
            battery: BatteryStatus(level: 81, isCharging: false, isPluggedIn: false),
            wifi: WiFiStatus(isPoweredOn: true, ssid: "Office", rssi: -60),
            volume: VolumeStatus(level: 0.5, isMuted: false)
        )
        let s2 = SystemStatus(
            battery: BatteryStatus(level: 82, isCharging: false, isPluggedIn: false),
            wifi: WiFiStatus(isPoweredOn: true, ssid: "Office", rssi: -62),
            volume: VolumeStatus(level: 0.52, isMuted: false)
        )
        let k1 = StatusTrioRenderKey(status: s1, stroke: .regular, semanticColor: false, showCompactReadout: false, isDarkMenuBar: true, hasUpdateDot: false)
        let k2 = StatusTrioRenderKey(status: s2, stroke: .regular, semanticColor: false, showCompactReadout: false, isDarkMenuBar: true, hasUpdateDot: false)
        XCTAssertNotEqual(k1, k2, "the center readout changes with the battery percentage")
        XCTAssertEqual(k1.primaryBucket, k2.primaryBucket, "the ring changes only in 5% buckets")
        XCTAssertEqual(k1.volumeDots, 2)

        XCTAssertEqual(HubActionSlotID.slots(defaults), [.keepAwake, .darkMode, .captureOCR, .notchToggle])
        defaults.set("emptyTrash,bogus,emptyTrash,lockScreen", forKey: HubActionSlotID.defaultsKey)
        XCTAssertEqual(HubActionSlotID.slots(defaults), [.emptyTrash, .lockScreen, .keepAwake, .darkMode])

        XCTAssertEqual(MenuBarHubTab.visibleTabs(defaults), MenuBarHubTab.allCases)
        defaults.set("schedules,switches", forKey: MenuBarHubTab.visibleTabsKey)
        XCTAssertEqual(MenuBarHubTab.visibleTabs(defaults), [.schedules, .switches])

        XCTAssertEqual(MenuBarRightClickConfig.toggleTokens(defaults), ["keepAwake", "darkMode", "hideDesktopIcons", "muteOutput"])
        defaults.set("darkMode,unknown,muteOutput", forKey: MenuBarRightClickConfig.defaultsKey)
        XCTAssertEqual(MenuBarRightClickConfig.toggleTokens(defaults), ["darkMode", "muteOutput"])
        defaults.set("", forKey: MenuBarRightClickConfig.defaultsKey)
        XCTAssertEqual(MenuBarRightClickConfig.toggleTokens(defaults), [])
    }

    func testStatusTrioMetricDefaultsAndValues() {
        let defaults = cleanDefaults()
        XCTAssertEqual(MenuBarHubPrefs.primaryMetric(defaults), .battery)
        XCTAssertEqual(MenuBarHubPrefs.indicatorMetric(.left, defaults: defaults), .volume)
        XCTAssertEqual(MenuBarHubPrefs.indicatorMetric(.right, defaults: defaults), .memory)
        XCTAssertEqual(MenuBarHubPrefs.indicatorMetric(.bottom, defaults: defaults), .cpu)
        XCTAssertTrue(MenuBarHubPrefs.needsSystemMonitor(defaults))

        for position in StatusTrioIndicatorPosition.allCases {
            defaults.set(StatusTrioIndicatorMetric.off.rawValue, forKey: MenuBarHubPrefs.indicatorKey(position))
        }
        XCTAssertFalse(MenuBarHubPrefs.needsSystemMonitor(defaults))
        defaults.set(StatusTrioPrimaryMetric.cpu.rawValue, forKey: MenuBarHubPrefs.primaryMetricKey)
        XCTAssertTrue(MenuBarHubPrefs.needsSystemMonitor(defaults))

        let status = SystemStatus(
            battery: BatteryStatus(level: 33, isCharging: true, isPluggedIn: true),
            wifi: WiFiStatus(isPoweredOn: true, ssid: "Office", rssi: -60),
            volume: VolumeStatus(level: 0.55, isMuted: false)
        )
        let key = StatusTrioRenderKey(
            status: status,
            stroke: .regular,
            semanticColor: false,
            showCompactReadout: false,
            primaryMetric: .battery,
            leftIndicatorMetric: .volume,
            rightIndicatorMetric: .memory,
            bottomIndicatorMetric: .cpu,
            cpuUsage: 0.91,
            memoryUsage: 0.63,
            isDarkMenuBar: true,
            hasUpdateDot: false
        )
        XCTAssertEqual(key.primaryReadout, "33")
        XCTAssertEqual(key.primaryBucket, 7)
        XCTAssertEqual(key.leftIndicatorLevel, 2)
        XCTAssertEqual(key.rightIndicatorLevel, 2)
        XCTAssertEqual(key.bottomIndicatorLevel, 3)

        let presetKey = StatusTrioRenderKey(
            status: status,
            stroke: .regular,
            semanticColor: false,
            showCompactReadout: false,
            primaryMetric: .battery,
            primaryReadoutOverride: "2.4 W",
            primaryReadoutIsPercent: false,
            primaryFractionOverride: 0.73,
            overridesPrimaryFraction: true,
            isDarkMenuBar: true,
            hasUpdateDot: false)
        XCTAssertEqual(presetKey.primaryReadout, "2.4 W")
        XCTAssertFalse(presetKey.primaryReadoutIsPercent)
        XCTAssertEqual(presetKey.primaryBucket, 15)

        let unavailablePresetKey = StatusTrioRenderKey(
            status: status,
            stroke: .regular,
            semanticColor: false,
            showCompactReadout: false,
            primaryMetric: .battery,
            primaryFractionOverride: nil,
            overridesPrimaryFraction: true,
            isDarkMenuBar: true,
            hasUpdateDot: false)
        XCTAssertNil(unavailablePresetKey.primaryBucket, "an unavailable preset reading must not fall back to battery")
    }

    func testStatusPanelOrderNormalizesSavedValues() {
        XCTAssertEqual(StatusPanelOrder.current(rawValue: "network,unknown,network"), [
            .network, .wifi, .bluetooth, .battery, .audio, .hardware
        ])
        XCTAssertEqual(StatusPanelOrder.current(rawValue: nil), StatusPanelOrder.defaultOrder)
    }

    func testStatusTrioTemplateReadsUnifiedSnapshotValues() {
        var snapshot = StatusTrioSnapshot()
        snapshot.system.cpu = 0.5
        snapshot.gpuUsage = 0.25
        snapshot.inputDeviceName = "USB Mic"
        XCTAssertEqual(StatusTrioTemplate.expand("%cpu %gpu %input", snapshot: snapshot), "50% 25% USB Mic")
    }
}

/// Tier B: an absent or stale module token must never start a module.
final class HubModuleTests: XCTestCase {
    func testNoKeyMeansEveryModuleIsOff() {
        XCTAssertTrue(HubModule.enabled(nil).isEmpty)
        XCTAssertTrue(HubModule.enabled("").isEmpty)
        XCTAssertFalse(HubModule.isEnabled(.audioMixer, raw: nil))
    }

    func testUnknownTokensAreDroppedAndKnownOnesKept() {
        XCTAssertEqual(HubModule.enabled("agents,notAModule,uninstaller"), [.agents, .uninstaller])
        XCTAssertEqual(HubModule.enabled(" , ,"), [])
    }

    func testSerializeIsCanonicalAndRoundTrips() {
        let raw = HubModule.serialize([.uninstaller, .agents])
        XCTAssertEqual(raw, "agents,uninstaller")
        XCTAssertEqual(HubModule.enabled(raw), [.agents, .uninstaller])
        XCTAssertEqual(HubModule.serialize([]), "")
    }

    func testCalendarGridAlignsWeeksAndMarksToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        let month = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24))!
        let cells = HubCalendarGrid.cells(for: month, calendar: calendar, today: today)
        XCTAssertEqual(cells.count, 42)
        // 1 November 2026 is a Sunday, so the month starts in the first column.
        XCTAssertEqual(cells[0].day, 1)
        XCTAssertEqual(cells.firstIndex(where: { $0.isToday }), 23)
        XCTAssertEqual(cells.filter(\.isToday).count, 1)
        XCTAssertEqual(cells[29].day, 30)
        XCTAssertNil(cells[30].day)
        XCTAssertNil(cells[41].day)
    }

    func testCalendarWeekdaysFollowFirstWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let symbols = HubCalendarGrid.weekdaySymbols(calendar)
        XCTAssertEqual(symbols.count, 7)
        XCTAssertEqual(symbols[0], calendar.veryShortWeekdaySymbols[1])
        XCTAssertEqual(symbols[6], calendar.veryShortWeekdaySymbols[0])
    }

    func testDockMenuTilesSwitchWithStateAndStayAtFour() {
        let visible = DockMenuModel.appTiles(isHidden: false, isKept: false)
        let hidden = DockMenuModel.appTiles(isHidden: true, isKept: true)
        XCTAssertEqual(visible.count, 4)
        XCTAssertEqual(hidden.count, 4)
        XCTAssertEqual(visible.map(\.id), ["hide", "newWindow", "pin", "quit"])
        XCTAssertEqual(hidden.map(\.id), ["show", "newWindow", "unpin", "quit"])
        XCTAssertEqual(Set(visible.map(\.symbol)).count, 4)
        let folder = DockMenuModel.fileTiles(isDirectory: true)
        let file = DockMenuModel.fileTiles(isDirectory: false)
        XCTAssertEqual(folder.count, 4)
        XCTAssertEqual(folder.map(\.id), ["open", "reveal", "copy", "trash"])
        XCTAssertNotEqual(folder[0].symbol, file[0].symbol)
        XCTAssertEqual(DockMenuModel.fileStatus(isDirectory: true), "Folder")
        XCTAssertEqual(DockMenuModel.fileStatus(isDirectory: false), "File")
        let strip = DockMenuModel.stripTiles()
        XCTAssertEqual(strip.count, 4)
        XCTAssertEqual(strip.map(\.id), ["settings", "controlCenter", "autoHide", "position"])
        XCTAssertEqual(Set(strip.map(\.symbol)).count, 4)
        XCTAssertEqual(StripPlacement.allCases.map(DockMenuModel.stripPlacementToken), ["Bottom", "Left", "Right"])
    }

    func testSwitchRowsThatRepeatAnActionTileAreFlagged() {
        let slots: [HubActionSlotID] = [.keepAwake, .darkMode, .notchToggle, .captureOCR]
        XCTAssertTrue(HubSwitchID.system(.keepAwake).isDuplicated(by: slots))
        XCTAssertTrue(HubSwitchID.system(.darkMode).isDuplicated(by: slots))
        XCTAssertTrue(HubSwitchID.surface(.notch).isDuplicated(by: slots))
        XCTAssertFalse(HubSwitchID.system(.hideDesktopIcons).isDuplicated(by: slots))
        XCTAssertFalse(HubSwitchID.surface(.nowPlaying).isDuplicated(by: slots))
    }

    func testLayoutWidthsDefaultToHalfAndIgnoreUnknownTokens() {
        let suite = UserDefaults(suiteName: "hub.layout.\(UUID().uuidString)")!
        XCTAssertEqual(HubActionLayout.widths(suite), [.half, .half, .half, .half])
        suite.set("full,bogus,half", forKey: HubActionLayout.widthsKey)
        XCTAssertEqual(HubActionLayout.widths(suite), [.full, .half, .half, .half])
        XCTAssertEqual(HubActionLayout.serializeWidths([.full]), "full,half,half,half")
    }

    func testCaretTracksIconCentreAndNeverLeavesThePanel() {
        XCTAssertEqual(HubCaretPlan.centerX(iconCenter: 190, panelWidth: 380), 190)
        XCTAssertEqual(HubCaretPlan.centerX(iconCenter: 0, panelWidth: 380), 33)
        XCTAssertEqual(HubCaretPlan.centerX(iconCenter: 400, panelWidth: 380), 347)
        XCTAssertEqual(HubCaretPlan.centerX(iconCenter: 10, panelWidth: 40), 20)
    }
}

final class HubAppearanceTests: XCTestCase {
    func testPresetParsingDefaultsToGlass() {
        XCTAssertEqual(HubAppearancePreset.parse(nil), .glass)
        XCTAssertEqual(HubAppearancePreset.parse("bogus"), .glass)
        XCTAssertEqual(HubAppearancePreset.parse("solid"), .solid)
        XCTAssertEqual(HubAppearancePreset.allCases.count, 4)
        XCTAssertEqual(Set(HubAppearancePreset.allCases.map(\.title)).count, 4)
    }

    func testMoreContrastMeansMoreScrimAndMoreCardFill() {
        let ordered = HubAppearancePreset.allCases
        let scrims = ordered.map(\.plateScrim)
        let cards = ordered.map(\.cardScale)
        XCTAssertEqual(scrims, scrims.sorted())
        XCTAssertEqual(cards, cards.sorted())
        XCTAssertLessThan(HubAppearancePreset.glass.plateScrim, HubAppearancePreset.contrast.plateScrim)
        XCTAssertGreaterThan(HubAppearancePreset.glass.plateScrim, 0, "even glass keeps a legibility floor")
        XCTAssertEqual(HubAppearancePreset.allCases.filter { $0.accentTint > 0 }, [.tinted])
    }

    func testSecondaryInkNeverFallsBelowTheReadableFloor() {
        for preset in HubAppearancePreset.allCases {
            XCTAssertGreaterThanOrEqual(preset.secondaryInk, HubReadability.minimumSecondaryInk)
        }
        XCTAssertEqual(HubReadability.secondaryInk(0.2), HubReadability.minimumSecondaryInk)
        XCTAssertEqual(HubReadability.secondaryInk(0.95), 0.95)
        XCTAssertEqual(HubReadability.secondaryInk(1.4), 1)
    }
}
final class StatusTrioIconSceneTests: XCTestCase {
    private func makeKey(size: Double = 24) -> StatusTrioRenderKey {
        let status = SystemStatus(
            battery: BatteryStatus(level: 81, isCharging: false, isPluggedIn: false),
            wifi: WiFiStatus(isPoweredOn: true, ssid: "Office", rssi: -60),
            volume: VolumeStatus(level: 0.5, isMuted: false)
        )
        return StatusTrioRenderKey(status: status, stroke: .regular, semanticColor: false,
                                  showCompactReadout: false, isDarkMenuBar: true, hasUpdateDot: false,
                                  iconSize: size)
    }

    func testSceneClampsSideToSupportedRange() {
        XCTAssertEqual(StatusTrioIconScene(key: makeKey(size: 10)).side, 16, accuracy: 0.01)
        XCTAssertEqual(StatusTrioIconScene(key: makeKey(size: 50)).side, 36, accuracy: 0.01)
        XCTAssertEqual(StatusTrioIconScene(key: makeKey(size: 24)).side, 24, accuracy: 0.01)
    }

    func testSceneGeometryFollowsSide() {
        let scene = StatusTrioIconScene(key: makeKey(size: 24))
        XCTAssertEqual(scene.center, CGPoint(x: 12, y: 12))
        XCTAssertEqual(scene.radius, 8.4, accuracy: 0.01)
        XCTAssertEqual(scene.arcFraction, 260.0 / 360.0, accuracy: 0.0001)
        XCTAssertGreaterThan(scene.lineWidth, 0)
    }

    func testScenePreservesStyleAndRegions() {
        let key = makeKey(size: 24)
        let scene = StatusTrioIconScene(key: key)
        XCTAssertEqual(scene.stroke, key.stroke)
        XCTAssertEqual(scene.ringShape, key.ringShape)
        XCTAssertEqual(scene.topMarker, .battery)
        XCTAssertEqual(scene.middleContent, .metric(.battery))
        XCTAssertEqual(scene.volumeDots, key.volumeDots)
    }

    func testSceneIsHashableAndEqualForSameKey() {
        let a = StatusTrioIconScene(key: makeKey(size: 24))
        let b = StatusTrioIconScene(key: makeKey(size: 24))
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
    }

    func testSceneSideOverride() {
        let scene = StatusTrioIconScene(key: makeKey(size: 24), side: 36)
        XCTAssertEqual(scene.side, 36, accuracy: 0.01)
    }
}

final class StatusTrioIconSceneRegionTests: XCTestCase {
    private func makeKey(size: Double, charging: Bool = false, lpm: Bool = false, muted: Bool = false) -> StatusTrioRenderKey {
        var status = SystemStatus(
            battery: BatteryStatus(level: 40, isCharging: charging, isPluggedIn: charging),
            wifi: WiFiStatus(isPoweredOn: true, ssid: "Office", rssi: -60),
            volume: VolumeStatus(level: 0.5, isMuted: muted)
        )
        status.battery.facts.isLowPowerMode = lpm
        let key = StatusTrioRenderKey(status: status, stroke: .regular, semanticColor: false,
                                     showCompactReadout: false, isDarkMenuBar: true, hasUpdateDot: false,
                                     iconSize: size)
        return key
    }

    func testTopMarkerRegions() {
        let charging = StatusTrioIconScene(key: makeKey(size: 24, charging: true))
        XCTAssertEqual(charging.topMarker, .charging)
        let lpm = StatusTrioIconScene(key: makeKey(size: 24, lpm: true))
        XCTAssertEqual(lpm.topMarker, .lowPowerMode)
        let normal = StatusTrioIconScene(key: makeKey(size: 24))
        XCTAssertEqual(normal.topMarker, .battery)
    }

    func testFooterContentRegions() {
        let scene = StatusTrioIconScene(key: makeKey(size: 24))
        // volume level 0.5 -> 2 dots
        if case .volumeDots(let n) = scene.footerContent {
            XCTAssertGreaterThan(n, 0)
        } else {
            XCTFail("expected volume dots")
        }
    }

    func testGeometryAcrossSizes() {
        for size in [16.0, 20.0, 24.0, 28.0, 32.0, 36.0] {
            let scene = StatusTrioIconScene(key: makeKey(size: size))
            XCTAssertEqual(scene.side, CGFloat(size), accuracy: 0.01)
            XCTAssertEqual(scene.radius, CGFloat(size) * 0.35, accuracy: 0.01)
            XCTAssertGreaterThan(scene.lineWidth, 0)
            XCTAssertGreaterThan(scene.center.x, 0)
        }
    }

    func testSceneEqualityDiffersBySize() {
        let a = StatusTrioIconScene(key: makeKey(size: 20))
        let b = StatusTrioIconScene(key: makeKey(size: 24))
        XCTAssertNotEqual(a, b)
    }
}

final class StatusTrioPresetCatalogTests: XCTestCase {
    func testCatalogIsValidAndHas28Presets() {
        XCTAssertTrue(StatusTrioPresetCatalog.isValid)
        XCTAssertEqual(StatusTrioPresetCatalog.all.count, 28)
        XCTAssertEqual(StatusTrioPresetCatalog.reference.count, 13)
        XCTAssertEqual(StatusTrioPresetCatalog.original.count, 15)
    }

    func testPresetIdsAreUnique() {
        let ids = StatusTrioPresetCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testTemplateTokensResolve() {
        for preset in StatusTrioPresetCatalog.all {
            let tokens = StatusTrioPresetCatalog.templateTokens(in: preset.template)
            XCTAssertTrue(tokens.allSatisfy(StatusTrioPresetCatalog.allowedTokens.contains),
                          "unknown token in \(preset.id): \(tokens)")
        }
    }

    func testUnknownPresetIdDrops() {
        XCTAssertNil(StatusTrioPresetCatalog.preset(id: "does.not.exist"))
        XCTAssertNil(StatusTrioPresetCatalog.preset(id: ""))
    }

    func testPresetLookupReturnsMatching() {
        XCTAssertEqual(StatusTrioPresetCatalog.preset(id: "kk.ring.katiTrio")?.kind, .ring)
        XCTAssertEqual(StatusTrioPresetCatalog.preset(id: "ref.network")?.kind, .text)
    }
}

final class MenuBarInstanceStoreTests: XCTestCase {
    private func cleanDefaults() -> UserDefaults {
        UserDefaults(suiteName: "MenuBarInstanceStoreTests.\(UUID().uuidString)")!
    }

    func testNormalizeKeepsPrimaryAndCapsKnownInstancesAtTwenty() {
        let many = (0..<25).map { i in
            MenuBarInstance(id: "test.\(i)", kind: .text, presetID: "ref.cpu", enabled: true, template: "%cpu")
        }
        let invalid = MenuBarInstance(id: "invalid", kind: .text, presetID: "unknown", enabled: true, template: "%cpu")
        let normalized = MenuBarInstanceStore.normalize(many + [invalid])
        XCTAssertEqual(normalized.count, MenuBarInstanceStore.maxInstances)
        XCTAssertEqual(normalized.first, MenuBarInstanceStore.primaryInstance)
        XCTAssertFalse(normalized.contains { $0.presetID == "unknown" })
    }

    func testNormalizeEmptyFallsBackToPrimary() {
        XCTAssertEqual(MenuBarInstanceStore.normalize([]), [MenuBarInstanceStore.primaryInstance])
    }

    func testMigratedIncludesEnabledMetrics() {
        let defaults = cleanDefaults()
        defaults.set(false, forKey: MenuBarStatModel.masterEnabledKey)
        defaults.set(true, forKey: MenuBarStatModel.enabledKey(.cpu))
        defaults.set(true, forKey: MenuBarStatModel.enabledKey(.gpu))
        let migrated = MenuBarInstanceStore.migrated(defaults: defaults)
        XCTAssertTrue(migrated.contains { $0.id == "primary" })
        XCTAssertTrue(migrated.contains { $0.id == "metric.cpu" })
        XCTAssertTrue(migrated.contains { $0.id == "metric.gpu" })
    }

    func testCurrentRoundTripsSavedInstances() {
        let defaults = cleanDefaults()
        let instances = [MenuBarInstanceStore.primaryInstance]
        MenuBarInstanceStore.save(instances, defaults: defaults)
        XCTAssertEqual(MenuBarInstanceStore.current(defaults), instances)
    }

    func testSyncingMetricTogglesEnabled() {
        let defaults = cleanDefaults()
        _ = MenuBarInstanceStore.migrated(defaults: defaults)
        let after = MenuBarInstanceStore.syncingMetric(.cpu, enabled: true, defaults: defaults)
        XCTAssertTrue(after.first { $0.id == "metric.cpu" }?.enabled ?? false)
        let off = MenuBarInstanceStore.syncingMetric(.cpu, enabled: false, defaults: defaults)
        XCTAssertFalse(off.first { $0.id == "metric.cpu" }?.enabled ?? true)
    }

    func testCanAddRespectsCap() {
        let full = [MenuBarInstanceStore.primaryInstance] + (0..<(MenuBarInstanceStore.maxInstances - 1)).map { i in
            MenuBarInstance(id: "full.\(i)", kind: .text, presetID: "ref.cpu", enabled: true, template: "%cpu")
        }
        let known = [MenuBarInstanceStore.primaryInstance]
        XCTAssertTrue(MenuBarInstanceStore.canAdd(known))
        XCTAssertFalse(MenuBarInstanceStore.canAdd(full))
    }

    func testPrimaryCannotBeDisabledOrReordered() {
        let defaults = cleanDefaults()
        MenuBarInstanceStore.save([MenuBarInstanceStore.primaryInstance], defaults: defaults)
        XCTAssertEqual(MenuBarInstanceStore.setEnabled(id: "primary", enabled: false, defaults: defaults),
                       [MenuBarInstanceStore.primaryInstance])
        XCTAssertEqual(MenuBarInstanceStore.moving(id: "primary", by: 1, defaults: defaults),
                       [MenuBarInstanceStore.primaryInstance])
    }

    func testInvalidTemplateIsDiscarded() {
        let invalid = MenuBarInstance(id: "bad.template", kind: .text, presetID: "ref.cpu",
                                      enabled: true, template: "%secret")
        XCTAssertEqual(MenuBarInstanceStore.normalize([invalid]), [MenuBarInstanceStore.primaryInstance])
    }

    func testAddingUnknownPresetReturnsNil() {
        let defaults = cleanDefaults()
        _ = MenuBarInstanceStore.migrated(defaults: defaults)
        XCTAssertNil(MenuBarInstanceStore.adding(presetID: "nope", defaults: defaults))
    }
}



final class StatusTrioConsumerCounterTests: XCTestCase {
    func testInitiallyNotRunning() {
        var c = StatusTrioConsumerCounter()
        XCTAssertFalse(c.isRunning)
        XCTAssertEqual(c.consumers, 0)
    }

    func testAcquireReturnsFirstOnly() {
        var c = StatusTrioConsumerCounter()
        XCTAssertTrue(c.acquire(), "first acquire transitions 0->1")
        XCTAssertFalse(c.acquire(), "second acquire is not first")
        XCTAssertTrue(c.isRunning)
        XCTAssertEqual(c.consumers, 2)
    }

    func testTwentyInstancesShareOneServiceLifetime() {
        var c = StatusTrioConsumerCounter()
        let starts = (0..<MenuBarInstanceStore.maxInstances).filter { _ in c.acquire() }.count
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(c.consumers, MenuBarInstanceStore.maxInstances)
        for index in 0..<MenuBarInstanceStore.maxInstances {
            XCTAssertEqual(c.release(), index == MenuBarInstanceStore.maxInstances - 1)
        }
        XCTAssertFalse(c.isRunning)
    }

    func testReleaseReturnsLastOnly() {
        var c = StatusTrioConsumerCounter()
        _ = c.acquire()
        _ = c.acquire()
        XCTAssertFalse(c.release(), "first release leaves one consumer")
        XCTAssertTrue(c.isRunning)
        XCTAssertTrue(c.release(), "second release transitions to zero")
        XCTAssertFalse(c.isRunning)
        XCTAssertEqual(c.consumers, 0)
    }

    func testExtraReleaseIsNoOp() {
        var c = StatusTrioConsumerCounter()
        XCTAssertFalse(c.release())
        XCTAssertFalse(c.isRunning)
    }
}

final class HardwareRingCardModelTests: XCTestCase {
    func testCardsClampAndFormat() {
        let cards = HardwareRingCardModel.cards(cpu: 1.5, gpu: nil, memory: 0.4, diskUsed: 0.7,
                                               diskFreeBytes: 10, diskTotalBytes: 100)
        XCTAssertEqual(cards.count, 4)
        XCTAssertEqual(cards.first { $0.kind == .cpu }?.topText, "100%")
        XCTAssertEqual(cards.first { $0.kind == .gpu }?.topText, "–")
        XCTAssertEqual(cards.first { $0.kind == .gpu }?.centerText, "–")
    }

    func testRamCenterBytes() {
        let cards = HardwareRingCardModel.cards(cpu: 0.1, gpu: 0.2, memory: 0.3, diskUsed: 0.4,
                                               diskFreeBytes: 50, diskTotalBytes: 100, memoryUsedBytes: 4_000_000_000)
        let ram = cards.first { $0.kind == .ram }!
        XCTAssertNotEqual(ram.centerText, "–")
    }
}

final class WiFiLinkDetailsTests: XCTestCase {
    func testSNR() {
        var d = WiFiLinkDetails(ssid: "x", rssi: -50, noise: -90, channel: 36, band: "5 GHz", transmitRate: 866)
        XCTAssertEqual(d.snr, 40)
        d.noise = 0
        XCTAssertNil(d.snr)
    }

    func testEquality() {
        let a = WiFiLinkDetails()
        let b = WiFiLinkDetails()
        XCTAssertEqual(a, b)
    }
}

final class BatteryDetailsTests: XCTestCase {
    func testFormattingFallbacks() {
        let d = BatteryDetails()
        XCTAssertEqual(d.formattedVoltage, "–")
        XCTAssertEqual(d.formattedCurrent, "–")
        XCTAssertEqual(d.formattedCycles, "–")
        XCTAssertEqual(d.formattedHealth, "–")
    }

    func testVoltageConversion() {
        let d = BatteryDetails(registry: ["Voltage": 12345], powerSource: nil)
        XCTAssertEqual(d.voltage!, 12.345, accuracy: 0.001)
    }
}

final class PowerFlowTests: XCTestCase {
    func testMeasuredBranchesOnly() {
        let flow = PowerFlow.make(inputWatts: 30, batteryWatts: 10, isCharging: true, systemInputWatts: nil)
        XCTAssertEqual(flow.inputWatts, 30)
        XCTAssertEqual(flow.batteryWatts, 10)
        XCTAssertEqual(flow.systemWatts!, 20, accuracy: 0.001)
    }

    func testNoFabricatedZero() {
        let flow = PowerFlow.make(inputWatts: nil, batteryWatts: nil, isCharging: false, systemInputWatts: nil)
        XCTAssertFalse(flow.hasMeasuredBranch)
    }
}

final class EnergyImpactModelTests: XCTestCase {
    func testRankedCapsAndSorts() {
        let now: TimeInterval = 100
        let samples = [
            EnergyImpactSample(timestamp: 90, pid: 1, name: "A", cpuActivity: 10, energyJoules: 5),
            EnergyImpactSample(timestamp: 95, pid: 2, name: "B", cpuActivity: 20, energyJoules: nil),
        ]
        let rows = EnergyImpactModel.ranked(samples: samples, now: now, window: 60, limit: 1)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.name, "A")
    }

    func testWindowExcludesOld() {
        let now: TimeInterval = 100
        let samples = [EnergyImpactSample(timestamp: 10, pid: 1, name: "A", cpuActivity: 10, energyJoules: 5)]
        XCTAssertTrue(EnergyImpactModel.ranked(samples: samples, now: now, window: 60).isEmpty)
    }
}
