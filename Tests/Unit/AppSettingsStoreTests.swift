import AppKit
import XCTest

@MainActor
final class AppSettingsStoreTests: XCTestCase {
    func testTrashDefaultsIgnoreLegacyKeyAndPersistIndependently() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: "com.katikati.trash.visible")
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.showTrash)
        store.setShowTrash(false)
        XCTAssertTrue(store.showShelf)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).showTrash)
        store.setShowShelf(false)
        store.setShowTrash(true)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.showTrash)
        XCTAssertFalse(reloaded.showShelf)
    }
    /// Phase 18a: placement defaults to bottom, persists globally and per display.
    func testStripPlacementDefaultsToBottomAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.stripPlacement(forDisplay: "D1"), .bottom)
        store.setStripPlacement(.left)
        store.setStripPlacement(.right, forDisplay: "D2")
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.stripPlacement(forDisplay: "D1"), .left)
        XCTAssertEqual(reloaded.stripPlacement(forDisplay: "D2"), .right)
    }

    /// Live Island surfaces (8b-5): dock island on by default (owner 2026-11-26 — the dock's music
    /// slot is visible out of the box, so the island has to render), notch island on, events
    /// auto-routed; all persist.
    func testLiveIslandSurfaceDefaultsAndPersistence() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.dockIslandEnabled)
        XCTAssertTrue(store.notchIslandEnabled)
        XCTAssertEqual(store.liveEventRoute, .automatic)
        XCTAssertTrue(store.liveEventOSBanners)

        store.setLiveEventOSBanners(false)
        store.setDockIslandEnabled(false)
        store.setNotchIslandEnabled(true)
        store.setLiveEventRoute(.both)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.dockIslandEnabled)
        XCTAssertTrue(reloaded.notchIslandEnabled)
        XCTAssertEqual(reloaded.liveEventRoute, .both)
        XCTAssertFalse(reloaded.liveEventOSBanners)
    }

    func testLockScreenCardDefaultsToStrictOptIn() {
        let defaults = makeDefaults()
        _ = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(defaults.bool(forKey: LiquidExtrasKeys.lockScreenEnabled))
    }

    /// An unknown stored route string must fall back to automatic, never crash or silence events.
    func testUnknownLiveEventRouteFallsBackToAutomatic() {
        let defaults = makeDefaults()
        defaults.set("garbage", forKey: "com.katikati.liveIsland.eventRoute")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).liveEventRoute, .automatic)
    }

    /// 全新安装：钨极自己那条**默认常驻**（owner 2026-09-01），系统 Dock 的镜像种子仍是 1.0。
    func testFreshInstallDefaultsToAlwaysVisibleForTheTaskbar() {
        let defaults = makeDefaults()

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(store.edgeAutoHideDelay), 0)
        XCTAssertEqual(store.nativeDockAutoHideDelay, 1.0)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(store.nativeDockAutoHideDelay), 10)
        XCTAssertNil(defaults.object(forKey: "com.katikati.autoHide.nativeDock.enabled"))
        XCTAssertNil(defaults.object(forKey: "com.katikati.autoHide.edge.enabled"))
    }

    /// ⚠️ 默认改成常驻之后**最容易踩的一处**：remembered 必须仍是有限档。
    /// 它要是跟着变成 `-1`，⌥⇧⌘D 就是从常驻切到常驻——快捷键当场变成空操作。
    func testFreshInstallRemembersAFiniteDelayToToggleBackTo() {
        let defaults = makeDefaults()

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertNotEqual(store.lastEnabledEdgeAutoHideDelay, AppSettingsStore.neverHideDelay)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay, "常驻 → 自动隐藏")
        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverHideDelay, "再按一次切回常驻")
    }

    func testLegacyDisabledEnabledKeyMigratesToNeverHideOnlyWhenKeyExists() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: "com.katikati.autoHide.nativeDock.enabled")
        defaults.set(0.0, forKey: "com.katikati.autoHide.nativeDock.delay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.nativeDockAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(store.nativeDockAutoHideDelay), 0)
        XCTAssertNil(defaults.object(forKey: "com.katikati.autoHide.nativeDock.enabled"))
    }

    func testLegacyEnabledTrueWithZeroDelaySnapsToFiniteMinimum() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "com.katikati.autoHide.nativeDock.enabled")
        defaults.set(0.0, forKey: "com.katikati.autoHide.nativeDock.delay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.nativeDockAutoHideDelay, AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(store.nativeDockAutoHideDelay), 1)
        XCTAssertNil(defaults.object(forKey: "com.katikati.autoHide.nativeDock.enabled"))
    }

    func testLegacyEnabledTrueWithSubMinimumDelaySnapsToFiniteMinimum() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "com.katikati.autoHide.edge.enabled")
        defaults.set(0.05, forKey: "com.katikati.autoHide.edge.delay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(store.edgeAutoHideDelay), 1)
        XCTAssertNil(defaults.object(forKey: "com.katikati.autoHide.edge.enabled"))
    }

    func testSliderDelayMappingKeepsSubMinimumSecondsDistinctFromNeverHide() {
        XCTAssertEqual(AppSettingsStore.delayFromSliderIndex(0), AppSettingsStore.neverHideDelay)
        XCTAssertEqual(AppSettingsStore.delayFromSliderIndex(1), AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.delayFromSliderIndex(30), AppSettingsStore.finiteDelayMax)
        XCTAssertEqual(AppSettingsStore.delayFromSliderIndex(31), AppSettingsStore.neverWakeDelay)

        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(-99.0), 0)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(AppSettingsStore.neverHideDelay), 0)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(0.0), 1)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(0.3), 3)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(1.0), 10)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(3.0), 30)
        XCTAssertEqual(AppSettingsStore.sliderIndexFromDelay(AppSettingsStore.neverWakeDelay), 31)
    }

    func testSnapDelayClampsOnlySentinelBoundsToSpecialStates() {
        XCTAssertEqual(AppSettingsStore.snapDelay(-99.0), AppSettingsStore.neverHideDelay)
        XCTAssertEqual(AppSettingsStore.snapDelay(-0.2), AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.snapDelay(0.0), AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.snapDelay(0.05), AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.snapDelay(0.3), 0.3)
        XCTAssertEqual(AppSettingsStore.snapDelay(3.3), AppSettingsStore.finiteDelayMax)
        XCTAssertEqual(AppSettingsStore.snapDelay(999.0), AppSettingsStore.neverWakeDelay)
        XCTAssertEqual(AppSettingsStore.snapDelay(1.34), 1.3)
    }

    @MainActor
    func testShowShelfDefaultsToOnAndPersists() {
        let defaults = makeDefaults()
        XCTAssertTrue(AppSettingsStore(defaults: defaults).showShelf, "默认显示中转格，升级不改变现有观感")

        let store = AppSettingsStore(defaults: defaults)
        store.setShowShelf(false)
        XCTAssertFalse(store.showShelf)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).showShelf, "关掉后要跨重启保持")

        store.setShowShelf(true)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).showShelf)
    }

    @MainActor
    func testEdgeBarSettingsDefaultProductivityAndRestClampAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.edgeBarPreset, .productivityAndRest, "the default layout")
        XCTAssertEqual(store.edgePrimarySide, .right)
        XCTAssertEqual(store.widgetTiles, WidgetTile.defaultTiles)
        XCTAssertEqual(store.productivityItems, ProductivityItem.allCases)
        XCTAssertEqual(store.edgeGap, 2)
        XCTAssertEqual(store.edgeMargin, 8)
        XCTAssertFalse(store.notesSyncEnabled, "iCloud sync is opt-in")
        XCTAssertEqual(store.edgeActiveSides, [.right])

        store.setEdgeBarPreset(.off)
        XCTAssertTrue(store.edgeActiveSides.isEmpty, "off = no edge slots")
        store.setEdgeBarPreset(.notes)
        store.setEdgePrimarySide(.left)
        XCTAssertNil(store.edgeContent[.left])
        XCTAssertEqual(store.edgeContent[.right], [.notes, .newNote, .widget(.weather), .widget(.nowPlaying), .widget(.bluetooth), .widget(.systemMonitor), .settings])
        store.setProductivityItem(.tasks, enabled: false)
        store.setNotesSyncEnabled(true)
        store.setEdgeGap(0)
        store.setEdgeMargin(-4)
        XCTAssertEqual(store.edgeGap, 0.5, "0.5 pt minimum")
        XCTAssertEqual(store.edgeMargin, 0.5)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.edgeBarPreset, .notes)
        XCTAssertEqual(reloaded.edgePrimarySide, .left)
        XCTAssertFalse(reloaded.productivityItems.contains(.tasks))
        XCTAssertEqual(reloaded.edgeGap, 0.5)
        XCTAssertTrue(reloaded.notesSyncEnabled)
    }

    @MainActor
    func testCustomLayoutSeedsFromTheCurrentPresetAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setEdgeBarPreset(.notes)
        store.setEdgeBarPreset(.custom)
        XCTAssertEqual(store.edgePlacement(of: .notes), .right)
        XCTAssertEqual(store.edgePlacement(of: .status), .hidden, "Notes preset showed no status, so Custom starts hidden")
        XCTAssertEqual(store.edgePlacement(of: .weather), .right)
        store.setEdgePlacement(.left, of: .notes)
        store.setEdgePlacement(.right, of: .status)
        XCTAssertNil(store.edgeContent[.left])
        XCTAssertEqual(store.edgeContent[.right]?.first, .notes)
        XCTAssertTrue(store.edgeContent[.right]?.contains(.status) ?? false)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.edgePlacement(of: .notes), .right)
        XCTAssertEqual(reloaded.edgeContent, store.edgeContent)
        XCTAssertEqual(AppSettingsStore.edgeContent(defaults: defaults), store.edgeContent)
    }

    @MainActor
    func testWidgetTilesDefaultAllKeepCatalogOrderAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setWidgetTile(.weather, enabled: false)
        store.setWidgetTile(.nowPlaying, enabled: false)
        store.setWidgetTile(.bluetooth, enabled: false)
        store.setWidgetTile(.systemMonitor, enabled: false)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).widgetTiles.isEmpty, "an explicit empty list stays empty")
        store.setWidgetTile(.nowPlaying, enabled: true)
        store.setWidgetTile(.weather, enabled: true)
        XCTAssertEqual(store.widgetTiles, [.weather, .nowPlaying], "catalog order, not click order")
        XCTAssertNil(store.edgeContent[.left])
        let tiles = store.edgeContent[.right]?.compactMap { item -> WidgetTile? in
            if case let .widget(tile) = item { return tile }
            return nil
        }
        XCTAssertEqual(tiles, [.weather, .nowPlaying])
        store.setWidgetTile(.weather, enabled: false)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).widgetTiles, [.nowPlaying])
    }

    @MainActor
    func testLauncherSearchPositionDefaultsTopAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.launcherSearchPosition, .top)
        store.setLauncherSearchPosition(.left)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).launcherSearchPosition, .left)
    }

    @MainActor
    func testLauncherLookDefaultsAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.launcherTheme, .system)
        XCTAssertEqual(store.launcherTint, .none)
        XCTAssertEqual(store.launcherIcon, .liquidBento)
        store.setLauncherTheme(.desktop); store.setLauncherTint(.pink); store.setLauncherIcon(.petal)
        let again = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(again.launcherTheme, .desktop)
        XCTAssertEqual(again.launcherTint, .pink)
        XCTAssertEqual(again.launcherIcon, .petal)
    }

    @MainActor
    func testLauncherPinchDefaultsOffAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(store.launcherPinch, "off by default: it clashes with the system Launchpad gesture")
        store.setLauncherPinch(true)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).launcherPinch)
    }

    func testLauncherScrollDirectionDefaultsVerticalAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.launcherScrollDirection, .vertical)
        store.setLauncherScrollDirection(.horizontal)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).launcherScrollDirection, .horizontal)
        defaults.set("bogus", forKey: "com.katikati.launcher.scroll")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).launcherScrollDirection, .vertical)
    }

    @MainActor
    func testControlCenterTogglesDefaultAllAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.controlCenterToggles, QuickToggleID.defaultOrder)
        store.setControlCenterToggle(.wifi, enabled: false)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).controlCenterToggles.contains(.wifi))
        store.setControlCenterToggle(.wifi, enabled: true)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).controlCenterToggles, QuickToggleID.defaultOrder)
    }

    @MainActor
    func testControlCenterToggleOrderPersistsAndInclusionKeepsCustomOrder() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.moveControlCenterToggle(.darkMode, by: 1)
        XCTAssertEqual(Array(store.controlCenterToggles.prefix(2)), [.keepAwake, .darkMode])
        store.moveControlCenterToggle(.darkMode, by: -10)
        XCTAssertEqual(store.controlCenterToggles.first, .darkMode)
        store.moveControlCenterToggle(.darkMode, by: 1)

        store.setControlCenterToggle(.wifi, enabled: false)
        XCTAssertFalse(store.controlCenterToggles.contains(.wifi))
        XCTAssertEqual(Array(store.controlCenterToggles.prefix(2)), [.keepAwake, .darkMode])
        XCTAssertEqual(AppSettingsStore(defaults: defaults).controlCenterToggles, store.controlCenterToggles)

        store.setControlCenterToggle(.wifi, enabled: true)
        XCTAssertEqual(Set(store.controlCenterToggles), Set(QuickToggleID.defaultOrder))
        XCTAssertEqual(Array(store.controlCenterToggles.prefix(2)), [.keepAwake, .darkMode],
                       "re-including a toggle must not clear the custom order")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).controlCenterToggles, store.controlCenterToggles)
    }

    @MainActor
    func testControlCenterWidgetsDefaultThreeAndTolerateGarbage() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.controlCenterWidgets, [.network, .battery, .batteries])
        store.setControlCenterWidget(.battery, enabled: false)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).controlCenterWidgets.contains(.battery))
        defaults.set("battery,bogus,battery", forKey: "com.katikati.controlcenter.widgets")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).controlCenterWidgets, [.battery])
        XCTAssertEqual(TileKind.parse(nil), TileKind.controlCenterDefault)
        XCTAssertEqual(TileKind.parse(""), [])
    }

    @MainActor
    func testControlCenterSizeAnchorAnimationDefaultAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.controlCenterSize, .medium)
        XCTAssertEqual(store.controlCenterAnchor, .top)
        XCTAssertEqual(store.controlCenterAnimation, .instant)
        store.setControlCenterSize(.large)
        store.setControlCenterAnchor(.bottom)
        store.setControlCenterAnimation(.slide)
        let again = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(again.controlCenterSize, .large)
        XCTAssertEqual(again.controlCenterAnchor, .bottom)
        XCTAssertEqual(again.controlCenterAnimation, .slide)
        defaults.set("bogus", forKey: "com.katikati.controlcenter.size")
        defaults.set("bogus", forKey: "com.katikati.controlcenter.anchor")
        defaults.set("bogus", forKey: "com.katikati.controlcenter.animation")
        let fallback = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(fallback.controlCenterSize, .medium)
        XCTAssertEqual(fallback.controlCenterAnchor, .top)
        XCTAssertEqual(fallback.controlCenterAnimation, .instant)
    }

    func testDeckSettingsDefaultsClampAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.deckScale(for: .left), 1)
        XCTAssertEqual(store.deckScale(for: .right), 1)
        XCTAssertTrue(store.deckMagnify, "magnification defaults on")
        XCTAssertFalse(store.deckKeepOpen)
        XCTAssertFalse(store.deckOpenOnHover)
        XCTAssertTrue(store.deckTabPreview)
        XCTAssertEqual(store.edgeTileStyle, .glass)
        XCTAssertEqual(store.deckTabFont, "")
        XCTAssertEqual(store.deckYRatio(for: .left), 0.5)

        store.setDeckScale(9, for: .right)
        store.setDeckScale(0.1, for: .left)
        store.setDeckKeepOpen(true)
        store.setDeckOpenOnHover(true)
        store.setDeckTabPreview(false)
        store.setEdgeTileStyle(.coloured)
        store.setDeckTabFont("Noteworthy-Bold")
        store.setDeckYRatio(-4, for: .left)
        store.setDeckYRatio(0.8, for: .right)
        XCTAssertEqual(store.deckScale(for: .right), 1.6)
        XCTAssertEqual(store.deckScale(for: .left), 0.7)

        let r = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(r.deckScale(for: .right), 1.6)
        XCTAssertEqual(r.deckScale(for: .left), 0.7)
        XCTAssertTrue(r.deckKeepOpen && r.deckOpenOnHover)
        XCTAssertFalse(r.deckTabPreview)
        XCTAssertEqual(r.edgeTileStyle, .coloured)
        XCTAssertEqual(r.deckTabFont, "Noteworthy-Bold")
        XCTAssertEqual(r.deckYRatio(for: .left), 0)
        XCTAssertEqual(r.deckYRatio(for: .right), 0.8)
    }

    @MainActor
    func testBottomGapDefaultsToHuggingClampsAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.bottomGap, 2, "missing key = hugging (owner 2026-10-14)")
        XCTAssertEqual(store.layoutMetrics.bottomGap, 2)

        store.setBottomGap(PanelLayoutMetrics.floatingBottomGap)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).bottomGap, 8, "float survives relaunch")
        XCTAssertEqual(store.layoutMetrics.bottomGap, 8)

        store.setBottomGap(40)
        XCTAssertEqual(store.bottomGap, 12)
        store.setBottomGap(-3)
        XCTAssertEqual(store.bottomGap, 0)
        store.setBottomGap(.nan)
        XCTAssertEqual(store.bottomGap, 8)
    }

    @MainActor
    func testDockPanelHeightDefaultsToFreshInstallHeightAndPersists() {
        let defaults = makeDefaults()
        // DP-7: a fresh install opens as Wide, whose card size is the small bar.
        let freshHeight = DockPanelHeight(clamping: DockStyle.freshInstall.size.barHeight)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight, freshHeight)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.dockPanelHeight"),
                       DockStyle.freshInstall.size.barHeight, "清洗后的值启动即写回")

        let store = AppSettingsStore(defaults: defaults)
        store.setDockPanelHeight(DockPanelHeight(clamping: 70))
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight.points, 70, "条高要跨重启保持")
        XCTAssertEqual(defaults.object(forKey: "com.katikati.dockPanelHeight") as? Double, 70)
    }

    @MainActor
    func testDockPanelHeightRewritesCorruptStoredValueToFreshInstallHeight() {
        let defaults = makeDefaults()
        let freshHeight = DockPanelHeight(clamping: DockStyle.freshInstall.size.barHeight)
        defaults.set("huge", forKey: "com.katikati.dockPanelHeight")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight, freshHeight)
        // 必须**立刻重写**，否则每次启动都要重走一遍回退。
        XCTAssertEqual(defaults.double(forKey: "com.katikati.dockPanelHeight"),
                       DockStyle.freshInstall.size.barHeight)

        defaults.set(Double.nan, forKey: "com.katikati.dockPanelHeight")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight, freshHeight, "NaN 也要回退")

        defaults.set(999, forKey: "com.katikati.dockPanelHeight")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight.points, DockPanelHeight.maximum, "越界夹到范围")
        XCTAssertEqual(defaults.double(forKey: "com.katikati.dockPanelHeight"), DockPanelHeight.maximum)
    }

    @MainActor
    func testLegacyDockSizeMigratesOnceAndIsNeverDeleted() {
        let defaults = makeDefaults()
        defaults.set("extraLarge", forKey: "com.katikati.dockSize")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight.points, 70)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.dockPanelHeight"), 70, "迁移结果写进新键")
        XCTAssertEqual(defaults.string(forKey: "com.katikati.dockSize"), "extraLarge", "旧键只读不删，回滚还读得回")
    }

    @MainActor
    func testNewHeightKeyWinsOverLegacyTier() {
        let defaults = makeDefaults()
        defaults.set("small", forKey: "com.katikati.dockSize")
        defaults.set(63, forKey: "com.katikati.dockPanelHeight")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight.points, 63)
    }

    @MainActor
    func testUnknownLegacyTierFallsBackToFreshInstallHeight() {
        let defaults = makeDefaults()
        defaults.set("gigantic", forKey: "com.katikati.dockSize")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockPanelHeight,
                       DockPanelHeight(clamping: DockStyle.freshInstall.size.barHeight))
        XCTAssertEqual(defaults.string(forKey: "com.katikati.dockSize"), "gigantic", "旧键不动")
    }

    @MainActor
    func testHoverStyleDefaultsToStandardAndPersists() {
        let defaults = makeDefaults()
        XCTAssertEqual(AppSettingsStore(defaults: defaults).hoverStyle, .standard, "全新安装弹应用名气泡（owner 2026-10-21）")

        let store = AppSettingsStore(defaults: defaults)
        store.setHoverStyle(.quiet)
        XCTAssertEqual(store.hoverStyle, .quiet)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).hoverStyle, .quiet, "档位要跨重启保持")

        store.setHoverStyle(.standard)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).hoverStyle, .standard)
    }

    @MainActor
    func testWindowLiftEnabledStaysOffForUpgradersAndPersists() {
        let defaults = makeDefaults()
        // 缺键即关是**拍板过的**，不是漏注册：最大化避让会真的改写别人应用的窗口尺寸，
        // 不能靠一次升级替老用户打开。全新安装那一次由 seed 方法显式写开（见下一条测试），
        // 别顺手把它「修」成 register: true——那会把所有老用户一并打开。
        XCTAssertFalse(AppSettingsStore(defaults: defaults).windowLiftEnabled, "升级上来的老用户维持关")

        let store = AppSettingsStore(defaults: defaults)
        store.setWindowLiftEnabled(true)
        XCTAssertTrue(store.windowLiftEnabled)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).windowLiftEnabled, "开启后要跨重启保持")

        store.setWindowLiftEnabled(false)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).windowLiftEnabled)
    }

    /// 全新安装播种为开（owner 2026-09-01），且**只在键从未写过时**播种。
    func testWindowLiftSeedOnlyAppliesWhenTheUserNeverTouchedIt() {
        let fresh = makeDefaults()
        let store = AppSettingsStore(defaults: fresh)
        store.seedWindowLiftEnabledForFreshInstall(lineage: .pristine)
        XCTAssertTrue(store.windowLiftEnabled, "全新安装播种为开")
        XCTAssertTrue(AppSettingsStore(defaults: fresh).windowLiftEnabled, "要落盘")

        // 用户自己关过：即使 seed 再被调到，也不许覆盖他的选择。
        let chosen = makeDefaults()
        let existing = AppSettingsStore(defaults: chosen)
        existing.setWindowLiftEnabled(true)
        existing.setWindowLiftEnabled(false)
        existing.seedWindowLiftEnabledForFreshInstall(lineage: .pristine)
        XCTAssertFalse(existing.windowLiftEnabled, "键已存在 = 用户拨过，尊重")

        // 幂等：播种后再调一次不改变任何东西。
        store.setWindowLiftEnabled(false)
        store.seedWindowLiftEnabledForFreshInstall(lineage: .pristine)
        XCTAssertFalse(store.windowLiftEnabled)
    }

    @MainActor
    func testNotchStyleSeedPreservesExistingChoices() {
        let fresh = makeDefaults()
        let store = AppSettingsStore(defaults: fresh)
        store.seedNotchStyleForFreshInstall(lineage: .pristine)
        XCTAssertEqual(AppSettingsStore(defaults: fresh).notchSkin, .boring)

        store.setNotchSkin(.liquid)
        store.seedNotchStyleForFreshInstall(lineage: .pristine)
        XCTAssertEqual(store.notchSkin, .liquid)

        let existing = AppSettingsStore(defaults: makeDefaults())
        existing.seedNotchStyleForFreshInstall(lineage: .priorUse)
        XCTAssertEqual(existing.notchSkin, .liquid)
    }

    /// Drag-to-edge snapping is seeded on for a fresh install (2026-11) and nowhere else: snapping
    /// moves windows the user dragged, so an upgrade never turns it on behind their back.
    @MainActor
    func testSnapDragSeedOnlyAppliesToAFreshInstall() {
        let fresh = makeDefaults()
        let store = AppSettingsStore(defaults: fresh)
        XCTAssertFalse(store.snapDragEnabled, "a store read without the seed stays off")
        store.seedSnapDragEnabledForFreshInstall(lineage: .pristine)
        XCTAssertTrue(store.snapDragEnabled, "全新安装播种为开")
        XCTAssertTrue(AppSettingsStore(defaults: fresh).snapDragEnabled, "要落盘")

        // An upgrading user is never seeded, even with the key absent.
        let upgraded = makeDefaults()
        let existing = AppSettingsStore(defaults: upgraded)
        existing.seedSnapDragEnabledForFreshInstall(lineage: .priorUse)
        XCTAssertFalse(existing.snapDragEnabled)

        // An explicit Off survives a second seed call.
        store.setSnapDragEnabled(false)
        store.seedSnapDragEnabledForFreshInstall(lineage: .pristine)
        XCTAssertFalse(store.snapDragEnabled, "键已存在 = 用户拨过，尊重")
    }

    @MainActor
    func testWindowManagementRevampDefaultsNormalizeAndPersist() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.switcherStyle, .list)
        XCTAssertEqual(store.switcherStyleConfig, .standard)
        XCTAssertNil(store.secondarySwitcherKey)
        XCTAssertFalse(store.predictiveRankingEnabled)
        XCTAssertEqual(store.switcherFilterPolicy, WindowFilterPolicy())
        XCTAssertEqual(store.pinnedAppHotkeys, [])
        XCTAssertEqual(store.greenButtonBehavior, .maximizeInCurrentSpace, "maximize is the shipped default")
        XCTAssertEqual(store.greenButtonKeepFullscreenApps, [])
        XCTAssertFalse(store.greenButtonReserveStageManager)
        XCTAssertFalse(store.snapDragEnabled)
        XCTAssertEqual(store.snapPreviewStyle, .outline)
        XCTAssertEqual(store.snapEdgeMargin, 12)

        store.setSwitcherStyle(.carousel)
        store.setSwitcherStyleConfig(WindowSwitcherStyleConfig(iconSize: 999, spacing: -4, rows: 12,
                                                               columns: 2, opacity: 0, animationSpeed: 9,
                                                               keepOpenOnRelease: true))
        store.setSecondarySwitcherKey(ShortcutKey(keyCode: 48, modifiers: ShortcutKey.option | ShortcutKey.command))
        store.setPredictiveRankingEnabled(true)
        store.setSwitcherFilterPolicy(WindowFilterPolicy(currentDisplayOnly: true, showMinimized: false,
                                                         ignoredBundleIDs: ["com.example.ignored"]))
        store.setPinnedAppHotkeys([PinnedAppHotkey(bundleID: "com.apple.Safari",
                                                   key: ShortcutKey(keyCode: 1, modifiers: ShortcutKey.option))])
        store.setGreenButtonBehavior(.maximizeInCurrentSpace)
        store.setGreenButtonKeepFullscreenApps([" com.valvesoftware.steam ", "com.valvesoftware.steam", "tv.plex.desktop"])
        store.setGreenButtonReserveStageManager(true)
        store.setSnapDragEnabled(true)
        store.setSnapPreviewStyle(.filled)
        store.setSnapEdgeMargin(99)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.switcherStyle, .carousel)
        XCTAssertEqual(reloaded.switcherStyleConfig.iconSize, 128)
        XCTAssertEqual(reloaded.switcherStyleConfig.spacing, 0)
        XCTAssertEqual(reloaded.switcherStyleConfig.rows, 8)
        XCTAssertEqual(reloaded.switcherStyleConfig.opacity, 0.2)
        XCTAssertEqual(reloaded.switcherStyleConfig.animationSpeed, 3)
        XCTAssertTrue(reloaded.switcherStyleConfig.keepOpenOnRelease)
        XCTAssertEqual(reloaded.secondarySwitcherKey, ShortcutKey(keyCode: 48, modifiers: ShortcutKey.option | ShortcutKey.command))
        XCTAssertTrue(reloaded.predictiveRankingEnabled)
        XCTAssertTrue(reloaded.switcherFilterPolicy.currentDisplayOnly)
        XCTAssertFalse(reloaded.switcherFilterPolicy.showMinimized)
        XCTAssertEqual(reloaded.switcherFilterPolicy.ignoredBundleIDs, ["com.example.ignored"])
        XCTAssertEqual(reloaded.pinnedAppHotkeys.map(\.bundleID), ["com.apple.Safari"])
        XCTAssertEqual(reloaded.greenButtonBehavior, .maximizeInCurrentSpace)
        XCTAssertEqual(reloaded.greenButtonKeepFullscreenApps, ["com.valvesoftware.steam", "tv.plex.desktop"])
        XCTAssertTrue(reloaded.greenButtonReserveStageManager)
        XCTAssertTrue(reloaded.snapDragEnabled)
        XCTAssertEqual(reloaded.snapPreviewStyle, .filled)
        XCTAssertEqual(reloaded.snapEdgeMargin, 40)

        reloaded.setSnapEdgeMargin(0)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).snapEdgeMargin, 4)

        defaults.set(Data("learned".utf8), forKey: "com.katikati.switcher.learning")
        reloaded.clearWindowSwitcherLearning()
        XCTAssertNil(defaults.data(forKey: "com.katikati.switcher.learning"))
    }

    @MainActor
    func testFullscreenIntentDefaultsToOnAndPersists() {
        let defaults = makeDefaults()
        XCTAssertTrue(AppSettingsStore(defaults: defaults).fullscreenIntentEnabled)

        let store = AppSettingsStore(defaults: defaults)
        store.setFullscreenIntentEnabled(false)
        XCTAssertFalse(store.fullscreenIntentEnabled)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).fullscreenIntentEnabled)

        store.setFullscreenIntentEnabled(true)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).fullscreenIntentEnabled)
    }

    @MainActor
    func testHoverStyleRewritesCorruptStoredValueToTheDefault() {
        let defaults = makeDefaults()
        defaults.set("silent", forKey: "com.katikati.hoverStyle")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).hoverStyle, HoverStyle.default)
        // 同 dockSize：必须**立刻重写**，否则每次启动都要重走一遍回退，存值和菜单勾选也一直对不上。
        XCTAssertEqual(defaults.string(forKey: "com.katikati.hoverStyle"), HoverStyle.default.rawValue)

        defaults.set(7, forKey: "com.katikati.hoverStyle")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).hoverStyle, HoverStyle.default, "类型不对也要回退")
    }

    @MainActor
    func testHoverStyleDoesNotDisturbOtherSettings() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setDockPanelHeight(DockPanelHeight(clamping: 62))
        store.setShowShelf(false)

        store.setHoverStyle(.quiet)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.hoverStyle, .quiet)
        XCTAssertEqual(reloaded.dockPanelHeight.points, 62, "悬停档位与条高是两把独立的钥匙")
        XCTAssertFalse(reloaded.showShelf)
    }

    func testHoverStyleRawValuesAreStableAcrossReleases() {
        // 同 dockSize 当年：raw value 进了 UserDefaults，改名等于把所有老用户悄悄重置回标准档。
        XCTAssertEqual(HoverStyle.allCases.map(\.rawValue), ["standard", "quiet"])
        // 全新安装默认弹应用名气泡（owner 2026-10-21 改回 .standard；2026-09-01 曾为 .quiet）。
        XCTAssertEqual(HoverStyle.default, .standard)
        // isExpressive 是所有 chip 视图的唯一判据，也是菜单勾选态的判据，反了就是整档失效。
        XCTAssertTrue(HoverStyle.standard.isExpressive)
        XCTAssertFalse(HoverStyle.quiet.isExpressive)
    }

    /// 安静档的悬停反馈：**标准档必须恒 false**。
    ///
    /// owner 2026-08-17 定：标准档的反馈是名字气泡，观感一个像素不变；
    /// 这一条只补给关掉名字的那一档（在此之前它悬停时一点反馈都没有）。
    func testQuietHoverFeedbackOnlyExistsInTheQuietTier() {
        for hovering in [true, false] {
            XCTAssertFalse(
                HoverStyle.standard.showsQuietHoverFeedback(isHovering: hovering),
                "标准档任何输入都不该有反馈（hover=\(hovering)）"
            )
        }
        XCTAssertTrue(HoverStyle.quiet.showsQuietHoverFeedback(isHovering: true))
        XCTAssertFalse(HoverStyle.quiet.showsQuietHoverFeedback(isHovering: false))
    }

    func testLegacyDockSizeRawValuesStayReadable() {
        // 四个 raw 字符串是四档时代 UserDefaults 的冻结契约：迁移表必须一直认得它们。
        XCTAssertEqual(["small", "medium", "large", "extraLarge"].compactMap { DockPanelHeight.migratingLegacyTier(rawValue: $0)?.points },
                       [46, 54, 62, 70])
    }

    @MainActor
    func testNativeDockSliderCommandsCoverResidentFiniteAndNeverWake() {
        // 常驻档只关 autohide，不写延迟——此时延迟没有意义，写了反而覆盖用户原值。
        let resident = NativeDockPreferencesService.commands(for: AppSettingsStore.neverHideDelay)
        XCTAssertEqual(resident.count, 2)
        XCTAssertEqual(resident[0].executable, "/usr/bin/defaults")
        XCTAssertEqual(resident[0].arguments, ["write", "com.apple.dock", "autohide", "-bool", "false"])
        XCTAssertEqual(resident[1].arguments, ["Dock"])

        let finite = NativeDockPreferencesService.commands(for: 0.5)
        XCTAssertEqual(finite.count, 3)
        XCTAssertEqual(finite[0].arguments, ["write", "com.apple.dock", "autohide", "-bool", "true"])
        XCTAssertEqual(finite[1].arguments, ["write", "com.apple.dock", "autohide-delay", "-float", "0.5"])
        XCTAssertEqual(finite[2].arguments, ["Dock"])

        let neverWake = NativeDockPreferencesService.commands(for: AppSettingsStore.neverWakeDelay)
        XCTAssertEqual(neverWake[1].arguments, ["write", "com.apple.dock", "autohide-delay", "-float", "999.0"])
    }

    /// 引导那一屏的批量写入：**末尾只有一条 `killall Dock`**。每项各重启一次的话，
    /// 用户会看到屏幕连闪三下。
    @MainActor
    func testWelcomeRecommendationCommandsRestartDockExactlyOnce() {
        let all = NativeDockPreferencesService.commands(for: NativeDockRecommendations(
            autoHideDelay: AppSettingsStore.neverWakeDelay,
            minimizeEffectScale: true,
            minimizeIntoAppIcon: true
        ))
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(all[0].arguments, ["write", "com.apple.dock", "autohide", "-bool", "true"])
        XCTAssertEqual(all[1].arguments, ["write", "com.apple.dock", "autohide-delay", "-float", "999.0"])
        XCTAssertEqual(all[2].arguments, ["write", "com.apple.dock", "mineffect", "-string", "scale"])
        XCTAssertEqual(all[3].arguments, ["write", "com.apple.dock", "minimize-to-application", "-bool", "true"])
        XCTAssertEqual(all[4].executable, "/usr/bin/killall")
        XCTAssertEqual(all.filter { $0.executable == "/usr/bin/killall" }.count, 1)
    }

    /// 没勾「隐藏系统 Dock」时一个 autohide 键都不许写——不碰和写默认值不是一回事。
    @MainActor
    func testMinimizeOnlyRecommendationCommandsSkipAutohideKeys() {
        let minimizeOnly = NativeDockPreferencesService.commands(for: NativeDockRecommendations(
            autoHideDelay: nil,
            minimizeEffectScale: true,
            minimizeIntoAppIcon: true
        ))
        XCTAssertEqual(minimizeOnly.count, 3)
        XCTAssertFalse(minimizeOnly.contains { $0.arguments.contains("autohide") })
        XCTAssertFalse(minimizeOnly.contains { $0.arguments.contains("autohide-delay") })
        XCTAssertEqual(minimizeOnly.last?.executable, "/usr/bin/killall")
    }

    /// 一条都没勾：不写、不重启、不闪。
    @MainActor
    func testEmptyRecommendationCommandsAreNoOp() {
        XCTAssertTrue(NativeDockPreferencesService.commands(for: NativeDockRecommendations(
            autoHideDelay: nil,
            minimizeEffectScale: false,
            minimizeIntoAppIcon: false
        )).isEmpty)
    }

    @MainActor
    func testNativeDockPreferenceServiceDoesNotRunWhenSandboxed() {
        var didRun = false
        let service = NativeDockPreferencesService(sandbox: SandboxEnvironment(isSandboxed: true)) { _, _ in
            didRun = true
        }

        XCTAssertFalse(service.isAvailable)
        XCTAssertThrowsError(try service.apply(delay: 0.5))
        XCTAssertFalse(didRun)
    }

    @MainActor
    func testNativeDockSliderApplyStopsAtFirstFailedCommand() {
        var ranCommands: [(String, [String])] = []
        let service = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { executable, arguments in
                ranCommands.append((executable, arguments))
                if arguments.contains("autohide-delay") {
                    throw NativeDockPreferencesError.commandFailed(executable: executable, status: 1)
                }
            },
            // A readable state, so this exercises the stop-at-first-failure rule rather than the
            // "cannot record what the user had, so do not hide the Dock" guard above it.
            autohideReader: { NativeDockAutohideState(enabled: true, delay: 0.5) }
        )

        XCTAssertThrowsError(try service.apply(delay: 0.5))
        XCTAssertEqual(ranCommands.count, 2, "第二条失败后不得继续 killall Dock")
    }

    func testNativeDockStateReadStopsBeforeValueAccessWhenSynchronizeFails() {
        var requestedKeys: [String] = []

        let state = NativeDockPreferencesService.readAutohideState(
            synchronize: { false },
            valueForKey: { key in
                requestedKeys.append(key)
                return nil
            }
        )

        XCTAssertNil(state)
        XCTAssertTrue(requestedKeys.isEmpty)
    }

    func testNativeDockStateDecoderDistinguishesMissingKeysFromCorruptValues() {
        XCTAssertEqual(
            NativeDockPreferencesService.decodeAutohideState(autohideValue: nil, delayValue: nil),
            NativeDockAutohideState(enabled: false, delay: nil)
        )
        XCTAssertEqual(
            NativeDockPreferencesService.decodeAutohideState(autohideValue: true, delayValue: 0.2),
            NativeDockAutohideState(enabled: true, delay: 0.2)
        )
        XCTAssertEqual(
            NativeDockPreferencesService.decodeAutohideState(autohideValue: nil, delayValue: 0.2),
            NativeDockAutohideState(enabled: false, delay: 0.2)
        )
        XCTAssertEqual(
            NativeDockPreferencesService.decodeAutohideState(autohideValue: false, delayValue: "bad"),
            NativeDockAutohideState(enabled: false, delay: nil),
            "系统明确关闭时，坏 delay 不得掩盖可信的 autohide 真值"
        )

        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(autohideValue: "true", delayValue: 0.2))
        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(autohideValue: NSNumber(value: 1), delayValue: 0.2))
        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(autohideValue: true, delayValue: "0.2"))
        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(autohideValue: true, delayValue: false))
        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(
            autohideValue: true,
            delayValue: NSNumber(value: Double.nan)
        ))
        XCTAssertNil(NativeDockPreferencesService.decodeAutohideState(
            autohideValue: true,
            delayValue: NSNumber(value: Double.infinity)
        ))
    }

    func testLaunchAtLoginMenuPresentationCoversEveryState() {
        XCTAssertEqual(
            LaunchAtLoginMenuPresentation(state: .off),
            LaunchAtLoginMenuPresentation(title: String(localized: "Open at Login"), isEnabled: true, isChecked: false, showsSettingsItem: false)
        )
        XCTAssertEqual(
            LaunchAtLoginMenuPresentation(state: .on),
            LaunchAtLoginMenuPresentation(title: String(localized: "Open at Login"), isEnabled: true, isChecked: true, showsSettingsItem: false)
        )
        XCTAssertEqual(
            LaunchAtLoginMenuPresentation(state: .requiresApproval),
            LaunchAtLoginMenuPresentation(title: String(localized: "Open at Login (Pending Approval)"), isEnabled: true, isChecked: false, showsSettingsItem: true)
        )
    }

    func testLaunchAtLoginMenuToggleDecisionCoversEveryState() {
        XCTAssertEqual(LaunchAtLoginMenuModel.requestedEnabledValue(afterSelecting: .off), true)
        XCTAssertEqual(LaunchAtLoginMenuModel.requestedEnabledValue(afterSelecting: .on), false)
        XCTAssertEqual(LaunchAtLoginMenuModel.requestedEnabledValue(afterSelecting: .requiresApproval), true)
    }

    func testLaunchAtLoginColdStartPresentationUsesRealStatusOverStoredIntent() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "com.katikati.launchAtLogin")
        let store = AppSettingsStore(defaults: defaults)

        let presentation = LaunchAtLoginMenuPresentation(state: .off)

        XCTAssertTrue(store.launchAtLogin)
        XCTAssertFalse(presentation.isChecked)
    }

    func testPanelVisibilityKeepsHiddenUntilAllReasonsAreCleared() {
        var state = PanelVisibilityState()

        state.setFullscreen(true)
        state.setEdgeAutoHidden(true)
        XCTAssertFalse(state.isVisible)

        state.setFullscreen(false)
        XCTAssertFalse(state.isVisible)

        state.setEdgeAutoHidden(false)
        XCTAssertTrue(state.isVisible)
    }

    func testPanelVisibilityInhibitorClearsEdgeAutoHideEvenAfterFullscreenExit() {
        var state = PanelVisibilityState()

        state.setEdgeAutoHidden(true)
        state.setFullscreen(true)
        state.setInhibitor(.dragging, active: true)
        state.setFullscreen(false)
        state.reconcileEdgeAutoHide(isEnabled: true)

        XCTAssertFalse(state.hideReasons.contains(.edgeAutoHide))
        XCTAssertTrue(state.isVisible)
    }

    func testPanelVisibilityConstantModeClearsEdgeAutoHide() {
        var state = PanelVisibilityState()

        state.setEdgeAutoHidden(true)
        state.reconcileEdgeAutoHide(isEnabled: false)

        XCTAssertTrue(state.isVisible)
    }

    /// 钨极菜单（状态栏图标或任务条右键弹出的同一个）开着时，边缘自动隐藏必须停摆——
    /// 否则空闲计时照跑，任务条会从弹出的菜单底下缩掉。
    func testTaskbarMenuOpenInhibitsIdleHideAndReleasesOnClose() {
        var state = PanelVisibilityState()
        XCTAssertTrue(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))

        state.setInhibitor(.taskbarMenuOpen, active: true)
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))

        state.setInhibitor(.taskbarMenuOpen, active: false)
        XCTAssertTrue(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))
    }

    /// 菜单是在任务条已经缩起来的状态下弹的（用户从状态栏图标点开）：
    /// 抑制器要把它拉回来，不能让菜单孤零零地挂在没有任务条的地方。
    func testTaskbarMenuOpenClearsAnAlreadyHiddenEdgeAutoHide() {
        var state = PanelVisibilityState()
        state.setEdgeAutoHidden(true)
        XCTAssertFalse(state.isVisible)

        state.setInhibitor(.taskbarMenuOpen, active: true)
        state.reconcileEdgeAutoHide(isEnabled: true)

        XCTAssertTrue(state.isVisible)
    }

    func testEdgeAutoHideWakeRulesRequireHiddenFiniteDelayAndNoInhibitors() {
        var state = PanelVisibilityState()

        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: 0.9))

        state.setEdgeAutoHidden(true)
        XCTAssertTrue(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: 0.9))
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: AppSettingsStore.neverWakeDelay))
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: AppSettingsStore.neverHideDelay))

        state.setInhibitor(.drawerOpen, active: true)
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: 0.9))
    }

    func testEdgeAutoHideIdleRulesRequireVisibleAndNoInhibitors() {
        var state = PanelVisibilityState()

        XCTAssertTrue(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))
        XCTAssertEqual(EdgeAutoHideRuntimeRules.idleHideInterval(for: 0.9), EdgeAutoHideRuntimeRules.fixedIdleHideDelay)
        XCTAssertEqual(EdgeAutoHideRuntimeRules.idleHideInterval(for: AppSettingsStore.neverWakeDelay), EdgeAutoHideRuntimeRules.fixedIdleHideDelay)
        XCTAssertNil(EdgeAutoHideRuntimeRules.idleHideInterval(for: AppSettingsStore.neverHideDelay))

        state.setEdgeAutoHidden(true)
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))

        state.setEdgeAutoHidden(false)
        state.setInhibitor(.dragging, active: true)
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.9))
    }

    func testBottomHotZoneSuppressesIdleHideOnlyForFiniteWakeDelays() {
        XCTAssertTrue(EdgeAutoHideRuntimeRules.bottomHotZoneSuppressesIdleHide(delay: 0.1))
        XCTAssertTrue(EdgeAutoHideRuntimeRules.bottomHotZoneSuppressesIdleHide(delay: 0.9))
        XCTAssertTrue(EdgeAutoHideRuntimeRules.bottomHotZoneSuppressesIdleHide(delay: 3.0))

        // 999：自动隐藏但不唤醒——没有唤醒动作就没有"打架"风险，底边热区不该额外压住隐藏。
        XCTAssertFalse(EdgeAutoHideRuntimeRules.bottomHotZoneSuppressesIdleHide(delay: AppSettingsStore.neverWakeDelay))

        // -1：常驻显示——本来就不会隐藏，压不压都一样，规则仍应返回 false（不代表要生效）。
        XCTAssertFalse(EdgeAutoHideRuntimeRules.bottomHotZoneSuppressesIdleHide(delay: AppSettingsStore.neverHideDelay))
    }

    // MARK: - 常驻切换（toggleEdgeAutoHideMode）与 remembered 播种

    func testToggleFromFiniteDelayEntersResidentAndRestoresSameDelay() {
        let defaults = makeDefaults()
        defaults.set(0.5, forKey: "com.katikati.autoHide.edge.delay")
        let store = AppSettingsStore(defaults: defaults)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, 0.5)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, 0.5)
    }

    func testToggleFromNeverWakeRoundTripsBackToNeverWake() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setEdgeAutoHideDelay(AppSettingsStore.neverWakeDelay)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverWakeDelay)
    }

    func testToggleFromResidentWithoutHistoryFallsBackToDefaultDelay() {
        let defaults = makeDefaults()
        defaults.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.edge.delay")
        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
    }

    func testRememberedSeedsFromCurrentFiniteValueOverStaleStoredValue() {
        let defaults = makeDefaults()
        defaults.set(0.5, forKey: "com.katikati.autoHide.edge.delay")
        defaults.set(2.0, forKey: "com.katikati.autoHide.edge.lastEnabledDelay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, 0.5)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.autoHide.edge.lastEnabledDelay"), 0.5)
    }

    func testRememberedIsReadOnlyWhenCurrentIsResident() {
        let defaults = makeDefaults()
        defaults.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.edge.delay")
        defaults.set(2.0, forKey: "com.katikati.autoHide.edge.lastEnabledDelay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, 2.0)
    }

    func testCorruptRememberedValuesFallBackToDefault() {
        let corruptValues: [Any] = ["字符串", Double.nan, AppSettingsStore.neverHideDelay, -50.0]
        for corrupt in corruptValues {
            let defaults = makeDefaults()
            defaults.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.edge.delay")
            defaults.set(corrupt, forKey: "com.katikati.autoHide.edge.lastEnabledDelay")

            let store = AppSettingsStore(defaults: defaults)

            XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay, "corrupt=\(corrupt)")
        }
    }

    func testLegacyDisabledMigrationThenToggleRestoresDefaultDelay() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: "com.katikati.autoHide.edge.enabled")
        defaults.set(0.7, forKey: "com.katikati.autoHide.edge.delay")

        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)

        store.toggleEdgeAutoHideMode()
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
    }

    func testCrossStoreRebuildKeepsRememberedDelay() {
        let defaults = makeDefaults()
        let first = AppSettingsStore(defaults: defaults)
        first.setEdgeAutoHideDelay(2.0)
        first.toggleEdgeAutoHideMode()
        XCTAssertEqual(first.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)

        let second = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(second.edgeAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(second.lastEnabledEdgeAutoHideDelay, 2.0)

        second.toggleEdgeAutoHideMode()
        XCTAssertEqual(second.edgeAutoHideDelay, 2.0)
    }

    func testNonFiniteSetterInputsAreIgnored() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setEdgeAutoHideDelay(0.5)

        store.setEdgeAutoHideDelay(.nan)
        store.setEdgeAutoHideDelay(.infinity)
        store.setEdgeAutoHideDelay(-.infinity)
        store.setNativeDockAutoHideDelay(.nan)

        XCTAssertEqual(store.edgeAutoHideDelay, 0.5)
        XCTAssertEqual(store.lastEnabledEdgeAutoHideDelay, 0.5)
        XCTAssertEqual(store.nativeDockAutoHideDelay, AppSettingsStore.defaultNativeDockAutoHideDelay)
    }

    func testSnapDelayReturnsFallbackForNonFiniteInput() {
        XCTAssertEqual(AppSettingsStore.snapDelay(.nan), AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(AppSettingsStore.snapDelay(.infinity, fallbackForNonFinite: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.snapDelay(-.infinity, fallbackForNonFinite: 2.0), 2.0)
    }

    func testStoredActiveDelayRejectsWrongTypesAndUsesPerGroupFallback() {
        XCTAssertEqual(AppSettingsStore.sanitizedStoredDelay("bad", fallback: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedStoredDelay(true, fallback: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedStoredDelay(NSNumber(value: Double.nan), fallback: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedStoredDelay(2.04, fallback: 1.0), 2.0)

        let defaults = makeDefaults()
        defaults.set("bad", forKey: "com.katikati.autoHide.nativeDock.delay")
        defaults.set(true, forKey: "com.katikati.autoHide.edge.delay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.nativeDockAutoHideDelay, AppSettingsStore.defaultNativeDockAutoHideDelay)
        XCTAssertEqual(store.edgeAutoHideDelay, AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.autoHide.nativeDock.delay"), 1.0)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.autoHide.edge.delay"), 0.1)
    }

    func testSanitizedLastEnabledDelayNeverReturnsResident() {
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(nil), AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(.nan), AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(AppSettingsStore.neverHideDelay), AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(-50.0), AppSettingsStore.defaultEnabledEdgeAutoHideDelay)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(0.05), AppSettingsStore.finiteDelayMin)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(2.0), 2.0)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(AppSettingsStore.neverWakeDelay), AppSettingsStore.neverWakeDelay)
    }

    // MARK: - 反转鼠标滚轮

    func testAppearanceDefaultsToSystemAndRoundTrips() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.appearanceMode, .system)
        XCTAssertNil(defaults.object(forKey: "com.katikati.appearance"),
                     "reading must not write the default back")

        store.setAppearanceMode(.dark)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).appearanceMode, .dark)
        store.setAppearanceMode(.light)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).appearanceMode, .light)
    }

    func testAppearanceFallsBackToSystemOnABadValueAndIgnoresTheOrphanKey() {
        let defaults = makeDefaults()
        defaults.set("midnight", forKey: "com.katikati.appearance")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).appearanceMode, .system)

        // The pre-glass key is an orphan: a choice stored there must not come back.
        let orphaned = makeDefaults()
        orphaned.set("dark", forKey: "com.katikati.appearanceMode")
        XCTAssertEqual(AppSettingsStore(defaults: orphaned).appearanceMode, .system)
        XCTAssertEqual(orphaned.string(forKey: "com.katikati.appearanceMode"), "dark")
    }

    func testScrollReverserDefaultsOffAndRoundTrips() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(store.scrollReverserEnabled, "改写全系统输入事件的能力必须默认关")

        store.setScrollReverserEnabled(true)
        XCTAssertTrue(store.scrollReverserEnabled)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).scrollReverserEnabled, "跨启动往返")

        store.setScrollReverserEnabled(false)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).scrollReverserEnabled)
    }

    // MARK: - 自定义显隐快捷键存储

    /// ⌘Space / ⌃Space 归 macOS：注册能成功，但按键到不了我们手里，动作永远不触发。
    /// 存下来的这种组合必须丢掉、回到当前默认值；用户自己选的**非保留**键位一律不动。
    func testStoredSystemReservedChordFallsBackToDefaultAndCustomBindingsSurvive() {
        let defaults = makeDefaults()
        defaults.set(ShortcutTrigger.chord(.commandSpace).serialized, forKey: "com.katikati.shortcut.commandBar")
        defaults.set(ShortcutTrigger.chord(.optionShiftSpace).serialized, forKey: "com.katikati.shortcut.launcher")
        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.shortcutBindings[.commandBar], .chord(.optionSpace), "旧 ⌘Space 要被换成新默认")
        XCTAssertNil(defaults.string(forKey: "com.katikati.shortcut.commandBar"), "删键，不是把过期值留着")
        XCTAssertEqual(store.shortcutBindings[.launcher], .chord(.optionShiftSpace), "非系统保留的自定义键位不许被改")
    }

    func testReservedChordMigrationLeavesNonChordBindingsAlone() {
        let defaults = makeDefaults()
        let custom = ShortcutTrigger.key(ShortcutKey(keyCode: 40, modifiers: ShortcutKey.control | ShortcutKey.command))
        defaults.set(custom.serialized, forKey: "com.katikati.shortcut.snapLeftHalf")
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.shortcutBindings[.snapLeftHalf], custom, "任意键组合与系统保留无关，必须原样保留")
    }

    func testEdgeToggleShortcutDefaultsToNilAndRoundTrips() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertNil(store.edgeToggleShortcut, "缺键 = 默认 ⌥⇧⌘D")

        let custom = StoredHotKeyShortcut(keyCode: 40, carbonModifiers: 4352, glyphs: "⌃⌘K")
        store.setEdgeToggleShortcut(custom)
        XCTAssertEqual(store.edgeToggleShortcut, custom)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.edgeToggleShortcut, custom, "跨启动往返")
    }

    func testEdgeToggleShortcutResetRemovesKeyAndMalformedFallsBackToNil() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setEdgeToggleShortcut(StoredHotKeyShortcut(keyCode: 40, carbonModifiers: 4352, glyphs: "⌃⌘K"))

        store.setEdgeToggleShortcut(nil)
        XCTAssertNil(store.edgeToggleShortcut)
        XCTAssertNil(defaults.dictionary(forKey: "com.katikati.hotKey.edgeAutoHideMode"), "恢复默认要删键，不是写空值")

        // 坏数据（类型不对 / 字段缺失 / 超范围）一律回落 nil，不能让启动读入炸掉或存半个键。
        defaults.set(["keyCode": "not-a-number", "glyphs": "X"], forKey: "com.katikati.hotKey.edgeAutoHideMode")
        XCTAssertNil(AppSettingsStore(defaults: defaults).edgeToggleShortcut)
        defaults.set(["keyCode": 99999, "modifiers": 256, "glyphs": "X"], forKey: "com.katikati.hotKey.edgeAutoHideMode")
        XCTAssertNil(AppSettingsStore(defaults: defaults).edgeToggleShortcut, "keyCode 超出 16 位不认")
        defaults.set(["keyCode": 40, "modifiers": 256, "glyphs": ""], forKey: "com.katikati.hotKey.edgeAutoHideMode")
        XCTAssertNil(AppSettingsStore(defaults: defaults).edgeToggleShortcut, "空字形不认")
    }

    // MARK: - 菜单分组标题纯逻辑

    /// 快捷键只在 Carbon 注册成功时才写进标题——注册失败时按不出来，提了就是骗人。
    /// 2026-08-24 起字形由调用方传入（用户可改键），标题跟着当前生效的组合走。
    func testEdgeSectionTitleMentionsShortcutOnlyWhenRegistered() {
        XCTAssertEqual(
            AutoHideToggleMenuModel.edgeSectionTitle(isHotKeyRegistered: true, glyphs: "⌥⇧⌘D"),
            String(format: String(localized: "KatiKati (%@ to show/hide)"), "⌥⇧⌘D")
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.edgeSectionTitle(isHotKeyRegistered: true, glyphs: "⌃⌘K"),
            String(format: String(localized: "KatiKati (%@ to show/hide)"), "⌃⌘K")
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.edgeSectionTitle(isHotKeyRegistered: false, glyphs: "⌃⌘K"),
            String(localized: "KatiKati"),
            "注册失败时不提任何组合"
        )
    }

    @MainActor
    func testEdgeSliderIsCompactAndKeepsAccessibilityContext() {
        let view = PreferenceSliderMenuItemView(accessibilityTitle: "KatiKati wake delay")
        view.sync(delay: 0.5)

        XCTAssertEqual(view.frame.height, 58)
        XCTAssertEqual(view.accessibilityLabel(), "KatiKati wake delay，0.5s")
        XCTAssertEqual(view.accessibilityValue() as? String, "0.5s")
    }

    @MainActor
    func testTaskbarSizeSliderSpansTheHeightRangeAndReportsWholePoints() {
        let view = TaskbarSizeMenuItemView(accessibilityTitle: "Taskbar Size")
        var heights: [DockPanelHeight] = []
        view.onHeightChange = { heights.append($0) }
        guard let slider = view.subviews.compactMap({ $0 as? NSSlider }).first else {
            return XCTFail("the row must hold a slider")
        }

        XCTAssertEqual(slider.minValue, Double(DockPanelHeight.minimum))
        XCTAssertEqual(slider.maxValue, Double(DockPanelHeight.maximum))

        view.sync(height: DockPanelHeight(clamping: 70))
        XCTAssertEqual(slider.doubleValue, 70)
        XCTAssertTrue(heights.isEmpty, "syncing from the store must not write back")

        slider.doubleValue = 61.6
        _ = slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(heights, [DockPanelHeight(clamping: 62)])
    }

    @MainActor
    func testNativeDockApplyRowIsAButtonWiredToApply() {
        let row = NativeDockApplyRowView()
        var fired = 0
        row.onApply = { fired += 1 }

        // 必须是真按钮，不是普通菜单文字行：菜单行和邻居视觉权重相同，用户刚拖完滑块
        // 视线还在滑块上，错过它就变成「以为设好了其实没生效」。
        guard let button = row.subviews.compactMap({ $0 as? MenuActionButton }).first else {
            return XCTFail("确认行里必须有一个真按钮")
        }

        // 菜单里的自定义 view 不在 key window 里，不重写 acceptsFirstMouse 第一次点击会被吞，
        // 用户会以为按钮坏了。这个重写看着像冗余，删掉就复现。
        XCTAssertTrue(button.acceptsFirstMouse(for: nil))

        // 子视图（文字 / 图标）不许截走鼠标，否则按钮中间一块点不动。
        let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
        XCTAssertIdentical(button.hitTest(center), button)

        button.performClickForTesting()
        XCTAssertEqual(fired, 1, "按钮必须接到 onApply，否则确认整个是死的")
    }

    @MainActor
    func testNativeDockApplyRowCarriesTargetTierForVoiceOver() {
        let row = NativeDockApplyRowView()
        row.updateTarget(
            description: AutoHideToggleMenuModel.nativeApplyTitle(draft: AppSettingsStore.neverWakeDelay)
        )
        // 按钮标题恒为「应用」，档位只走 accessibility：VoiceOver 用户看不到滑块位置。
        XCTAssertEqual(row.accessibilityLabel(),
                       String(format: String(localized: "Apply “%@” (the Dock will restart)"), String(localized: "Never Wake")))
    }

    func testNativeApplyRowAppearsOnlyWhenDraftDiffersFromAppliedTier() {
        // 同一档位（含浮点表示误差）不该浮出确认行：没有要应用的东西。
        XCTAssertFalse(AutoHideToggleMenuModel.shouldShowNativeApply(draft: 1.0, applied: 1.0))
        XCTAssertFalse(AutoHideToggleMenuModel.shouldShowNativeApply(
            draft: AppSettingsStore.neverHideDelay,
            applied: AppSettingsStore.neverHideDelay
        ))
        // 比的是整数档位而非浮点：滑块只能停在档位上，档间的值归到同一档就是「没变」。
        XCTAssertFalse(AutoHideToggleMenuModel.shouldShowNativeApply(draft: 1.0 + 1e-12, applied: 1.0))

        XCTAssertTrue(AutoHideToggleMenuModel.shouldShowNativeApply(
            draft: AppSettingsStore.neverWakeDelay,
            applied: AppSettingsStore.neverHideDelay
        ))
        XCTAssertTrue(AutoHideToggleMenuModel.shouldShowNativeApply(draft: 0.5, applied: 1.0))
    }

    func testNativeApplyTitleNamesTheTargetTier() {
        XCTAssertEqual(
            AutoHideToggleMenuModel.nativeApplyTitle(draft: AppSettingsStore.neverWakeDelay),
            String(format: String(localized: "Apply “%@” (the Dock will restart)"), String(localized: "Never Wake"))
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.nativeApplyTitle(draft: AppSettingsStore.neverHideDelay),
            String(format: String(localized: "Apply “%@” (the Dock will restart)"), String(localized: "Always Visible"))
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.nativeApplyTitle(draft: 1.0),
            String(format: String(localized: "Apply “%@” (the Dock will restart)"), "1.0s")
        )
    }

    func testDelayDisplayNameIsSharedBySliderAndApplyRow() {
        // 滑块本体与确认行必须同一口径，否则确认行说的档位和滑块显示的不是一回事。
        XCTAssertEqual(AutoHideToggleMenuModel.delayDisplayName(sliderIndex: 0), String(localized: "Always Visible"))
        XCTAssertEqual(
            AutoHideToggleMenuModel.delayDisplayName(sliderIndex: AppSettingsStore.sliderIndexMax),
            String(localized: "Never Wake")
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.delayDisplayName(
                sliderIndex: AppSettingsStore.sliderIndexFromDelay(1.0)
            ),
            "1.0s"
        )
    }

    func testResolvedStoreDelayCoversWriteAndReadQuadrants() {
        let target = 0.5
        let previous = AppSettingsStore.neverHideDelay

        // 系统可读 → 一律以系统真值为准，与写入是否成功无关。
        XCTAssertEqual(
            AutoHideToggleMenuModel.resolvedStoreDelay(
                writeSucceeded: true,
                systemState: NativeDockAutohideState(enabled: true, delay: 0.5),
                target: target,
                previous: previous
            ),
            0.5
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.resolvedStoreDelay(
                writeSucceeded: false,
                systemState: NativeDockAutohideState(enabled: true, delay: 0.5),
                target: target,
                previous: previous
            ),
            0.5,
            "多步写入可能已部分生效，读得到就按读到的来"
        )
        // 写成功但读不回来 → 保留 target。回滚会让 UI 和已经生效的系统设置相反。
        XCTAssertEqual(
            AutoHideToggleMenuModel.resolvedStoreDelay(
                writeSucceeded: true,
                systemState: nil,
                target: target,
                previous: previous
            ),
            target
        )
        // 写失败又读不回来 → 只能整体退回改动前。
        XCTAssertEqual(
            AutoHideToggleMenuModel.resolvedStoreDelay(
                writeSucceeded: false,
                systemState: nil,
                target: target,
                previous: previous
            ),
            previous
        )
    }

    func testPreferenceSliderCommitIsConsumedExactlyOnce() {
        var tracker = PreferenceSliderCommitTracker()
        tracker.begin(currentDelay: 0.5)
        tracker.stage(1.0)
        // 拖动过程中反复 begin 不得覆盖起点，否则 previous 变成中间值。
        tracker.begin(currentDelay: 0.9)
        tracker.stage(1.5)

        let first = tracker.consume()
        XCTAssertEqual(first?.previous, 0.5)
        XCTAssertEqual(first?.target, 1.5)
        // 确认行提交与「打开菜单时作废草稿」都走 consume，只有第一个拿得到值：
        // 否则确认过的值会被随后的作废逻辑又拨回旧值，或者多写一遍 defaults + killall Dock。
        XCTAssertNil(tracker.consume())
        XCTAssertNil(tracker.consume())
    }

    func testPreferenceSliderCommitSkipsUnchangedAndUnstartedAdjustments() {
        var unchanged = PreferenceSliderCommitTracker()
        unchanged.begin(currentDelay: 0.5)
        unchanged.stage(0.5)
        XCTAssertNil(unchanged.consume(), "值没变不该写系统")

        var neverStarted = PreferenceSliderCommitTracker()
        neverStarted.stage(1.0)
        XCTAssertNil(neverStarted.consume(), "没有起点就没有 previous，不能提交")

        // 消费过之后重新开一轮仍然正常工作。
        var reused = PreferenceSliderCommitTracker()
        reused.begin(currentDelay: 0.2)
        reused.stage(0.4)
        XCTAssertNotNil(reused.consume())
        reused.begin(currentDelay: 0.4)
        reused.stage(0.8)
        XCTAssertEqual(reused.consume()?.previous, 0.4)
    }

    func testNativeDockSectionTitleMentionsSystemShortcutAsPlainText() {
        // ⌥⌘D 归 macOS，我们不定义也不注册它。删掉显隐命令后它是「把 Dock 临时叫回来」的
        // 唯一一键入口，所以标题必须提到它——但只能是纯文字，设成 keyEquivalent 会被菜单捕获。
        XCTAssertTrue(AutoHideToggleMenuModel.nativeDockSectionTitle.contains("⌥⌘D"))
        // 「Dock」两种语言里都在（中文「系统 Dock」/ 英文「The Dock」），断言语言无关的那部分。
        XCTAssertTrue(AutoHideToggleMenuModel.nativeDockSectionTitle.contains("Dock"))
    }

    func testReconciledStoreDelayAlignsStoreWithSystemTruth() {
        // 系统关着：存值不是常驻就改成常驻；已是常驻则无需改动。
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: false, systemDelay: nil, currentStoreDelay: 1.0),
            AppSettingsStore.neverHideDelay
        )
        XCTAssertNil(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: false, systemDelay: 0.5, currentStoreDelay: AppSettingsStore.neverHideDelay)
        )

        // 系统开着：对齐到系统延迟（吸附到合法档位）；键不存在用系统默认 0.5。
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: 0.2, currentStoreDelay: AppSettingsStore.neverHideDelay),
            0.2
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: nil, currentStoreDelay: AppSettingsStore.neverHideDelay),
            AutoHideToggleMenuModel.systemDefaultAutohideDelay
        )
        // 999（不唤醒档）原样往返；0 吸附到最小档 0.1；已一致返回 nil。
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: 999.0, currentStoreDelay: 1.0),
            AppSettingsStore.neverWakeDelay
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: 0.0, currentStoreDelay: 1.0),
            AppSettingsStore.finiteDelayMin
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: -1.0, currentStoreDelay: 1.0),
            AppSettingsStore.finiteDelayMin,
            "系统开关明确开启时，负 delay 不能被解释成 App 的常驻哨兵"
        )
        XCTAssertEqual(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: .nan, currentStoreDelay: 0.2),
            AppSettingsStore.defaultNativeDockAutoHideDelay
        )
        XCTAssertNil(
            AutoHideToggleMenuModel.reconciledStoreDelay(systemEnabled: true, systemDelay: 1.0, currentStoreDelay: 1.0)
        )
    }

    @MainActor
    func testNativeDockAutohideStateReadRespectsSandboxAndInjectedReader() async {
        let sandboxed = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: true),
            runner: { _, _ in },
            autohideReader: { NativeDockAutohideState(enabled: true, delay: 0.5) }
        )
        let sandboxedState = await sandboxed.currentAutohideState()
        XCTAssertNil(sandboxedState, "沙箱下读不到，返回 nil 让调用方回退存值")

        let readable = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { _, _ in },
            autohideReader: { NativeDockAutohideState(enabled: true, delay: 0.2) }
        )
        let readableState = await readable.currentAutohideState()
        XCTAssertEqual(readableState, NativeDockAutohideState(enabled: true, delay: 0.2))
    }

    @MainActor
    func testSystemTruthReadersRunOffMainThread() async {
        let launch = LaunchAtLoginService(backend: ThreadProbeLaunchBackend())
        let launchState = await launch.currentState()
        XCTAssertEqual(launchState, .on)

        let native = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { _, _ in },
            autohideReader: {
                NativeDockAutohideState(enabled: !Thread.isMainThread, delay: 0.4)
            }
        )
        let nativeState = await native.currentAutohideState()
        XCTAssertEqual(
            nativeState,
            NativeDockAutohideState(enabled: true, delay: 0.4)
        )
    }

    func testOpenSystemDockSettingsUsesDeepLinkFirst() {
        var openedURLs: [URL] = []
        let service = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { _, _ in },
            autohideReader: { nil },
            urlOpener: { url in
                openedURLs.append(url)
                return true
            }
        )

        XCTAssertTrue(service.openSystemSettings())
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["x-apple.systempreferences:com.apple.preference.dock"])
    }

    func testOpenSystemDockSettingsFallsBackToPreferencePane() {
        var openedURLs: [URL] = []
        let service = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { _, _ in },
            autohideReader: { nil },
            urlOpener: { url in
                openedURLs.append(url)
                return url.isFileURL
            }
        )

        XCTAssertTrue(service.openSystemSettings())
        XCTAssertEqual(openedURLs.count, 2)
        XCTAssertEqual(openedURLs[0].absoluteString, "x-apple.systempreferences:com.apple.preference.dock")
        XCTAssertEqual(openedURLs[1].path, "/System/Library/PreferencePanes/Dock.prefPane")
    }

    func testOpenSystemDockSettingsReportsFailureAfterBothAttempts() {
        let service = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: false),
            runner: { _, _ in },
            autohideReader: { nil },
            urlOpener: { _ in false }
        )

        XCTAssertFalse(service.openSystemSettings())
    }

    func testOpenSystemDockSettingsIsNotBlockedBySandboxWriteGate() {
        var openedURLs: [URL] = []
        let service = NativeDockPreferencesService(
            sandbox: SandboxEnvironment(isSandboxed: true),
            runner: { _, _ in },
            autohideReader: { nil },
            urlOpener: { url in
                openedURLs.append(url)
                return true
            }
        )

        XCTAssertFalse(service.isAvailable)
        XCTAssertTrue(service.openSystemSettings())
        XCTAssertEqual(openedURLs.count, 1)
    }

    // MARK: - 系统 Dock 组 remembered 镜像

    func testNativeRememberedSeedsFromCurrentFiniteValueOverStaleStoredValue() {
        let defaults = makeDefaults()
        defaults.set(2.0, forKey: "com.katikati.autoHide.nativeDock.delay")
        defaults.set(0.5, forKey: "com.katikati.autoHide.nativeDock.lastEnabledDelay")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.lastEnabledNativeDockAutoHideDelay, 2.0)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.autoHide.nativeDock.lastEnabledDelay"), 2.0)
    }

    func testNativeRememberedIsReadWhenCurrentIsResidentAndCorruptFallsBackToNativeDefault() {
        let defaults = makeDefaults()
        defaults.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.nativeDock.delay")
        defaults.set(2.0, forKey: "com.katikati.autoHide.nativeDock.lastEnabledDelay")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).lastEnabledNativeDockAutoHideDelay, 2.0)

        let corrupted = makeDefaults()
        corrupted.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.nativeDock.delay")
        corrupted.set(AppSettingsStore.neverHideDelay, forKey: "com.katikati.autoHide.nativeDock.lastEnabledDelay")
        // 回退值是 native 组自己的默认档位 1.0，不是 edge 的 0.1。
        XCTAssertEqual(AppSettingsStore(defaults: corrupted).lastEnabledNativeDockAutoHideDelay, AppSettingsStore.defaultNativeDockAutoHideDelay)
    }

    func testNativeSetterSyncsRememberedBeforeActiveDedup() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.setNativeDockAutoHideDelay(2.0)
        XCTAssertEqual(store.lastEnabledNativeDockAutoHideDelay, 2.0)

        store.setNativeDockAutoHideDelay(AppSettingsStore.neverHideDelay)
        XCTAssertEqual(store.nativeDockAutoHideDelay, AppSettingsStore.neverHideDelay)
        XCTAssertEqual(store.lastEnabledNativeDockAutoHideDelay, 2.0, "写入常驻不动 remembered")

        let rebuilt = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(rebuilt.lastEnabledNativeDockAutoHideDelay, 2.0, "跨 Store 重建保留 remembered")
    }

    func testSanitizedLastEnabledDelayHonorsPerGroupFallback() {
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(nil, fallback: AppSettingsStore.defaultNativeDockAutoHideDelay), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(.nan, fallback: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(AppSettingsStore.neverHideDelay, fallback: 1.0), 1.0)
        XCTAssertEqual(AppSettingsStore.sanitizedLastEnabledDelay(2.0, fallback: 1.0), 2.0)
    }

    func testFullscreenPendingConfirmationIsAtomicAndStaleTimeoutCannotRevealPanels() {
        var state = PanelVisibilityState()
        state.beginFullscreenTransition(generation: 7)
        XCTAssertFalse(state.isVisible)
        XCTAssertFalse(state.timeoutFullscreenTransition(generation: 6))
        XCTAssertFalse(state.isVisible)

        XCTAssertTrue(state.confirmFullscreenTransition(generation: 7))
        XCTAssertFalse(state.isVisible)
        XCTAssertFalse(state.hideReasons.contains(.fullscreenTransitionPending))
        XCTAssertTrue(state.hideReasons.contains(.fullscreen))
    }

    func testFullscreenPendingTimeoutPreservesEdgeHiddenStateAndBlocksEdgeTimers() {
        var state = PanelVisibilityState()
        state.setEdgeAutoHidden(true)
        state.beginFullscreenTransition(generation: 8)
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmWake(state: state, delay: 0.5))
        XCTAssertFalse(EdgeAutoHideRuntimeRules.canArmIdleHide(state: state, delay: 0.5))

        XCTAssertTrue(state.timeoutFullscreenTransition(generation: 8))
        XCTAssertFalse(state.isVisible)
        XCTAssertTrue(state.hideReasons.contains(.edgeAutoHide))
    }

    func testFullscreenSpaceHoldBeginsOnlyFromConfirmedFullscreen() {
        XCTAssertTrue(FullscreenSpaceHoldDecision.shouldBegin(isFullscreen: true, hasInputIntent: false))
        XCTAssertFalse(FullscreenSpaceHoldDecision.shouldBegin(isFullscreen: false, hasInputIntent: false))
        XCTAssertFalse(FullscreenSpaceHoldDecision.shouldBegin(isFullscreen: true, hasInputIntent: true))
    }

    // 保持存续期间，**两个方向的瞬时裁决都不放行**。2026-08-30 前 true 是直接 .apply 的，
    // 结果退全屏瞬间 CG 滞后报出的假 true 销毁了 120ms 保持、正确的 AX false 被 .stale 丢弃，
    // 条要等 5 秒对账才回归（实测指纹见 Docs/05）。true 在保持期间本就无事可做——状态已是
    // .fullscreen；一切等终审。
    func testFullscreenSpaceHoldSuppressesTransientVerdictsInBothDirections() {
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false,
                expectedGeneration: 4,
                activeGeneration: 4,
                isFinalWindowedConfirmation: false
            ),
            .hold
        )
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: true,
                expectedGeneration: 4,
                activeGeneration: 4,
                isFinalWindowedConfirmation: false
            ),
            .hold
        )
    }

    // 退全屏的完整剧本回归：空间切换臂起保持 → 过渡期 CG 假 true 不得灭保持 →
    // 终审 false 放行揭示；终审 true（真·全→全切换）同样放行、维持隐藏。
    func testFullscreenSpaceHoldExitScenarioRevealsOnFinalVerdictOnly() {
        let g: UInt64 = 9
        // 过渡期 space-cg true：保持
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: true, expectedGeneration: g,
                activeGeneration: g, isFinalWindowedConfirmation: false
            ),
            .hold
        )
        // 随后的 space-ax false（同代号，非终审）：仍保持
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false, expectedGeneration: g,
                activeGeneration: g, isFinalWindowedConfirmation: false
            ),
            .hold
        )
        // 120ms 终审 false：放行 → 揭示
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false, expectedGeneration: g,
                activeGeneration: g, isFinalWindowedConfirmation: true
            ),
            .apply
        )
        // 120ms 终审 true（全→全）：也放行 → 维持隐藏
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: true, expectedGeneration: g,
                activeGeneration: g, isFinalWindowedConfirmation: true
            ),
            .apply
        )
    }

    func testFullscreenSpaceHoldRequiresFinalConfirmationBeforeWindowedReveal() {
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false,
                expectedGeneration: 7,
                activeGeneration: 7,
                isFinalWindowedConfirmation: true
            ),
            .apply
        )
        XCTAssertEqual(FullscreenSpaceHoldDecision.postSpaceConfirmationDelay, 0.12)
        XCTAssertEqual(FullscreenSpaceHoldDecision.activationFallbackDelay, 0.5)
    }

    func testFullscreenSpaceHoldRejectsOldGenerationAndAppliesWithoutHold() {
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false,
                expectedGeneration: 8,
                activeGeneration: 9,
                isFinalWindowedConfirmation: true
            ),
            .stale
        )
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false,
                expectedGeneration: 9,
                activeGeneration: nil,
                isFinalWindowedConfirmation: true
            ),
            .stale
        )
        XCTAssertEqual(
            FullscreenSpaceHoldDecision.disposition(
                isFullscreenVerdict: false,
                expectedGeneration: nil,
                activeGeneration: nil,
                isFinalWindowedConfirmation: false
            ),
            .apply
        )
    }

    func testTaskbarScreenPlacementDefaultsToFollowMouseWithoutWritingKeys() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.taskbarScreenPlacement, .followMouse)
        // 缺键即默认，init 不许把键写出来（老用户升级无感）。
        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.mode"))
        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.pinned"))
    }

    func testTaskbarScreenPlacementPinnedRoundTrips() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        let selection = PinnedScreenSelection(uuid: "UUID-1", name: "LG HDR 4K")

        store.setTaskbarScreenPlacement(.pinned(selection))

        XCTAssertEqual(store.taskbarScreenPlacement, .pinned(selection))
        let rebuilt = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(rebuilt.taskbarScreenPlacement, .pinned(selection))
    }

    func testTaskbarScreenPlacementPinnedWithBrokenSelectionFallsBackAndRewritesMode() {
        let defaults = makeDefaults()
        defaults.set("pinned", forKey: "com.katikati.taskbarScreen.mode")
        defaults.set(["uuid": 42], forKey: "com.katikati.taskbarScreen.pinned")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.taskbarScreenPlacement, .followMouse)
        XCTAssertEqual(
            defaults.string(forKey: "com.katikati.taskbarScreen.mode"),
            "followMouse",
            "坏选择回退后要立刻重写 mode 键，否则每次启动重走回退且 UI 与存值对不上"
        )
    }

    func testTaskbarScreenPlacementUnknownModeDegradesWithoutRewritingKey() {
        let defaults = makeDefaults()
        defaults.set("someFutureMode", forKey: "com.katikati.taskbarScreen.mode")

        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.taskbarScreenPlacement, .followMouse)
        XCTAssertEqual(
            defaults.string(forKey: "com.katikati.taskbarScreen.mode"),
            "someFutureMode",
            "将来版本的档被老版本读到时只降级运行，不毁掉用户的选择"
        )
    }

    func testTaskbarScreenPlacementAllScreensRoundTrips() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.setTaskbarScreenPlacement(.allScreens)

        XCTAssertEqual(store.taskbarScreenPlacement, .allScreens)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.taskbarScreen.mode"), "allScreens")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).taskbarScreenPlacement, .allScreens)

        store.setTaskbarScreenPlacement(.allScreensPerDisplay)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.taskbarScreen.mode"), "allScreensPerDisplay")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).taskbarScreenPlacement, .allScreensPerDisplay)
    }

    func testTaskbarScreenPlacementAllScreensKeepsPinnedSelectionRemembered() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        let selection = PinnedScreenSelection(uuid: "UUID-1", name: "LG HDR 4K")
        store.setTaskbarScreenPlacement(.pinned(selection))

        store.setTaskbarScreenPlacement(.allScreens)

        XCTAssertNotNil(defaults.dictionary(forKey: "com.katikati.taskbarScreen.pinned"))
        store.setTaskbarScreenPlacement(.pinned(selection))
        XCTAssertEqual(AppSettingsStore(defaults: defaults).taskbarScreenPlacement, .pinned(selection))
    }

    func testTaskbarScreenPlacementSwitchingBackKeepsPinnedSelectionRemembered() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        let selection = PinnedScreenSelection(uuid: "UUID-1", name: "LG HDR 4K")
        store.setTaskbarScreenPlacement(.pinned(selection))

        store.setTaskbarScreenPlacement(.followMouse)

        XCTAssertEqual(store.taskbarScreenPlacement, .followMouse)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.taskbarScreen.mode"), "followMouse")
        XCTAssertNotNil(
            defaults.dictionary(forKey: "com.katikati.taskbarScreen.pinned"),
            "remembered 惯例：切回跟随鼠标保留上次选的屏"
        )
    }

    func testTaskbarPerDisplaySeedArmsOnlyForPristineInstallAndOnlyOnce() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.armTaskbarPerDisplaySeedForFreshInstall(lineage: .priorUse)
        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.perDisplaySeedPending"))

        store.armTaskbarPerDisplaySeedForFreshInstall(lineage: .pristine)
        XCTAssertTrue(store.taskbarPerDisplaySeedPending)
        store.consumeTaskbarPerDisplaySeedIfPresent()
        store.armTaskbarPerDisplaySeedForFreshInstall(lineage: .pristine)
        XCTAssertFalse(store.taskbarPerDisplaySeedPending, "consumed marker must never re-arm")
    }

    func testAppSettingsStoreInitNeverArmsTaskbarPerDisplaySeed() {
        let defaults = makeDefaults()

        _ = AppSettingsStore(defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.perDisplaySeedPending"))
    }

    func testExplicitUnchangedPlacementChoiceConsumesTaskbarPerDisplaySeed() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.armTaskbarPerDisplaySeedForFreshInstall(lineage: .pristine)

        store.setTaskbarScreenPlacement(.followMouse)

        XCTAssertFalse(store.taskbarPerDisplaySeedPending)
        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.mode"))
    }

    func testTaskbarPerDisplaySeedWritesModeAndConsumesMarker() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.armTaskbarPerDisplaySeedForFreshInstall(lineage: .pristine)

        store.applyTaskbarPerDisplaySeed()

        XCTAssertEqual(store.taskbarScreenPlacement, .allScreensPerDisplay)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.taskbarScreen.mode"), "allScreensPerDisplay")
        XCTAssertFalse(store.taskbarPerDisplaySeedPending)
    }

    func testTaskbarPlacementChoiceDoesNotCreateSeedMarkerForUpgrader() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.setTaskbarScreenPlacement(.allScreens)

        XCTAssertNil(defaults.object(forKey: "com.katikati.taskbarScreen.perDisplaySeedPending"))
    }

    func testPriorUseLineageCannotSeedWindowLift() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.seedWindowLiftEnabledForFreshInstall(lineage: .priorUse)

        XCTAssertFalse(store.windowLiftEnabled)
        XCTAssertNil(defaults.object(forKey: "com.katikati.windowLiftEnabled"))
    }

    func testOneWayMigrationFromTungstenEdgeDefaults() {
        let defaults = makeDefaults()
        // Simulate legacy tungsten keys on disk
        defaults.set(true, forKey: "com.tungsten.edge.launchAtLogin")
        defaults.set(false, forKey: "com.tungsten.edge.showShelf")
        defaults.set(60.0, forKey: "com.tungsten.edge.dockPanelHeight")
        defaults.set(0.5, forKey: "com.tungsten.edge.autoHide.edge.delay")

        // First initialization migrates legacy keys into com.katikati.*
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.launchAtLogin)
        XCTAssertFalse(store.showShelf)
        XCTAssertEqual(store.dockPanelHeight.points, 60.0)
        XCTAssertEqual(store.edgeAutoHideDelay, 0.5)

        // Verify keys in defaults
        XCTAssertEqual(defaults.bool(forKey: "com.katikati.launchAtLogin"), true)
        XCTAssertEqual(defaults.bool(forKey: "com.katikati.showShelf"), false)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.dockPanelHeight"), 60.0)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.autoHide.edge.delay"), 0.5)
        XCTAssertNotNil(defaults.object(forKey: "com.katikati.migration.tungstenLineageStamp"))

        // Legacy keys remain untouched (never deleted)
        XCTAssertEqual(defaults.bool(forKey: "com.tungsten.edge.launchAtLogin"), true)
    }

    func testLayoutModeDefaultsAndPersistence() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        // DP-7: fresh installs open as Wide (the wide bar, compact spacing), not the old centred island.
        XCTAssertEqual(store.barLayoutMode, DockStyle.freshInstall.mode)
        XCTAssertEqual(store.centeredWidth, 720)
        XCTAssertEqual(store.islandGap, DockSpacing.compact.gap)
        XCTAssertEqual(store.islandMargin, DockSpacing.compact.margin)
        XCTAssertEqual(DockSpacing.matching(gap: store.islandGap, margin: store.islandMargin), .compact,
                       "a fresh install must read as Compact, not Custom")

        store.setBarLayoutMode(.split3)
        XCTAssertEqual(store.barLayoutMode, .split3)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "split3")

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.barLayoutMode, .split3)

        store.setBarLayoutMode(.split4)
        XCTAssertEqual(store.barLayoutMode, .split4)

        store.setBarLayoutMode(.centered)
        XCTAssertEqual(store.barLayoutMode, .centered)

        store.setBarLayoutMode(.windows)
        XCTAssertEqual(store.barLayoutMode, .windows)
    }

    func testLayoutModeFallbackForUnknownStringDoesNotOverwriteKey() {
        let defaults = makeDefaults()
        // Stamp pre-armed: this test covers the read path. The hugging/centred one-shot (owner
        // 2026-10-14) deliberately clears a saved layout mode once, which is tested separately.
        defaults.set(true, forKey: "com.katikati.migration.huggingCentredDefaults")
        defaults.set("futureMode2028", forKey: "com.katikati.layout.mode")

        let store = AppSettingsStore(defaults: defaults)
        // Unknown stored value falls back to the first-run default (DP-7: Wide).
        XCTAssertEqual(store.barLayoutMode, DockStyle.freshInstall.mode)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "futureMode2028")
    }

    /// Owner 2026-10-14 (DP-7 narrowed it): an install that already saved a floating bottom gap gets
    /// the hugging one too — once — but its saved **layout mode is never overwritten**.
    func testHuggingDefaultsReplaceSavedBottomGapOnceAndKeepTheMode() {
        let defaults = makeDefaults()
        defaults.set("split3", forKey: "com.katikati.layout.mode")
        defaults.set(8, forKey: "com.katikati.layout.bottomGap")

        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.barLayoutMode, .split3, "DP-7: an existing install keeps its stored mode")
        XCTAssertEqual(store.bottomGap, PanelLayoutMetrics.huggingBottomGap)

        // Second launch must not stomp a value the user changed after the switch.
        store.setBarLayoutMode(.split4)
        store.setBottomGap(6)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.barLayoutMode, .split4)
        XCTAssertEqual(reloaded.bottomGap, 6)
    }

    func testLayoutDimensionSettersClampValues() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.setCenteredWidth(900)
        XCTAssertEqual(store.centeredWidth, 900)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.layout.centeredWidth"), 900)

        store.setCenteredWidth(200)
        XCTAssertEqual(store.centeredWidth, 360)

        store.setCenteredWidth(3000)
        XCTAssertEqual(store.centeredWidth, 1600)

        store.setIslandGap(15)
        XCTAssertEqual(store.islandGap, 15)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.layout.islandGap"), 15)

        store.setIslandGap(0.1)
        XCTAssertEqual(store.islandGap, 0.5)

        store.setIslandMargin(24)
        XCTAssertEqual(store.islandMargin, 24)
        XCTAssertEqual(defaults.double(forKey: "com.katikati.layout.islandMargin"), 24)

        store.setIslandMargin(-10)
        XCTAssertEqual(store.islandMargin, 0)
    }

    /// Phase 40e: the exact-width sliders retired, so a preset is the only sizing — and picking one must
    /// clear any stored width, including one a pre-40e install migrated into `exactWidth`. Otherwise a
    /// hidden override would keep beating the preset the user just chose.
    /// Phase 12: the two Appearance plate knobs default to the identity, clamp to their sliders'
    /// range, and round-trip — a stored value outside the range is pulled back in on read.
    func testThemeTuningDefaultsToIdentityClampsAndPersists() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.themeTuning, .identity)
        XCTAssertEqual(store.themeVibrancy, DockThemeStyle.identityVibrancy)
        XCTAssertEqual(store.themeContrast, 1)
        XCTAssertEqual(store.themeTranslucency, DockThemeStyle.identityTranslucency)

        store.setThemeVibrancy(5)
        store.setThemeContrast(0.01)
        store.setThemeTranslucency(0)
        XCTAssertEqual(store.themeVibrancy, DockThemeStyle.vibrancyRange.upperBound)
        XCTAssertEqual(store.themeContrast, DockThemeStyle.contrastRange.lowerBound)
        XCTAssertEqual(store.themeTranslucency, DockThemeStyle.translucencyRange.lowerBound)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.themeVibrancy, DockThemeStyle.vibrancyRange.upperBound)
        XCTAssertEqual(reloaded.themeContrast, DockThemeStyle.contrastRange.lowerBound)
        XCTAssertEqual(reloaded.themeTranslucency, DockThemeStyle.translucencyRange.lowerBound)

        // A hand-edited key cannot put the plate outside what the sliders can express.
        defaults.set(99.0, forKey: "com.katikati.theme.vibrancy")
        defaults.set(-1.0, forKey: "com.katikati.theme.translucency")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).themeVibrancy, DockThemeStyle.vibrancyRange.upperBound)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).themeTranslucency, DockThemeStyle.translucencyRange.lowerBound)
    }

    func testSetWidgetSizeClearsAnyWidthOverride() {
        let defaults = makeDefaults()
        // A pre-40e install: a legacy width for the clock, migrated into the layout at first read.
        defaults.set(["clock": 300], forKey: "widgetWidths")
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.widgetLayout.instance(for: .clock).exactWidth, 300,
                       "the legacy width is still honoured on read, so the upgrade is not a surprise")

        store.setWidgetSize(.medium, for: .clock)
        XCTAssertNil(store.widgetLayout.instance(for: .clock).exactWidth,
                     "choosing a preset drops the override, so S/M/L is authoritative")
        XCTAssertEqual(store.widgetLayout.instance(for: .clock).size, .medium)
    }

    /// Control Centre at the trailing end (2026-10-22) is off on a fresh install, and only the
    /// one-plate bars take it: a split bar's capsule came back blank once it moved into the Widgets
    /// island's plate, so those modes keep the arrangement that has shipped for months.
    func testControlCentreTrailingIsOptInAndOnePlateOnly() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.controlCentreTrailing)
        XCTAssertTrue(store.controlCentreAtTrailingEnd, "on by default in detached capsule (DO-2)")

        store.setControlCentreTrailing(false)
        XCTAssertFalse(store.controlCentreAtTrailingEnd)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).controlCentreTrailing, "and it persists")

        store.setControlCentreTrailing(true)
        XCTAssertTrue(store.controlCentreAtTrailingEnd)

        store.setBarLayoutMode(.split4)
        XCTAssertFalse(store.controlCentreAtTrailingEnd, "split bars keep the old arrangement")
        store.setBarLayoutMode(.windows)
        XCTAssertTrue(store.controlCentreAtTrailingEnd)

        store.setDrawerPlacement(.left)
        XCTAssertFalse(store.controlCentreAtTrailingEnd, "the capsule's slot is on the right")
    }

    // MARK: AI Tracking opt-in (slice DP-2)

    func testAIStartsHiddenAndAnExplicitOptInSurvivesRelaunch() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(store.dockSlotLayout.visibleItems.contains(.aiTracking),
                       "AI Tracking is opt-in, so a fresh install hides it")

        store.setDockSlotItem(.aiTracking, hidden: false)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).dockSlotLayout.visibleItems.contains(.aiTracking),
                      "a user's opt-in is never overridden by the default-off migration")

        store.setDockSlotItem(.aiTracking, hidden: true)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).dockSlotLayout.visibleItems.contains(.aiTracking),
                       "and turning it back off also sticks")
    }

    func testVisibleAIFromAnEarlierInstallIsHiddenOnceAndRespectsTheChoice() {
        let defaults = makeDefaults()
        // A pre-DP-2 install: stored layout with AI visible, no explicit choice, no migration mark.
        let visible = DockSlotLayout(
            items: DockSlotLayout.default.items.map {
                $0.item == .aiTracking ? DockSlotEntry(item: .aiTracking, isHidden: false) : $0
            },
            trailingCapsule: .controlCenter)
        defaults.set(visible.encoded(), forKey: DockSlotLayout.defaultsKey)

        let store = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(store.dockSlotLayout.visibleItems.contains(.aiTracking),
                       "the one-time hide applies to an install that never chose")
        XCTAssertTrue(defaults.bool(forKey: DockAITrackingDefault.migrationKey))

        store.setDockSlotItem(.aiTracking, hidden: false)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).dockSlotLayout.visibleItems.contains(.aiTracking),
                      "after the migration ran, the user's later opt-in is final")
    }

    private func makeDefaults() -> UserDefaults {
        let defaults = TestDefaults.make("com.katikati.tests", for: self)
        return defaults
    }

    // MARK: Modular Dock slot layout (slice MD-2)

    func testDockSlotLayoutMigratesFromLegacyUtilitiesAndSectionsOnce() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: "com.katikati.dock.controlCentreTrailing")
        defaults.set(true, forKey: "com.katikati.dock.utilitiesMigrated.v1")
        let utilities = DockUtilitiesConfig(order: [.trash, .drawer, .screenshots, .clipboard, .dictionary, .terminal, .downloads],
                                            hidden: [.clipboard])
        defaults.set(utilities.encoded(), forKey: DockUtilitiesConfig.defaultsKey)
        var instances = BarSection.canonicalOrder.map { WidgetInstance(section: $0, isVisible: !$0.startsHidden) }
        instances.removeAll { $0.section == .media }
        instances.insert(WidgetInstance(section: .media, isVisible: true), at: 0)
        defaults.set(WidgetLayout(instances: instances).encoded(), forKey: WidgetLayout.defaultsKey)

        let store = AppSettingsStore(defaults: defaults)
        let layout = store.dockSlotLayout

        XCTAssertEqual(layout.visibleItems.first, .music, "the user's own section order leads")
        XCTAssertTrue(DockModularityValidator.isModular(layout))
        // The disc's placement follows the legacy switch, which is off on a fresh install: the
        // capsule hosts nothing and Control Centre stays a strip slot (a capsule holding a disc the
        // bar draws on the strip was the mismatch found live on 2026-11-20).
        XCTAssertNil(layout.trailingCapsule)
        XCTAssertEqual(layout.visibleItems.last, .controlCenter)
        XCTAssertEqual(layout.items.first { $0.item == .clipboard }?.isHidden, true)
        XCTAssertEqual(layout.items.map(\.item).filter { $0.utilityKind != nil },
                       [.trash, .drawer, .screenshots, .clipboard, .dictionary, .terminal, .downloads, .translate])
        XCTAssertNotNil(defaults.data(forKey: DockSlotLayout.defaultsKey), "the migration is written once")
        XCTAssertNotNil(defaults.data(forKey: DockUtilitiesConfig.defaultsKey), "the legacy key stays for a downgrade")

        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout, layout,
                       "the second launch decodes instead of migrating again")
    }

    func testDockSlotLayoutPersistsEditsAndSurvivesCorruptState() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "com.katikati.dock.controlCentreTrailing")
        let store = AppSettingsStore(defaults: defaults)
        let reversed = DockSlotLayout(items: Array(store.dockSlotLayout.items.reversed()),
                                      trailingCapsule: .controlCenter)
        store.setDockSlotLayout(reversed)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout, reversed)

        store.setDockSlotItem(.clipboard, hidden: true)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout.items.first { $0.item == .clipboard }?.isHidden,
                       true, "hiding a slot does not move it")

        defaults.set(Data("not a layout".utf8), forKey: DockSlotLayout.defaultsKey)
        XCTAssertTrue(DockModularityValidator.isModular(AppSettingsStore(defaults: defaults).dockSlotLayout),
                      "corrupt state never blocks launch")
    }

    func testDockSectionOrderFollowsSlotsAndKeepsLegacyOnlyWidgets() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        XCTAssertEqual(store.dockSectionOrder.filter { $0 == .utilities }.count, 1)
        XCTAssertEqual(store.dockSectionOrder.filter { $0 == .apps }.count, 1)

        store.setDockSlotItem(.music, hidden: true)
        XCTAssertFalse(store.dockSectionOrder.contains(.media),
                       "a hidden slot leaves the strip order")
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSectionOrder.contains(.media), false)

        store.setWidgetVisible(true, for: .system)
        XCTAssertTrue(store.dockSectionOrder.contains(.system),
                      "a widget without a slot still renders where the user put it")
        XCTAssertEqual(store.dockVisibleUtilityCount, 6, "the legacy cluster count includes Drawer")
        store.setDockSlotItem(.trash, hidden: true)
        XCTAssertEqual(store.dockVisibleUtilityCount, 5, "hiding Trash removes one slot from the count")
    }

    // MARK: Modular Dock capsule (slice MD-3b / DO-2)

    func testControlCentreSwitchesBetweenCapsuleAndStrip() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.dockSlotLayout.trailingCapsule, .controlCenter, "Control Center defaults to the detached capsule")
        XCTAssertFalse(store.dockSlotLayout.items.contains { $0.item == .controlCenter })
        XCTAssertTrue(store.controlCentreAtTrailingEnd)

        store.setControlCentreTrailing(false)
        XCTAssertNil(store.dockSlotLayout.trailingCapsule)
        XCTAssertTrue(store.dockSlotLayout.visibleItems.contains(.controlCenter),
                      "turning the disc off puts it back on the strip instead of losing it")
        XCTAssertFalse(store.controlCentreAtTrailingEnd)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout, store.dockSlotLayout)

        store.setControlCentreTrailing(true)
        XCTAssertEqual(store.dockSlotLayout.trailingCapsule, .controlCenter)
        XCTAssertFalse(store.dockSlotLayout.items.contains { $0.item == .controlCenter })
        XCTAssertTrue(store.controlCentreAtTrailingEnd)

        store.setTrailingCapsule(.trash)
        XCTAssertEqual(store.dockSlotLayout.trailingCapsule, .trash)
        XCTAssertTrue(store.dockSlotLayout.visibleItems.contains(.controlCenter))
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout.trailingCapsule, .trash)
    }

    func testStoredLayoutIsReconciledWithTheFlagOnLaunch() {
        // Live check 2026-11-20: an install could hold a layout that disagrees with the flag (MD-2's
        // migration put Control Centre in the capsule while the switch said strip). Launch repairs
        // both directions so the settings card and the bar can never describe different bars.
        let stripDefaults = makeDefaults()
        stripDefaults.set(DockSlotLayout.default.encoded(), forKey: DockSlotLayout.defaultsKey)
        stripDefaults.set(false, forKey: "com.katikati.dock.controlCentreTrailing")
        let demoted = AppSettingsStore(defaults: stripDefaults).dockSlotLayout
        XCTAssertNil(demoted.trailingCapsule)
        XCTAssertTrue(demoted.visibleItems.contains(.controlCenter))

        let capsuleDefaults = makeDefaults()
        let onStrip = DockSlotLayout(items: DockSlotLayout.default.items
            + [DockSlotEntry(item: .controlCenter, isHidden: false)], trailingCapsule: nil)
        capsuleDefaults.set(onStrip.encoded(), forKey: DockSlotLayout.defaultsKey)
        capsuleDefaults.set(true, forKey: "com.katikati.dock.controlCentreTrailing")
        let promoted = AppSettingsStore(defaults: capsuleDefaults).dockSlotLayout
        XCTAssertEqual(promoted.trailingCapsule, .controlCenter,
                       "the flag says capsule, so the layout must host it there")
        XCTAssertEqual(promoted.items.count, onStrip.items.count - 1)
    }

    func testTrashAndDrawerSwitchesDriveTheirSlotsAndBack() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.showsTrashSlot)
        XCTAssertTrue(store.showsDrawerSlot, "Drawer is visible by default")

        store.setDockSlotItem(.trash, hidden: true)
        XCTAssertFalse(store.showsTrashSlot, "the slot row hides the Trash chip")
        XCTAssertFalse(store.showTrash, "and the legacy key follows it")

        store.setShowDrawer(true)
        XCTAssertTrue(store.showsDrawerSlot)
        XCTAssertTrue(store.showDrawer)

        store.setDockSlotItem(.drawer, hidden: true)
        XCTAssertFalse(store.showsDrawerSlot)
        XCTAssertFalse(store.showDrawer)

        store.setShowTrash(true)
        XCTAssertTrue(store.showsTrashSlot, "the old switch still writes the one truth")

        store.setShowTrash(false)
        XCTAssertFalse(store.showsTrashSlot)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.showsTrashSlot, "and it persists")
        XCTAssertFalse(reloaded.showTrash)
        store.setShowTrash(true)
    }

    func testFreshInstallUsesModularPresetWithDetachedControlCenter() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.dockSlotLayout, DockSlotLayout.default)
        XCTAssertEqual(store.dockSlotLayout.trailingCapsule, .controlCenter)
        XCTAssertEqual(store.dockSlotLayout.visibleItems, [
            .weather, .shelf, .apps, .drawer, .backgroundApps, .music,
            .screenshots, .clipboard, .dictionary, .translate, .terminal, .downloads, .trash
        ])
        XCTAssertEqual(store.backgroundActivityIconMode, .grid3x3)
        store.setBackgroundActivityIconMode(.ramPressureRing)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).backgroundActivityIconMode, .ramPressureRing)
    }

    func testSlotRowsKeepTheShelfAndBackgroundAppsKeysInStep() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)

        store.setDockSlotItem(.shelf, hidden: true)
        XCTAssertFalse(store.showShelf)
        XCTAssertFalse(store.showsShelfSlot)
        store.setDockSlotItem(.shelf, hidden: false)
        XCTAssertTrue(store.showShelf)

        store.setDockSlotItem(.backgroundApps, hidden: true)
        XCTAssertFalse(store.showBackgroundApps)
        store.setDockSlotItem(.backgroundApps, hidden: false)
        XCTAssertTrue(store.showBackgroundApps)
    }

    func testUntouchedOldDefaultMovesBackgroundAppsNextToDrawerOnLaunchOnce() {
        let defaults = makeDefaults()
        defaults.set(DockSlotLayoutBackgroundAppsDefault.previousPreset.encoded(), forKey: DockSlotLayout.defaultsKey)
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(store.dockSlotLayout, .default)
        XCTAssertTrue(defaults.bool(forKey: DockSlotLayoutBackgroundAppsDefault.migrationKey))

        // User hides it again after the migration: the next launch keeps it hidden.
        store.setDockSlotItem(.backgroundApps, hidden: true)
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.dockSlotLayout.visibleItems.contains(.backgroundApps))
        XCTAssertEqual(reloaded.dockSlotLayout.items.map(\.item), DockSlotLayout.default.items.map(\.item),
                       "hiding keeps the slot where the migration moved it")
    }

    func testShelfAndBackgroundAppsSwitchesDriveTheirSlots() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.showsShelfSlot)

        store.setShowShelf(false)
        XCTAssertFalse(store.showsShelfSlot)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).showsShelfSlot)
        XCTAssertEqual(store.dockSlotLayout.items.first { $0.item == .shelf }?.isHidden, true)
        store.setShowShelf(true)
        XCTAssertTrue(store.showsShelfSlot)

        XCTAssertTrue(store.showsBackgroundAppsSlot, "background apps is on by default next to the Drawer")
        store.setShowBackgroundApps(false)
        XCTAssertFalse(store.showsBackgroundAppsSlot)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).showsBackgroundAppsSlot)
        store.setShowBackgroundApps(true)
        XCTAssertTrue(store.showsBackgroundAppsSlot)
    }

    // MARK: Modular Dock settings (slice MD-4)

    func testResetRestoresVisibleDrawerWithoutOverwritingCustomLayoutOnLaunch() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.setDockSlotItem(.drawer, hidden: true)
        store.moveDockSlotItem(.shelf, by: 2)
        let reopened = AppSettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.dockSlotLayout, store.dockSlotLayout)
        XCTAssertFalse(reopened.showsDrawerSlot)
        reopened.resetDockSlotLayout()
        XCTAssertEqual(reopened.dockSlotLayout, .default)
        XCTAssertTrue(reopened.showDrawer)
    }

    func testMovingASlotReordersAndPersistsWithoutLosingHiddenSlots() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "com.katikati.dock.controlCentreTrailing")
        let store = AppSettingsStore(defaults: defaults)
        store.setDockSlotItem(.shelf, hidden: true)
        let before = store.dockSlotLayout.items.map(\.item)
        let shelfIndex = before.firstIndex(of: .shelf)!

        store.moveDockSlotItem(.shelf, by: shelfIndex == 0 ? 1 : -1)
        let after = store.dockSlotLayout.items.map(\.item)
        XCTAssertEqual(after[shelfIndex == 0 ? 1 : shelfIndex - 1], .shelf, "a hidden slot still moves")
        XCTAssertEqual(Set(after), Set(before), "nothing is lost")
        XCTAssertEqual(store.dockSlotLayout.items.first { $0.item == .shelf }?.isHidden, true)
        XCTAssertEqual(AppSettingsStore(defaults: defaults).dockSlotLayout.items.map(\.item), after)

        store.moveDockSlotItem(.shelf, by: -99)
        XCTAssertEqual(store.dockSlotLayout.items.first?.item, .shelf, "moves clamp at the head")
        store.moveDockSlotItem(.shelf, by: 99)
        XCTAssertEqual(store.dockSlotLayout.items.last?.item, .shelf, "and at the tail")
        XCTAssertEqual(store.dockSlotLayout.trailingCapsule, .controlCenter, "the capsule never moves")
    }

    // MARK: Preset -> rendered slots (DP-5)

    /// The strip draws `dockSlotLayout`, so a style's widget preset has to reach it, or the card's
    /// widget set never renders (Minimal kept showing Weather and Now Playing on the bar).
    func testMinimalStyleReachesTheRenderedSlotLayout() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults)
        store.applyDockStyle(.minimal, screenWidth: 1712)

        let sections = DockModularityValidator.derivedSections(for: store.dockSlotLayout,
                                                               mode: store.barLayoutMode)
        XCTAssertEqual(Set(sections), [.launcher, .apps, .utilities, .clock],
                       "Minimal renders apps + clock + utilities (plus the launcher FAB)")
        for item in [DockSlotItem.weather, .music, .dictionary, .terminal, .aiTracking] {
            XCTAssertFalse(store.dockSlotLayout.visibleItems.contains(item), "\(item) survived Minimal")
        }
        XCTAssertEqual(store.barLayoutMode, .centered)
    }

    /// A preset speaks about widgets: the utilities slots and the capsule host stay as they are.
    func testPresetVisibilityLeavesUtilitiesAndCapsuleAlone() {
        let layout = DockSlotLayout(
            items: DockSlotItem.allCases.filter { $0 != .controlCenter }
                .map { DockSlotEntry(item: $0, isHidden: false) },
            trailingCapsule: .controlCenter)
        let preset = WidgetPresets.builtIns.first { $0.id == "builtin.minimal" }!
        let applied = layout.applying(visibleSections: Set(preset.layout.visibleOrder))
        XCTAssertTrue(applied.visibleItems.contains(.drawer))
        XCTAssertTrue(applied.visibleItems.contains(.trash))
        XCTAssertEqual(applied.trailingCapsule, .controlCenter)
        XCTAssertFalse(applied.visibleItems.contains(.weather))
        XCTAssertFalse(applied.visibleItems.contains(.dictionary))
    }

    func testDockSpacingConfigMigrationAndPersistence() throws {
        let legacyDefaults = makeDefaults()
        let legacyObject = try JSONEncoder().encode(
            DockSpacingConfig(iconSpacing: 2, sectionSpacing: 6, dynamicCompressionEnabled: false)
        )
        legacyDefaults.set(legacyObject, forKey: DockSpacingConfig.legacyV1DefaultsKey)

        let migratedStore = AppSettingsStore(defaults: legacyDefaults)
        XCTAssertEqual(migratedStore.dockSpacingConfig.iconSpacing, 1)
        XCTAssertEqual(migratedStore.dockSpacingConfig.sectionSpacing,
                       DockSpacingConfig.sectionSpacingRange.lowerBound)
        XCTAssertFalse(migratedStore.dockSpacingConfig.dynamicCompressionEnabled)

        migratedStore.setDockSpacingConfig(
            DockSpacingConfig(iconSpacing: 0, sectionSpacing: 4, dynamicCompressionEnabled: true)
        )
        // A stored config that still equals the pre-2026-11-25 default was never customised, so it
        // follows the new tight default instead of pinning the old 6 pt gaps forever.
        let oldDefaultDefaults = makeDefaults()
        oldDefaultDefaults.set(try JSONEncoder().encode(DockSpacingConfig.legacyDefault),
                               forKey: DockSpacingConfig.defaultsKey)
        let oldDefaultStore = AppSettingsStore(defaults: oldDefaultDefaults)
        XCTAssertEqual(oldDefaultStore.dockSpacingConfig, DockSpacingConfig.default)

        let reloaded = AppSettingsStore(defaults: legacyDefaults)
        XCTAssertEqual(reloaded.dockSpacingConfig, DockSpacingConfig(iconSpacing: 0, sectionSpacing: 4, dynamicCompressionEnabled: true))
    }
}

/// 只回答「读状态那一刻在不在主线程」：不在 → `.on`。
private struct ThreadProbeLaunchBackend: LaunchAtLoginBackend {
    func readState() -> LaunchAtLoginState { Thread.isMainThread ? .off : .on }
    func setEnabled(_ enabled: Bool) throws {}
    func openSettings() {}
}

@MainActor
final class WallpaperAnimationSettingTests: XCTestCase {
    func testFollowDockThemeDefaultsToTrueAndPersists() {
        let suite = "katikati.theme.followDock.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(store.followDockTheme)

        store.setFollowDockTheme(false)
        XCTAssertFalse(AppSettingsStore(defaults: defaults).followDockTheme)

        store.setFollowDockTheme(true)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).followDockTheme)
    }
}
