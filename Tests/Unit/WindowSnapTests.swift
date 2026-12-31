import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import KatiKati

@MainActor
final class SnapPickerModelTests: XCTestCase {
    func testSelectionStartsEmptyAndArrowNavigationClampsToAvailableZones() {
        let model = SnapPickerModel()
        XCTAssertNil(model.selected)
        XCTAssertNil(model.selectedZone)
        model.move(by: 1)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.selectedZone, .leftHalf)
        model.move(by: 1)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.selectedZone, .rightHalf)
        model.move(by: 100)
        XCTAssertEqual(model.selected, SnapLayoutCatalog.presets.count - 1)
        XCTAssertEqual(model.selectedZone, SnapLayoutCatalog.presets.last?.areas.last?.zone)
        model.move(by: -100)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.selectedZone, .leftHalf)
    }

    func testAllTenCardsHaveWorkingNumberKeys() {
        let model = SnapPickerModel()
        var picked: [SnapPosition] = []
        model.onPick = { picked.append($0) }
        let numberKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
        for (index, keyCode) in numberKeyCodes.enumerated() {
            XCTAssertTrue(model.handle(keyCode: keyCode))
            XCTAssertEqual(model.selected, index)
        }
        XCTAssertEqual(picked, Array(model.presets.prefix(10)).compactMap { $0.areas.first?.zone })
        XCTAssertEqual(picked.last, .maximize)
    }

    func testRememberedZoneIsPreselectedOnTheNextOpen() {
        let suite = "SnapZoneMemoryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(SnapZoneMemory.zone(forBundleID: "com.example.Editor", defaults: defaults))
        SnapZoneMemory.remember(.focus, forBundleID: "com.example.Editor", defaults: defaults)
        XCTAssertEqual(SnapZoneMemory.zone(forBundleID: "com.example.Editor", defaults: defaults), .focus)
        XCTAssertNil(SnapZoneMemory.zone(forBundleID: "com.example.Other", defaults: defaults))
        XCTAssertNil(SnapZoneMemory.zone(forBundleID: nil, defaults: defaults))
        XCTAssertNil(SnapZoneMemory.zone(forBundleID: "   ", defaults: defaults))

        let memory = SnapZoneMemory.zone(forBundleID: "com.example.Editor", defaults: defaults)
        let model = SnapPickerModel()
        model.reset(remembered: memory)
        XCTAssertEqual(model.selectedZone, .focus)
        XCTAssertNotNil(model.selected)
        var picked: [SnapPosition] = []
        model.onPick = { picked.append($0) }
        XCTAssertTrue(model.handle(keyCode: 36))
        XCTAssertEqual(picked, [.focus], "Return repeats the remembered zone")
    }

    func testRememberedZoneUnknownToTheCatalogIsIgnored() {
        let model = SnapPickerModel()
        model.reset(remembered: .leftHalf)
        XCTAssertEqual(model.selectedZone, .leftHalf)
        model.reset()
        XCTAssertNil(model.selectedZone)
        XCTAssertNil(model.selected)
    }

    func testPickerAndCommandBarFramesCanBeUndoneThroughAutomation() throws {
        let workArea = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let initial = CGRect(x: 100, y: 200, width: 600, height: 400)
        let window = 1
        var history = WindowFrameHistory()
        history.record(window: window, frame: initial)

        let picker = SnapPickerModel()
        picker.onPick = { zone in history.record(window: window, frame: zone.frame(in: workArea)) }
        XCTAssertTrue(picker.handle(keyCode: 21))
        let snapped = try XCTUnwrap(history.currentFrame(for: window))
        XCTAssertEqual(snapped, CGRect(x: 0, y: 600, width: 1200, height: 300))

        let macro = try XCTUnwrap(BarMacro.matching("shrinkleft").first)
        let increment = try XCTUnwrap(macro.geometryIncrement)
        let resized = increment.frame(from: snapped, in: workArea)
        XCTAssertEqual(resized, CGRect(x: 20, y: 600, width: 1180, height: 300))
        history.record(window: window, frame: resized)

        // Exercise the real socket parser and dispatcher without moving a user's window.
        let previousDispatcher = ShortcutDispatcher.perform
        defer { ShortcutDispatcher.perform = previousDispatcher }
        var restored: CGRect?
        ShortcutDispatcher.perform = { action in
            switch action {
            case .snapUndo: restored = history.undo(window: window)
            case .snapRestoreInitial: restored = history.initialFrame(for: window)
            default: XCTFail("Unexpected window action: \(action)")
            }
        }
        let engine = TilingEngine.shared
        for (command, frame) in [("run snap-undo", snapped), ("run snap-restore-initial", initial)] {
            guard case .command(let action) = WorkspaceControlServer.parse(command) else {
                return XCTFail("Invalid automation command: \(command)")
            }
            XCTAssertTrue(engine.perform(action).hasPrefix("ok run "))
            XCTAssertEqual(restored, frame)
        }
    }

    func testPickDismissesBeforeApplyingAnyChosenZone() {
        let model = SnapPickerModel()
        var order: [String] = []
        var picked: [SnapPosition] = []
        model.onDismiss = { order.append("dismiss") }
        model.onPick = { zone in order.append("apply"); picked.append(zone) }
        model.pick(2)
        model.pick(zone: .rightHalf)
        model.pick(zone: .bottomRight)
        model.pick(zone: .centerThird)
        XCTAssertEqual(order, ["dismiss", "apply", "dismiss", "apply", "dismiss", "apply", "dismiss", "apply"])
        XCTAssertEqual(picked, [.leftThird, .rightHalf, .bottomRight, .centerThird])
    }

    func testArrowRowsJumpFourCardsAndKeepTheSubSelection() {
        let model = SnapPickerModel()
        model.move(by: 1)                       // halves, left
        model.moveByRow(1)
        XCTAssertEqual(model.selected, 4)        // the horizontal two-thirds card lives a row down
        XCTAssertEqual(model.selectedZone, .leftTwoThirds)
        model.moveByRow(-1)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.selectedZone, .leftHalf)
    }

    func testArrowRowsClampAtTheEdgesAndFallBackToTheFirstShape() {
        let model = SnapPickerModel()
        model.moveByRow(-1)                     // nothing selected yet: first card, first shape
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.selectedZone, .leftHalf)
        model.move(by: 4)                       // quarters, bottom-left
        XCTAssertEqual(model.selectedZone, .bottomLeft)
        model.moveByRow(1)                      // card 5 has two shapes; area 3 falls back to the first
        XCTAssertEqual(model.selected, 5)
        XCTAssertEqual(model.selectedZone, .topTwoThirds)
        model.moveByRow(1)                      // card 5 + 4 reaches Full Screen
        XCTAssertEqual(model.selected, 9)
        XCTAssertEqual(model.selectedZone, .maximize)
        model.moveByRow(1)                      // the next row would be beyond the grid
        XCTAssertEqual(model.selected, SnapLayoutCatalog.presets.count - 1)
        XCTAssertEqual(model.selectedZone, SnapLayoutCatalog.presets.last?.areas.first?.zone)
    }
}

final class WindowInspectorMathTests: XCTestCase {
    func testCocoaFrameHandlesStackedExternalDisplaysWithNegativeQuartzY() {
        let quartz = CGRect(x: -164, y: -900, width: 1200, height: 800)
        let cocoa = WindowInspectorMath.cocoaFrame(fromQuartz: quartz, primaryMaxY: 1112)
        XCTAssertEqual(cocoa, CGRect(x: -164, y: 1212, width: 1200, height: 800))
    }

    func testCpuPercentScalesMachTimebaseAndResetsAcrossPidChange() {
        // Apple Silicon timebase: 125 / 3 ns per tick. 24_000_000 ticks = 1_000_000_000 ns (100% of 1s).
        let pct = WindowInspectorMath.cpuPercent(
            previous: (pid: 100, wall: 10.0, ticks: 1_000_000),
            current: (pid: 100, wall: 11.0, ticks: 25_000_000),
            timebaseNumer: 125,
            timebaseDenom: 3
        )
        XCTAssertEqual(pct, 100.0, accuracy: 0.001)

        let pidChanged = WindowInspectorMath.cpuPercent(
            previous: (pid: 100, wall: 10.0, ticks: 1_000_000),
            current: (pid: 200, wall: 11.0, ticks: 99_000_000),
            timebaseNumer: 125,
            timebaseDenom: 3
        )
        XCTAssertEqual(pidChanged, 0)
    }
}

final class WindowSnapTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 40, width: 1440, height: 800)

    func testHalvesAndQuartersTileTheVisibleArea() {
        let l = SnapPosition.leftHalf.frame(in: visible), r = SnapPosition.rightHalf.frame(in: visible)
        XCTAssertEqual(l.maxX, r.minX)
        XCTAssertEqual(l.union(r), visible)
        let quarters = [SnapPosition.topLeft, .topRight, .bottomLeft, .bottomRight].map { $0.frame(in: visible) }
        XCTAssertEqual(quarters.reduce(0) { $0 + $1.width * $1.height }, visible.width * visible.height)
        XCTAssertEqual(SnapPosition.topLeft.frame(in: visible).maxY, visible.maxY, "top zones hug the top")
    }

    func testThirdsAndMaximizeAndOffsetOrigin() {
        let thirds = [SnapPosition.leftThird, .centerThird, .rightThird].map { $0.frame(in: visible) }
        XCTAssertEqual(thirds.reduce(0) { $0 + $1.width }, visible.width, accuracy: 2)
        XCTAssertEqual(SnapPosition.maximize.frame(in: visible), visible)
        let second = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        XCTAssertEqual(SnapPosition.rightHalf.frame(in: second).minX, 1440 + 960)
        XCTAssertEqual(SnapPosition.bottomHalf.frame(in: second).minY, -200)
    }

    func testVerticalThirdsCoverTheHeightAndMirrorTwoThirds() {
        let unitThird = CGRect(x: 0, y: 2.0 / 3.0, width: 1, height: 1.0 / 3.0)
        let unitMiddle = CGRect(x: 0, y: 1.0 / 3.0, width: 1, height: 1.0 / 3.0)
        let unitBottom = CGRect(x: 0, y: 0, width: 1, height: 1.0 / 3.0)
        XCTAssertEqual(SnapPosition.topThird.unit, unitThird)
        XCTAssertEqual(SnapPosition.middleThird.unit, unitMiddle)
        XCTAssertEqual(SnapPosition.bottomThird.unit, unitBottom)
        XCTAssertEqual(SnapPosition.topTwoThirds.unit, CGRect(x: 0, y: 1.0 / 3.0, width: 1, height: 2.0 / 3.0))
        XCTAssertEqual(SnapPosition.bottomTwoThirds.unit, CGRect(x: 0, y: 0, width: 1, height: 2.0 / 3.0))

        let bands = [SnapPosition.topThird, .middleThird, .bottomThird].map { $0.frame(in: visible) }
        XCTAssertEqual(bands.reduce(0) { $0 + $1.height }, visible.height, accuracy: 2)
        XCTAssertEqual(bands.map(\.width), [visible.width, visible.width, visible.width])
        XCTAssertEqual(SnapPosition.topThird.frame(in: visible).maxY, visible.maxY)
        XCTAssertEqual(SnapPosition.bottomThird.frame(in: visible).minY, visible.minY)
        XCTAssertEqual(SnapPosition.topTwoThirds.frame(in: visible).height, visible.height * 2 / 3, accuracy: 2)
        XCTAssertEqual(SnapPosition.bottomTwoThirds.frame(in: visible).minY, visible.minY)
    }

    func testAccessibilityOriginFlipsToTopLeft() {
        let cocoa = CGRect(x: 100, y: 40, width: 500, height: 400)   // bottom edge 40, top edge 440
        let p = SnapPosition.accessibilityOrigin(of: cocoa, primaryMaxY: 900)
        XCTAssertEqual(p, CGPoint(x: 100, y: 460))
    }

    func testEveryZoneStaysInsideTheUnitSquare() {
        for zone in SnapPosition.allCases {
            let u = zone.unit
            XCTAssertGreaterThanOrEqual(u.minX, 0); XCTAssertGreaterThanOrEqual(u.minY, 0)
            XCTAssertLessThanOrEqual(u.maxX, 1.000001); XCTAssertLessThanOrEqual(u.maxY, 1.000001)
        }
        XCTAssertEqual(SnapPosition.allCases.count, 30, "AT-7's focus size, the Loop-parity vertical thirds and the 3×3 grid")
    }

    func testSnapZonePlannerResolvesEdgesAndCornersOnly() {
        let area = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let margin: CGFloat = 20
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 5, y: 400), in: area, edgeMargin: margin), .leftHalf)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 995, y: 400), in: area, edgeMargin: margin), .rightHalf)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 500, y: 795), in: area, edgeMargin: margin), .topHalf)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 500, y: 5), in: area, edgeMargin: margin), .bottomHalf)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 5, y: 795), in: area, edgeMargin: margin), .topLeft)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 995, y: 795), in: area, edgeMargin: margin), .topRight)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 5, y: 5), in: area, edgeMargin: margin), .bottomLeft)
        XCTAssertEqual(SnapZonePlanner.edgeZone(at: CGPoint(x: 995, y: 5), in: area, edgeMargin: margin), .bottomRight)
        XCTAssertNil(SnapZonePlanner.edgeZone(at: CGPoint(x: 500, y: 400), in: area, edgeMargin: margin))
        XCTAssertNil(SnapZonePlanner.edgeZone(at: CGPoint(x: 40, y: 400), in: area, edgeMargin: margin))
        XCTAssertNil(SnapZonePlanner.edgeZone(at: .zero, in: .zero))
    }

    func testSnapZonePlannerExposesThirdsCenterAndMaximizePreviews() {
        let area = CGRect(x: 100, y: 50, width: 900, height: 600)
        XCTAssertEqual(SnapZonePlanner.zones(in: area, layout: .edgesAndCorners).count, 8)
        XCTAssertEqual(SnapZonePlanner.zones(in: area, layout: .thirds).count, 5)
        XCTAssertEqual(SnapZonePlanner.zones(in: area, layout: .verticalThirds).count, 5)
        XCTAssertEqual(SnapZonePlanner.zones(in: area, layout: .centerAndMaximize).count, 2)
        for zone in SnapZonePlanner.zones(in: area, layout: .thirds) {
            XCTAssertTrue(area.contains(zone.frame))
            XCTAssertEqual(zone.frame, zone.position.frame(in: area))
        }
        XCTAssertEqual(SnapZonePlanner.previewFrame(for: .maximize, in: area), area)
        XCTAssertEqual(SnapZonePlanner.previewFrame(for: .center, in: area), SnapPosition.center.frame(in: area))
    }

    func testGreenButtonBehaviorDefaultsAndRoundTrip() throws {
        XCTAssertEqual(GreenButtonBehavior.allCases.count, 2)
        // MX-3: maximize is the shipped default, matching Vorssaint; `.nativeFullscreen` is the opt-out.
        XCTAssertEqual(GreenButtonBehavior.defaultValue, .maximizeInCurrentSpace)
        XCTAssertTrue(GreenButtonBehavior.nativeFullscreen.usesNativeFullscreen)
        XCTAssertFalse(GreenButtonBehavior.maximizeInCurrentSpace.usesNativeFullscreen)
        let decoded = try JSONDecoder().decode(GreenButtonBehavior.self,
                                               from: JSONEncoder().encode(GreenButtonBehavior.maximizeInCurrentSpace))
        XCTAssertEqual(decoded, .maximizeInCurrentSpace)
    }

    func testSnapZonePlannerResolvesEveryPointerLayout() {
        let area = CGRect(x: 100, y: 50, width: 900, height: 600)
        let left = SnapZonePlanner.resolve(at: CGPoint(x: 105, y: 350), in: area)
        XCTAssertEqual(left?.position, .leftHalf)
        XCTAssertEqual(left?.frame, SnapPosition.leftHalf.frame(in: area))

        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 200, y: 350), in: area, layout: .thirds)?.position, .leftThird)
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 350), in: area, layout: .thirds)?.position, .centerThird)
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 950, y: 350), in: area, layout: .thirds)?.position, .rightThird)
        // Vertical thirds: Cocoa y grows upward, so the top band is the high fraction.
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 600), in: area, layout: .verticalThirds)?.position, .topThird)
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 350), in: area, layout: .verticalThirds)?.position, .middleThird)
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 80), in: area, layout: .verticalThirds)?.position, .bottomThird)
        XCTAssertNil(SnapZonePlanner.resolve(at: CGPoint(x: 0, y: 0), in: area, layout: .verticalThirds))

        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 350), in: area, layout: .centerAndMaximize)?.position, .center)
        XCTAssertEqual(SnapZonePlanner.resolve(at: CGPoint(x: 110, y: 60), in: area, layout: .centerAndMaximize)?.position, .maximize)
        XCTAssertNil(SnapZonePlanner.resolve(at: CGPoint(x: 0, y: 0), in: area, layout: .thirds))
        XCTAssertNil(SnapZonePlanner.resolve(at: CGPoint(x: 550, y: 350), in: .zero))
        XCTAssertEqual(SnapZonePlanner.dragLayout(optionDown: false), .edgesAndCorners)
        XCTAssertEqual(SnapZonePlanner.dragLayout(optionDown: true), .thirds)
    }

    func testSnapGapsClampingAndDefaults() {
        let clamped = SnapGaps(outer: -8, inner: 99)
        XCTAssertEqual(clamped, SnapGaps(outer: 0, inner: 32))

        let suiteName = "com.katikati.tests.snapgaps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(SnapGaps.current(defaults: defaults), .zero)

        defaults.set(14.0, forKey: SnapGaps.outerKey)
        defaults.set(8.0, forKey: SnapGaps.innerKey)
        XCTAssertEqual(SnapGaps.current(defaults: defaults), SnapGaps(outer: 14, inner: 8))
    }

    func testSnapPositionFrameWithOuterAndInnerGaps() {
        let area = CGRect(x: 0, y: 40, width: 1000, height: 600)
        let gaps = SnapGaps(outer: 10, inner: 12) // padded: (10, 50, 980, 580)

        let maxFrame = SnapPosition.maximize.frame(in: area, gaps: gaps)
        XCTAssertEqual(maxFrame, CGRect(x: 10, y: 50, width: 980, height: 580))

        let left = SnapPosition.leftHalf.frame(in: area, gaps: gaps)
        let right = SnapPosition.rightHalf.frame(in: area, gaps: gaps)
        XCTAssertEqual(left, CGRect(x: 10, y: 50, width: 484, height: 580))
        XCTAssertEqual(right, CGRect(x: 506, y: 50, width: 484, height: 580))
        XCTAssertEqual(right.minX - left.maxX, 12)

        let topLeft = SnapPosition.topLeft.frame(in: area, gaps: gaps)
        let bottomRight = SnapPosition.bottomRight.frame(in: area, gaps: gaps)
        XCTAssertEqual(topLeft, CGRect(x: 10, y: 346, width: 484, height: 284))
        XCTAssertEqual(bottomRight, CGRect(x: 506, y: 50, width: 484, height: 284))
        XCTAssertEqual(topLeft.minY - bottomRight.maxY, 12)

        let twoThirds = SnapPosition.leftTwoThirds.frame(in: area, gaps: SnapGaps(outer: 10, inner: 0))
        XCTAssertEqual(twoThirds, CGRect(x: 10, y: 50, width: 653, height: 580))
    }

    func testSnapZonePlannerAndDockClearanceParity() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let gaps = SnapGaps(outer: 8, inner: 10)

        let bottomArea = DockReserve.workArea(visible: visible, screen: screen,
                                              dock: CGRect(x: 320, y: 0, width: 800, height: 70))
        let bottomZone = SnapZonePlanner.resolve(at: CGPoint(x: 2, y: 400), in: bottomArea,
                                                 layout: .edgesAndCorners, edgeMargin: 12, gaps: gaps)
        XCTAssertEqual(bottomZone?.position, .leftHalf)
        XCTAssertEqual(bottomZone?.frame, SnapPosition.leftHalf.frame(in: bottomArea, gaps: gaps))
        XCTAssertGreaterThanOrEqual(bottomZone?.frame.minY ?? 0, 78)

        let leftArea = DockReserve.workArea(visible: visible, screen: screen,
                                            dock: CGRect(x: 0, y: 150, width: 64, height: 600))
        XCTAssertEqual(SnapPosition.leftHalf.frame(in: leftArea, gaps: gaps).minX, 72)

        let rightArea = DockReserve.workArea(visible: visible, screen: screen,
                                             dock: CGRect(x: 1376, y: 150, width: 64, height: 600))
        XCTAssertEqual(SnapPosition.rightHalf.frame(in: rightArea, gaps: gaps).maxX, 1368)
    }

    func testSnapDragSessionSeedsOnceAndRejectsOutsideDrags() {
        var session = SnapDragSession()
        let windowFrame = CGRect(x: 200, y: 150, width: 800, height: 500)
        let pressID = session.beginPress(at: CGPoint(x: 50, y: 50))
        XCTAssertFalse(session.isIdle, "subsequent drag ticks must not re-seed the same press")
        XCTAssertNil(session.seededPressID)

        session.applySeed(pressID: pressID, windowFrameCocoa: windowFrame, windowOriginQuartz: CGPoint(x: 200, y: 250))
        XCTAssertEqual(session.phase, .rejected(pressID: pressID))
        XCTAssertNil(session.seededPressID, "rejected desktop/outside drags never poll AXPosition again")
        XCTAssertFalse(session.isTracking)

        let edgeZone = SnapZonePlanner.resolve(at: CGPoint(x: 2, y: 400), in: visible)
        XCTAssertNil(session.finishPress(activeZone: edgeZone))
        XCTAssertTrue(session.isIdle)
    }

    func testSnapDragSessionIgnoresInteriorScrollbarAndTextDrags() {
        var session = SnapDragSession()
        let windowFrame = CGRect(x: 100, y: 100, width: 900, height: 600)
        let initialOrigin = CGPoint(x: 100, y: 200)
        let pressID = session.beginPress(at: CGPoint(x: 992, y: 400))
        session.applySeed(pressID: pressID, windowFrameCocoa: windowFrame, windowOriginQuartz: initialOrigin)
        XCTAssertEqual(session.seededPressID, pressID)

        // Dragging a scrollbar or text selection all the way to the screen edge leaves AXPosition unchanged.
        XCTAssertFalse(session.observeWindowOrigin(initialOrigin, pressID: pressID))
        XCTAssertFalse(session.observeWindowOrigin(CGPoint(x: 101.2, y: 200.5), pressID: pressID), "sub-2pt jitter stays disarmed")
        XCTAssertFalse(session.isTracking)

        let rightZone = SnapZonePlanner.resolve(at: CGPoint(x: 1438, y: 400), in: visible)
        XCTAssertNotNil(rightZone)
        XCTAssertNil(session.finishPress(activeZone: rightZone), "interior drags must never snap on release")
    }

    func testSnapDragSessionArmsOnRealWindowMoveAndIgnoresStalePressIDs() {
        var session = SnapDragSession()
        let windowFrame = CGRect(x: 200, y: 150, width: 800, height: 500)
        let initialOrigin = CGPoint(x: 200, y: 250)
        let staleID = session.beginPress(at: CGPoint(x: 400, y: 640))
        let activeID = session.beginPress(at: CGPoint(x: 400, y: 640))

        session.applySeed(pressID: staleID, windowFrameCocoa: nil, windowOriginQuartz: nil)
        XCTAssertEqual(session.phase, .seeding(pressID: activeID, mouseDown: CGPoint(x: 400, y: 640)))

        session.applySeed(pressID: activeID, windowFrameCocoa: windowFrame, windowOriginQuartz: initialOrigin)
        XCTAssertTrue(session.observeWindowOrigin(CGPoint(x: 202.5, y: 250), pressID: activeID))
        XCTAssertTrue(session.isTracking)
        XCTAssertNil(session.seededPressID, "once armed, drag ticks stop polling AXPosition")

        let leftZone = SnapZonePlanner.resolve(at: CGPoint(x: 4, y: 400), in: visible)
        XCTAssertEqual(session.finishPress(activeZone: leftZone), leftZone)
        XCTAssertTrue(session.isIdle)
    }
}

/// 54a: a plain click keeps its old meaning; the modifiers are the only change.
final class DockClickPolicyTests: XCTestCase {
    func testModifierTable() {
        XCTAssertEqual(DockClickPolicy.action(optionDown: false, commandDown: false), .toggle)
        XCTAssertEqual(DockClickPolicy.action(optionDown: true, commandDown: false), .hide)
        XCTAssertEqual(DockClickPolicy.action(optionDown: false, commandDown: true), .minimize)
        XCTAssertEqual(DockClickPolicy.action(optionDown: true, commandDown: true), .toggle,
                       "both modifiers are not a third action")
    }
}

/// 53d: opt-in per app, empty by default, and only the some-to-none transition quits.
final class QuitOnLastWindowPolicyTests: XCTestCase {
    func testEmptyListIsOffAndProtectedAppsAreNeverOurs() {
        XCTAssertFalse(QuitOnLastWindowPolicy.parse("").applies(to: "com.apple.TextEdit"))
        let policy = QuitOnLastWindowPolicy.parse("com.apple.TextEdit, com.apple.finder, com.katikati.app")
        XCTAssertTrue(policy.applies(to: "com.apple.TextEdit"))
        XCTAssertFalse(policy.applies(to: "com.apple.finder"))
        XCTAssertFalse(policy.applies(to: "com.katikati.app"))
        XCTAssertFalse(policy.applies(to: nil))
    }

    func testOnlySomeToNoneQuitsAndAnUnknownReadNeverDoes() {
        XCTAssertTrue(QuitOnLastWindowPolicy.shouldQuit(hadWindow: true, windowCount: 0))
        XCTAssertFalse(QuitOnLastWindowPolicy.shouldQuit(hadWindow: true, windowCount: 2))
        XCTAssertFalse(QuitOnLastWindowPolicy.shouldQuit(hadWindow: false, windowCount: 0),
                       "an app that never had a window (launch, background activation) is left alone")
        XCTAssertFalse(QuitOnLastWindowPolicy.shouldQuit(hadWindow: true, windowCount: nil),
                       "a failed AX read is unknown, never zero")
    }

    func testIdleAppAutoQuitPolicyEligibilityAndThresholds() {
        XCTAssertFalse(IdleAppAutoQuitPolicy.isEligible(bundleID: "com.apple.Safari"))
        XCTAssertFalse(IdleAppAutoQuitPolicy.isEligible(bundleID: "com.katikati.app"))
        XCTAssertTrue(IdleAppAutoQuitPolicy.isEligible(bundleID: "com.spotify.client"))
        XCTAssertTrue(IdleAppAutoQuitPolicy.isEligible(bundleID: "com.google.Chrome"))

        let disabledPolicy = IdleAppAutoQuitPolicy(idleThresholdSeconds: 0)
        XCTAssertFalse(disabledPolicy.shouldQuit(bundleID: "com.spotify.client", idleDuration: 7200))

        let policy = IdleAppAutoQuitPolicy(idleThresholdSeconds: 1800) // 30 mins
        XCTAssertFalse(policy.shouldQuit(bundleID: "com.spotify.client", idleDuration: 600))
        XCTAssertTrue(policy.shouldQuit(bundleID: "com.spotify.client", idleDuration: 1801))

        // Suppressed while playing media or when an AI agent is working
        XCTAssertFalse(policy.shouldQuit(bundleID: "com.spotify.client", idleDuration: 3600, isPlayingMedia: true))
        XCTAssertFalse(policy.shouldQuit(bundleID: "com.spotify.client", idleDuration: 3600, isAgentWorking: true))
        XCTAssertFalse(policy.shouldQuit(bundleID: "com.apple.Notes", idleDuration: 3600))
    }

    func testQuitOnLastWindowPolicyModesAndWindowFilter() {
        let offPolicy = QuitOnLastWindowPolicy.parse("com.spotify.client", mode: .off)
        XCTAssertFalse(offPolicy.applies(to: "com.spotify.client"))

        let globalPolicy = QuitOnLastWindowPolicy.parse("", mode: .allExceptExcluded, excludedRaw: "com.tinyspeck.slackmacgap")
        XCTAssertTrue(globalPolicy.applies(to: "com.spotify.client"))
        XCTAssertFalse(globalPolicy.applies(to: "com.tinyspeck.slackmacgap"))
        XCTAssertFalse(globalPolicy.applies(to: "com.apple.finder"), "system surfaces remain always ignored")

        XCTAssertTrue(QuitOnLastWindowPolicy.isCountableWindow(subrole: "AXStandardWindow", size: CGSize(width: 800, height: 600)))
        XCTAssertTrue(QuitOnLastWindowPolicy.isCountableWindow(subrole: "AXDialog", size: CGSize(width: 400, height: 300)))
        XCTAssertFalse(QuitOnLastWindowPolicy.isCountableWindow(subrole: "AXUnknown", size: CGSize(width: 400, height: 300)))
        XCTAssertFalse(QuitOnLastWindowPolicy.isCountableWindow(subrole: "AXStandardWindow", size: .zero))
        XCTAssertEqual(QuitOnLastWindowPolicy.clampDelay(0.05), 0.25)
        XCTAssertEqual(QuitOnLastWindowPolicy.clampDelay(10.0), 5.0)
    }

    func testIdleAppPolicyActionsMemoryAndPerAppOverrides() {
        let oneGB: UInt64 = 1024 * 1024 * 1024
        let overrides = IdleAppAutoQuitPolicy.parsePerAppActions("com.tinyspeck.slackmacgap=keep, com.spotify.client=hide")
        XCTAssertEqual(IdleAppAutoQuitPolicy.serializePerAppActions(overrides), "com.spotify.client=hide, com.tinyspeck.slackmacgap=keep")

        let policy = IdleAppAutoQuitPolicy(
            idleThresholdSeconds: 1800,
            defaultAction: .notify,
            minMemoryBytes: oneGB,
            perAppActions: overrides
        )
        // Below RAM filter -> nil even when idle
        XCTAssertNil(policy.resolvedAction(bundleID: "com.google.Chrome", idleDuration: 2400, memoryBytes: 500 * 1024 * 1024))
        // Idle AND above RAM filter -> .notify
        XCTAssertEqual(policy.resolvedAction(bundleID: "com.google.Chrome", idleDuration: 2400, memoryBytes: 2 * oneGB), .notify)
        // Per-app .keep suppresses
        XCTAssertNil(policy.resolvedAction(bundleID: "com.tinyspeck.slackmacgap", idleDuration: 3600, memoryBytes: 2 * oneGB))
        // Per-app .hide overrides default .notify
        XCTAssertEqual(policy.resolvedAction(bundleID: "com.spotify.client", idleDuration: 2400, memoryBytes: 2 * oneGB), .hide)

        // Standalone per-app timeout works even when global idleThresholdSeconds == 0
        let rules = IdleAppAutoQuitPolicy.parsePerAppRules("com.spotify.client=quit:15, com.tinyspeck.slackmacgap=keep")
        XCTAssertEqual(rules.timeouts["com.spotify.client"], 900)
        XCTAssertEqual(
            IdleAppAutoQuitPolicy.serializePerAppRules(actions: rules.actions, timeouts: rules.timeouts),
            "com.spotify.client=quit:15, com.tinyspeck.slackmacgap=keep"
        )
        let standalone = IdleAppAutoQuitPolicy(
            idleThresholdSeconds: 0,
            defaultAction: .off,
            perAppActions: rules.actions,
            perAppTimeouts: rules.timeouts
        )
        XCTAssertNil(standalone.resolvedAction(bundleID: "com.spotify.client", idleDuration: 600))
        XCTAssertEqual(standalone.resolvedAction(bundleID: "com.spotify.client", idleDuration: 901), .quit)
        XCTAssertNil(standalone.resolvedAction(bundleID: "com.google.Chrome", idleDuration: 3600))
    }

    func testPerAppTimeoutRoundTripAndStandaloneDefault() {
        // Setting a delay for an app with no rule gives it a standing .notify rule.
        let added = IdleAppAutoQuitPolicy.rulesBySettingTimeout(1800, for: "com.tinyspeck.slackmacgap", in: "")
        XCTAssertEqual(added, "com.tinyspeck.slackmacgap=notify:30")
        // Changing the delay keeps the chosen action.
        let changed = IdleAppAutoQuitPolicy.rulesBySettingTimeout(3600, for: "com.tinyspeck.slackmacgap", in: added)
        XCTAssertEqual(changed, "com.tinyspeck.slackmacgap=notify:60")
        let parsed = IdleAppAutoQuitPolicy.parsePerAppRules(changed)
        XCTAssertEqual(parsed.timeouts["com.tinyspeck.slackmacgap"], 3600)
        // Clearing the delay leaves the action rule in place.
        let cleared = IdleAppAutoQuitPolicy.rulesBySettingTimeout(nil, for: "com.tinyspeck.slackmacgap", in: changed)
        XCTAssertEqual(cleared, "com.tinyspeck.slackmacgap=notify")
        XCTAssertEqual(IdleAppAutoQuitPolicy.perAppTimeoutMinuteOptions, [5, 15, 30, 60])
    }
}

/// 24c/53d/53i: the app-rules table Settings draws is a view of the three stored lists, never a fourth
/// store — what the page shows is what the key tap and the window observer read.
final class QuitAppRulesTests: XCTestCase {
    func testThreeListsBecomeOneSortedTable() {
        let rules = QuitAppRules.parse(
            skipHold: "com.apple.TextEdit, com.apple.Preview",
            ownQuitKey: "com.apple.ScreenSharing",
            quitOnClose: "com.apple.Notes"
        )
        XCTAssertEqual(rules.rows.map(\.bundleID),
                       ["com.apple.Notes", "com.apple.Preview", "com.apple.ScreenSharing", "com.apple.TextEdit"])
        XCTAssertEqual(rules.row("com.apple.TextEdit")?.skipHold, true)
        XCTAssertEqual(rules.row("com.apple.ScreenSharing")?.ownQuitKey, true)
        XCTAssertEqual(rules.row("com.apple.Notes")?.quitOnClose, true)
    }

    func testListsSurviveTheRoundTrip() {
        let rules = QuitAppRules.parse(skipHold: "com.b.Two, com.a.One",
                                       ownQuitKey: "com.apple.ScreenSharing",
                                       quitOnClose: "com.apple.Notes")
        XCTAssertEqual(rules.skipHoldList, "com.a.One, com.b.Two")
        XCTAssertEqual(rules.ownQuitKeyList, "com.apple.ScreenSharing")
        XCTAssertEqual(rules.quitOnCloseList, "com.apple.Notes")
        let again = QuitAppRules.parse(skipHold: rules.skipHoldList, ownQuitKey: rules.ownQuitKeyList,
                                       quitOnClose: rules.quitOnCloseList)
        XCTAssertEqual(again, rules, "a write followed by a read must come back identical")
    }

    func testWhitespaceSeparatedListsStillParse() {
        let rules = QuitAppRules.parse(skipHold: "com.a.One  com.a.Two,com.a.Three", ownQuitKey: "", quitOnClose: "")
        XCTAssertEqual(rules.rows.count, 3, "every one of these keys has been space- or comma-separated since 24c")
    }

    func testAnOverlapReadsTheWayTheKeyTapResolvesIt() {
        // KeyGuardService checks pass-through before the deny list, so an app in both keeps its own ⌘Q.
        // Showing both switches on would describe a hold that never happens.
        let rules = QuitAppRules.parse(skipHold: "com.apple.Safari", ownQuitKey: "com.apple.Safari", quitOnClose: "")
        XCTAssertEqual(rules.row("com.apple.Safari")?.ownQuitKey, true)
        XCTAssertEqual(rules.row("com.apple.Safari")?.skipHold, false)
        XCTAssertEqual(rules.skipHoldList, "")
    }

    func testSwitchingOneQuitKeyColumnOnClearsTheOther() {
        var rules = QuitAppRules.parse(skipHold: "com.apple.Safari", ownQuitKey: "", quitOnClose: "")
        rules.set(.ownQuitKey, for: "com.apple.Safari", to: true)
        XCTAssertEqual(rules.row("com.apple.Safari")?.skipHold, false)
        XCTAssertEqual(rules.ownQuitKeyList, "com.apple.Safari")
        rules.set(.skipHold, for: "com.apple.Safari", to: true)
        XCTAssertEqual(rules.row("com.apple.Safari")?.ownQuitKey, false)
        XCTAssertEqual(rules.ownQuitKeyList, "")
    }

    func testTurningTheLastColumnOffDropsTheRow() {
        var rules = QuitAppRules()
        rules.set(.quitOnClose, for: "com.apple.TextEdit", to: true)
        XCTAssertEqual(rules.rows.count, 1, "a column switched on adds the app")
        rules.set(.quitOnClose, for: "com.apple.TextEdit", to: false)
        XCTAssertTrue(rules.rows.isEmpty, "a row with every column off would name an app that does nothing")
        XCTAssertEqual(rules.quitOnCloseList, "")
    }

    func testProtectedAppsNeverEnterTheQuitOnCloseList() {
        XCTAssertFalse(QuitOnLastWindowPolicy.allowsQuitOnClose("com.apple.finder"))
        XCTAssertTrue(QuitOnLastWindowPolicy.allowsQuitOnClose("com.apple.TextEdit"))

        let rules = QuitAppRules.parse(skipHold: "", ownQuitKey: "",
                                       quitOnClose: "com.apple.finder, com.katikati.app, com.apple.TextEdit")
        XCTAssertNil(rules.row("com.apple.finder"), "the policy ignores it, so the table must not claim it quits")
        XCTAssertNil(rules.row("com.katikati.app"))
        XCTAssertEqual(rules.quitOnCloseList, "com.apple.TextEdit")

        var edited = QuitAppRules()
        edited.set(.quitOnClose, for: "com.apple.finder", to: true)
        XCTAssertNil(edited.row("com.apple.finder"), "a protected app cannot be switched into that column")
    }

    func testProtectedAppsCanStillUseTheQuitKeyColumns() {
        var rules = QuitAppRules.parse(skipHold: "com.apple.finder", ownQuitKey: "", quitOnClose: "")
        XCTAssertEqual(rules.row("com.apple.finder")?.skipHold, true)
        rules.set(.ownQuitKey, for: "com.apple.finder", to: true)
        XCTAssertEqual(rules.row("com.apple.finder")?.skipHold, false)
        XCTAssertEqual(rules.ownQuitKeyList, "com.apple.finder")
    }

    func testBundleIDPlausibility() {
        XCTAssertTrue(QuitAppRules.isPlausibleBundleID("com.apple.Safari"))
        XCTAssertTrue(QuitAppRules.isPlausibleBundleID("  org.mozilla.firefox "))
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID(""))
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID("Safari"), "an app name is not a bundle ID")
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID("com.apple Saf ara"))
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID("/Applications/Safari.app"))
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID(".com.apple.Safari"))
        XCTAssertFalse(QuitAppRules.isPlausibleBundleID("com.apple.Safari."))
    }

    func testBlankIDsAreIgnored() {
        var rules = QuitAppRules()
        rules.set(.skipHold, for: "   ", to: true)
        XCTAssertTrue(rules.rows.isEmpty)
        rules.remove("com.apple.Safari")
        XCTAssertTrue(rules.rows.isEmpty, "removing an app that is not there is a no-op")
    }

    func testAXMessagingPolicyHasBoundedTimeoutAndAppliesToElement() {
        XCTAssertEqual(AXMessagingPolicy.defaultTimeoutSeconds, 0.15, accuracy: 1e-6)
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        XCTAssertTrue(AXMessagingPolicy.applyTimeout(app) === app)
    }
}

// MARK: - SN-1: snApp catalog and shake gate

extension WindowSnapTests {
    func testSnapCatalogLeadsWithVerticalHalves() {
        let first = SnapLayoutCatalog.presets.first
        XCTAssertEqual(first?.id, "halves")
        XCTAssertEqual(first?.zones, [.leftHalf, .rightHalf], "the pointer arrives from an edge")
        let everyZone = SnapLayoutCatalog.presets.flatMap(\.zones)
        XCTAssertTrue(everyZone.contains(.topHalf), "AT-7 added the vertical pair")
        XCTAssertTrue(everyZone.contains(.bottomHalf))
        XCTAssertEqual(SnapLayoutCatalog.presets.count, 11, "eleven cards, three rows of four")
    }

    func testSnapCatalogCoversPickerZonesWithoutRepeatingOne() {
        let everyZone = SnapLayoutCatalog.presets.flatMap(\.zones)
        XCTAssertEqual(Set(everyZone).count, everyZone.count, "a zone on two cards is a mis-click waiting")
        XCTAssertEqual(Set(everyZone), [.leftHalf, .rightHalf, .topLeft, .topRight, .bottomLeft, .bottomRight,
                                        .leftThird, .centerThird, .rightThird,
                                        .leftTwoThirds, .rightTwoThirds, .maximize,
                                        .topThird, .middleThird, .bottomThird,
                                        .topTwoThirds, .bottomTwoThirds,
                                        .topHalf, .bottomHalf, .center, .focus,
                                        .topLeftThird, .topCenter, .topRightThird,
                                        .middleLeft, .middleCenter, .middleRight,
                                        .bottomLeftThird, .bottomCenter, .bottomRightThird])
        XCTAssertEqual(everyZone.count, 30)
    }

    func testSnapCatalogSchematicStaysInsideTheCard() {
        for preset in SnapLayoutCatalog.presets {
            XCTAssertFalse(preset.areas.isEmpty, preset.id)
            for area in preset.areas {
                XCTAssertGreaterThan(area.unit.width, 0, preset.id)
                XCTAssertGreaterThan(area.unit.height, 0, preset.id)
                XCTAssertGreaterThanOrEqual(area.unit.minX, 0, preset.id)
                XCTAssertGreaterThanOrEqual(area.unit.minY, 0, preset.id)
                XCTAssertLessThanOrEqual(area.unit.maxX, 1.000001, preset.id)
                XCTAssertLessThanOrEqual(area.unit.maxY, 1.000001, preset.id)
            }
        }
    }

    func testSnapCatalogHitTestsTheShapeUnderThePointer() {
        for preset in SnapLayoutCatalog.presets {
            for area in preset.areas {
                let center = CGPoint(x: area.unit.midX, y: area.unit.midY)
                XCTAssertEqual(SnapLayoutCatalog.area(at: center, in: preset)?.zone, area.zone, preset.id)
            }
            XCTAssertNil(SnapLayoutCatalog.area(at: CGPoint(x: -0.1, y: 0.5), in: preset), preset.id)
            XCTAssertNil(SnapLayoutCatalog.area(at: CGPoint(x: 0.5, y: 1.1), in: preset), preset.id)
        }
    }

    func testSnapCatalogTwoThirdsCardDrawsTheBandsItApplies() throws {
        let card = try XCTUnwrap(SnapLayoutCatalog.preset(id: "twoThirds"))
        XCTAssertEqual(card.zones, [.leftTwoThirds, .rightTwoThirds])
        XCTAssertEqual(card.areas.map(\.unit), [CGRect(x: 0, y: 0.5, width: 1, height: 0.5),
                                               CGRect(x: 0, y: 0, width: 1, height: 0.5)],
                       "each stacked track is a whole row you can click")
        XCTAssertEqual(card.areas.map(\.displayUnit),
                       [CGRect(x: 0, y: 0.5, width: 2.0 / 3.0, height: 0.5),
                        CGRect(x: 1.0 / 3.0, y: 0, width: 2.0 / 3.0, height: 0.5)],
                       "the drawing is the ⅔ frame each track applies, mirrored")
        XCTAssertEqual(card.areas.map(\.showsTrack), [true, true])
        XCTAssertNil(SnapLayoutCatalog.preset(id: "no-such-card"))
    }

    func testSnapCatalogVerticalThirdsAndTwoThirdsCards() throws {
        let thirds = try XCTUnwrap(SnapLayoutCatalog.preset(id: "verticalThirds"))
        XCTAssertEqual(thirds.zones, [.topThird, .middleThird, .bottomThird])
        XCTAssertEqual(thirds.areas.map(\.unit), [
            CGRect(x: 0, y: 2.0 / 3.0, width: 1, height: 1.0 / 3.0),
            CGRect(x: 0, y: 1.0 / 3.0, width: 1, height: 1.0 / 3.0),
            CGRect(x: 0, y: 0, width: 1, height: 1.0 / 3.0),
        ])
        XCTAssertFalse(SnapLayoutCatalog.titleKey(for: thirds).isEmpty)

        let twoThirds = try XCTUnwrap(SnapLayoutCatalog.preset(id: "verticalTwoThirds"))
        XCTAssertEqual(twoThirds.zones, [.topTwoThirds, .bottomTwoThirds])
        XCTAssertEqual(twoThirds.areas.map(\.unit), [
            CGRect(x: 0, y: 0, width: 0.5, height: 1),
            CGRect(x: 0.5, y: 0, width: 0.5, height: 1),
        ])
        XCTAssertEqual(twoThirds.areas.map(\.displayUnit), [
            CGRect(x: 0, y: 1.0 / 3.0, width: 0.5, height: 2.0 / 3.0),
            CGRect(x: 0.5, y: 0, width: 0.5, height: 2.0 / 3.0),
        ])
        XCTAssertEqual(twoThirds.areas.map(\.showsTrack), [true, true])
        XCTAssertFalse(SnapLayoutCatalog.titleKey(for: twoThirds).isEmpty)
    }

    func testSnapCatalogGridCardCoversTheNineEqualCells() throws {
        let card = try XCTUnwrap(SnapLayoutCatalog.preset(id: "grid3x3"))
        XCTAssertEqual(card.zones.count, 9)
        XCTAssertEqual(card.areas.map(\.unit), [
            CGRect(x: 0, y: 2.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 1.0 / 3.0, y: 2.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 2.0 / 3.0, y: 2.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 0, y: 1.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 1.0 / 3.0, y: 1.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 2.0 / 3.0, y: 1.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 0, y: 0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 1.0 / 3.0, y: 0, width: 1.0 / 3.0, height: 1.0 / 3.0),
            CGRect(x: 2.0 / 3.0, y: 0, width: 1.0 / 3.0, height: 1.0 / 3.0),
        ])
    }

    private func feedGate(_ gate: inout SnapShakeGate, _ xs: [Double],
                          start: TimeInterval = 0, step: TimeInterval = 0.05) -> Int {
        var opens = 0
        for (i, x) in xs.enumerated() where gate.add(x: x, at: start + Double(i) * step) { opens += 1 }
        return opens
    }

    func testSnapShakeGateFiresOncePerPress() {
        var gate = SnapShakeGate()
        gate.beginPress(1)
        XCTAssertEqual(feedGate(&gate, [0, 50, 0, 50, 0, 50, 0]), 1)
        XCTAssertEqual(feedGate(&gate, [100, 50, 100, 50, 100, 50, 100], start: 0.4), 0,
                       "one picker per press, however long the drag lasts")
        gate.endPress()
    }

    func testSnapShakeGateIgnoresSamplesOutsideAPress() {
        var gate = SnapShakeGate()
        XCTAssertEqual(feedGate(&gate, [0, 50, 0, 50, 0, 50, 0]), 0, "a hover is not a drag")
    }

    func testSnapShakeGateIgnoresAStraightDrag() {
        var gate = SnapShakeGate()
        gate.beginPress(7)
        XCTAssertEqual(feedGate(&gate, Array(stride(from: 0.0, to: 600, by: 20))), 0)
        gate.endPress()
    }

    func testSnapShakeGateKeepsTheDetectorCooldownAcrossPresses() {
        var gate = SnapShakeGate()
        gate.beginPress(1)
        XCTAssertEqual(feedGate(&gate, [0, 50, 0, 50, 0, 50, 0]), 1)
        gate.endPress()
        gate.beginPress(2)
        XCTAssertEqual(feedGate(&gate, [0, 50, 0, 50, 0, 50, 0], start: 0.4), 0, "inside the cooldown")
        gate.endPress()
        gate.beginPress(3)
        XCTAssertEqual(feedGate(&gate, [0, 50, 0, 50, 0, 50, 0], start: 3), 1, "after the cooldown")
        gate.endPress()
    }

}

// MARK: - AT-7: picker placement, density and the expanded catalog

final class SnapPickerGeometryTests: XCTestCase {
    private let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1050)
    private let panelSize = CGSize(width: 420, height: 190)

    private func frame(_ placement: SnapPanelPlacement, pointer: CGPoint = CGPoint(x: 1700, y: 80),
                       notch: CGFloat = 0, menu: CGFloat = 30, anchor: CGRect? = nil) -> CGRect {
        SnapPanelGeometry.frame(placement: placement, panelSize: panelSize, pointer: pointer,
                                screenFrame: screenFrame, visibleFrame: visibleFrame, anchor: anchor,
                                notchInset: notch, menuBarHeight: menu)
    }

    func testScreenCentreIsCentredOnTheVisibleFrame() {
        let f = frame(.screenCentre)
        XCTAssertEqual(f.midX, visibleFrame.midX, accuracy: 1)
        XCTAssertEqual(f.midY, visibleFrame.midY, accuracy: 1)
        XCTAssertEqual(f.size, panelSize)
    }

    func testBelowNotchAndBelowMenuBarHangFromTheTopEdge() {
        let notch = frame(.belowNotch, notch: 42, menu: 38)
        XCTAssertEqual(notch.maxY, screenFrame.maxY - 42 - 8)
        XCTAssertEqual(notch.midX, screenFrame.midX)

        let menu = frame(.belowMenuBar, notch: 42, menu: 38)
        XCTAssertEqual(menu.maxY, screenFrame.maxY - 38 - 8)
        XCTAssertEqual(frame(.belowNotch, notch: 37.5, menu: 38), menu)
    }

    func testFullScreenOverlayFillsTheVisibleFrameWithAComfortableInset() {
        let f = frame(.fullScreen)
        XCTAssertEqual(f, visibleFrame.insetBy(dx: 24, dy: 24))
    }

    func testFollowPointerNeverLeavesTheVisibleFrame() {
        for pointer in [CGPoint(x: 0, y: 0), CGPoint(x: 1920, y: 1080), CGPoint(x: 960, y: 540)] {
            let f = frame(.followPointer, pointer: pointer)
            XCTAssertTrue(visibleFrame.insetBy(dx: 8, dy: 8).contains(f), "\(pointer) put the panel at \(f)")
        }
    }

    func testDensityChangesCardSizeButNotTheColumnCount() {
        XCTAssertEqual(SnapGridDensity.compact.cardSize, CGSize(width: 104, height: 62))
        XCTAssertEqual(SnapGridDensity.regular.cardSize, CGSize(width: 128, height: 72))
        XCTAssertEqual(SnapGridDensity.large.cardSize, CGSize(width: 144, height: 88))
        XCTAssertEqual(Set(SnapGridDensity.allCases.map(\.columns)), [4])
        XCTAssertLessThan(SnapGridDensity.compact.spacing, SnapGridDensity.large.spacing)
    }

    /// The bug behind the cramped cards: content was 11 pt taller than the card at every density,
    /// so the caption and the shortcut digit drew outside the card's own background.
    func testCardContentFitsExactlyAtEveryDensity() {
        for density in SnapGridDensity.allCases {
            XCTAssertEqual(density.cardPadding * 2 + density.previewSize.height
                           + density.captionGap + density.captionHeight,
                           density.cardSize.height, "\(density) overflows its card")
            XCTAssertEqual(density.previewSize.width,
                           density.cardSize.width - density.cardPadding * 2)
            XCTAssertGreaterThan(density.previewSize.height, 0)
            XCTAssertGreaterThan(density.previewSize.width, density.previewSize.height,
                                 "the stage reads as a screen, not a square")
        }
    }

    /// The compact card clipped "Comfortable", "Two Thirds" and "Full Screen" because the keycap
    /// badge ate 18 of the 68 pt caption row. Every title must fit the measure the card gives it at
    /// every density, so this measures the real font instead of trusting the layout.
    func testEveryCatalogTitleFitsItsCaptionMeasure() {
        for density in SnapGridDensity.allCases {
            for preset in SnapLayoutCatalog.presets {
                let title = SnapLayoutCatalog.titleKey(for: preset)
                let width = (title as NSString).size(withAttributes: [
                    .font: NSFont.systemFont(ofSize: density.captionFontSize, weight: .medium),
                    .kern: density.captionTracking
                ]).width
                XCTAssertLessThanOrEqual(width, density.captionLabelWidth,
                                         "\"\(title)\" needs \(width) pt at \(density) but the caption gives it \(density.captionLabelWidth)")
            }
        }
    }

    func testCaptionRowFillsTheCardAndCompactDropsTheBadge() {
        for density in SnapGridDensity.allCases {
            XCTAssertEqual(density.captionLabelWidth + density.captionNumberGap + density.captionNumberWidth,
                           density.previewSize.width, accuracy: 0.0001)
            XCTAssertEqual(density.captionShowsKeycapBadge, density != .compact)
            XCTAssertGreaterThan(density.captionFontSize, 8, "\(density) caption must stay legible")
            XCTAssertLessThanOrEqual(density.captionNumberWidth, density.captionHeight * 2)
        }
    }

    func testPanelSizeIsTheGridPlusHeaderAndPadding() {
        for density in SnapGridDensity.allCases {
            let grid = density.gridSize(cardCount: 8)
            XCTAssertEqual(grid.width, 4 * density.cardSize.width + 3 * density.spacing)
            XCTAssertEqual(grid.height, 2 * density.cardSize.height + density.spacing)
            // The production catalog fills three rows, one more row and gutter than eight cards.
            let cardCount = SnapLayoutCatalog.presets.count
            let tall = density.gridSize(cardCount: cardCount)
            XCTAssertEqual(tall.height, 3 * density.cardSize.height + 2 * density.spacing)
            XCTAssertEqual(tall.width, grid.width)
            let panel = density.panelSize(cardCount: cardCount)
            XCTAssertEqual(panel.width, tall.width + density.padding * 2)
            XCTAssertEqual(panel.height, tall.height + density.padding * 2
                           + SnapPanelHeader.height + SnapPanelHeader.gap)
        }
    }

    func testStageRectsTileWithUniformGuttersAndStayInside() {
        let size = CGSize(width: 86, height: 41)
        let inset = SnapPanelHeader.shapeInset
        let left = SnapStageRect.shapeRect(unit: SnapPosition.leftHalf.unit, in: size, inset: inset)
        let right = SnapStageRect.shapeRect(unit: SnapPosition.rightHalf.unit, in: size, inset: inset)
        XCTAssertEqual(right.minX - left.maxX, inset * 2, accuracy: 0.0001)
        XCTAssertEqual(left.minX, inset, accuracy: 0.0001)
        XCTAssertEqual(right.maxX, size.width - inset, accuracy: 0.0001)
        for zone in SnapPosition.allCases {
            let rect = SnapStageRect.shapeRect(unit: zone.unit, in: size, inset: inset)
            XCTAssertGreaterThanOrEqual(rect.width, 2, "\(zone)")
            XCTAssertGreaterThanOrEqual(rect.height, 2, "\(zone)")
            XCTAssertGreaterThanOrEqual(rect.minX, 0, "\(zone)")
            XCTAssertGreaterThanOrEqual(rect.minY, 0, "\(zone)")
            XCTAssertLessThanOrEqual(rect.maxX, size.width + 0.0001, "\(zone)")
            XCTAssertLessThanOrEqual(rect.maxY, size.height + 0.0001, "\(zone)")
        }
    }

    func testCatalogHasUniqueLabelledCards() {
        XCTAssertEqual(Set(SnapLayoutCatalog.presets.map(\.id)).count, SnapLayoutCatalog.presets.count)
        XCTAssertEqual(SnapLayoutCatalog.presets.first?.id, "halves")
        XCTAssertEqual(SnapLayoutCatalog.presets[9].id, "maximize")
        for preset in SnapLayoutCatalog.presets {
            XCTAssertFalse(SnapLayoutCatalog.titleKey(for: preset).isEmpty)
        }
    }

    func testFocusIsNarrowerThanComfortableAndCentred() {
        let focus = SnapPosition.focus.unit
        let comfortable = SnapPosition.center.unit
        XCTAssertLessThan(focus.width, comfortable.width)
        XCTAssertEqual(focus.midX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(focus.midY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(SnapSizePreset.focus.position, .focus)
        XCTAssertEqual(SnapSizePreset.full.position, .maximize)
    }
}

/// The green button as a maximize toggle: fills the work area (menu bar to Dock) instead of moving
/// the window to its own Space, and puts it back on the next click.
final class GreenButtonZoomTests: XCTestCase {
    func testPlainClickOnTheGreenButtonZooms() {
        XCTAssertTrue(GreenButtonZoom.isZoomClick(subrole: "AXFullScreenButton", isNativeFullscreen: false, modifiers: []))
    }

    func testOtherClicksKeepTheirOwnBehaviour() {
        XCTAssertFalse(GreenButtonZoom.isZoomClick(subrole: "AXCloseButton", isNativeFullscreen: false, modifiers: []))
        XCTAssertFalse(GreenButtonZoom.isZoomClick(subrole: nil, isNativeFullscreen: false, modifiers: []))
    }

    func testOptionClickAndFullscreenWindowsPassThrough() {
        // Option-click is the way back to real full screen; a window already in full screen still exits.
        XCTAssertFalse(GreenButtonZoom.isZoomClick(subrole: "AXFullScreenButton", isNativeFullscreen: false, modifiers: [.maskAlternate]))
        XCTAssertFalse(GreenButtonZoom.isZoomClick(subrole: "AXFullScreenButton", isNativeFullscreen: true, modifiers: []))
    }

    func testFilledIsAFrameMatchNotACoverageGuess() {
        let area = CGRect(x: 0, y: 38, width: 1710, height: 1026)
        // Terminals round to their cell grid, so a filled window need not match the area exactly.
        XCTAssertTrue(GreenButtonZoom.isFilled(CGRect(x: 0, y: 38, width: 1710, height: 1024), in: area))
        XCTAssertTrue(GreenButtonZoom.isFilled(area, in: area))
        // A big window that merely covers 96% of the area is not filled: clicking it must still fill.
        // (Terminal measured 56,46 1654x1009 against 0,38 1710x1026 — shrink-on-first-click bug.)
        XCTAssertFalse(GreenButtonZoom.isFilled(CGRect(x: 56, y: 46, width: 1654, height: 1009), in: area))
        XCTAssertFalse(GreenButtonZoom.isFilled(CGRect(x: 0, y: 38, width: 700, height: 1026), in: area))
        XCTAssertFalse(GreenButtonZoom.isFilled(CGRect(x: 3000, y: 3000, width: 100, height: 100), in: area))
        XCTAssertFalse(GreenButtonZoom.isFilled(.zero, in: .zero))
    }

    func testFallbackRestoreIsCentredAtAFractionOfTheWorkArea() {
        let area = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let frame = GreenButtonZoom.fallbackRestore(in: area)
        XCTAssertEqual(frame.width, 650)
        XCTAssertEqual(frame.height, 520)
        XCTAssertEqual(frame.midX, area.midX)
        XCTAssertEqual(frame.midY, area.midY)
    }
}

/// A green click toggles on remembered frames, never on geometry: the work area grows when an
/// auto-hiding Dock slides away under a filled window.
final class GreenButtonZoomActionTests: XCTestCase {
    private let area = CGRect(x: 0, y: 38, width: 1710, height: 1026)
    private let saved = CGRect(x: 288, y: 130, width: 1191, height: 841)

    func testFirstClickOnASmallWindowFills() {
        XCTAssertEqual(GreenButtonZoom.action(frame: saved, area: area, saved: nil), .fill)
    }

    func testRememberedFrameRestoresEvenWhenGeometrySaysNotFilled() {
        // The Dock hid, so the work area is now 1074 tall and this 1024-tall window reads as unfilled.
        let grown = CGRect(x: 0, y: 38, width: 1710, height: 1074)
        XCTAssertEqual(GreenButtonZoom.action(frame: CGRect(x: 0, y: 38, width: 1710, height: 1024), area: grown, saved: saved), .restore(saved))
    }

    func testAlreadyFilledWithoutMemoryShrinks() {
        XCTAssertEqual(GreenButtonZoom.action(frame: area, area: area, saved: nil), .shrink)
    }
}


final class GreenButtonInputSafetyTests: XCTestCase {
    private let button = CGRect(x: 10, y: 20, width: 14, height: 14)

    func testAFreshPressOnTheButtonIsOurs() {
        XCTAssertTrue(GreenButtonZoom.isGreenPress(CGPoint(x: 17, y: 27), buttonFrame: button, flags: []))
        // The resolved frame is never stale, so there is no age gate to miss (the cached-snapshot bug).
        XCTAssertTrue(GreenButtonZoom.isGreenPress(CGPoint(x: 10, y: 20), buttonFrame: button, flags: []))
    }

    func testTheToleranceIsEightPointsAroundTheButton() {
        XCTAssertTrue(GreenButtonZoom.isGreenPress(CGPoint(x: 3, y: 27), buttonFrame: button, flags: []))
        XCTAssertTrue(GreenButtonZoom.isGreenPress(CGPoint(x: 31, y: 27), buttonFrame: button, flags: []))
        XCTAssertFalse(GreenButtonZoom.isGreenPress(CGPoint(x: 1, y: 27), buttonFrame: button, flags: []))
        XCTAssertFalse(GreenButtonZoom.isGreenPress(CGPoint(x: 33, y: 27), buttonFrame: button, flags: []))
    }

    func testEveryUserModifierPassesThePressThrough() {
        for flag in [CGEventFlags.maskAlternate, .maskCommand, .maskControl, .maskShift] {
            XCTAssertFalse(GreenButtonZoom.isGreenPress(CGPoint(x: 17, y: 27), buttonFrame: button, flags: flag))
            // The tap asks this before it swallows anything: a modifier press must reach macOS, not
            // disappear (an ⌥-click that did nothing was the live bug this pins down).
            XCTAssertTrue(GreenButtonZoom.isModifierPress(flag))
        }
        XCTAssertFalse(GreenButtonZoom.isModifierPress([]))
        XCTAssertFalse(GreenButtonZoom.isModifierPress([.maskAlphaShift, .maskSecondaryFn]))
        // Caps Lock and Fn are not user modifiers here: the press is still a plain green click.
        XCTAssertTrue(GreenButtonZoom.isGreenPress(CGPoint(x: 17, y: 27), buttonFrame: button, flags: [.maskAlphaShift, .maskSecondaryFn]))
    }

    func testAnEmptyButtonFrameNeverMatches() {
        XCTAssertFalse(GreenButtonZoom.isGreenPress(.zero, buttonFrame: .zero, flags: []))
    }
}

/// The tap's toggle: the applied maximized frame leads, so revealing the Dock or the Stage Manager
/// strip between two clicks cannot turn a restore into a second fill.
final class GreenButtonToggleTests: XCTestCase {
    private let area = CGRect(x: 0, y: 38, width: 1710, height: 1026)
    private let original = CGRect(x: 100, y: 200, width: 800, height: 600)

    func testASmallWindowFills() {
        XCTAssertEqual(GreenButtonZoom.toggle(current: original, area: area, original: nil, maximized: nil), .fill)
    }

    func testTheAppliedMaximizedFrameRestoresEvenWhenTheWorkAreaGrew() {
        let applied = CGRect(x: 0, y: 38, width: 1710, height: 1024)
        let grown = CGRect(x: 0, y: 0, width: 1710, height: 1074)
        XCTAssertEqual(GreenButtonZoom.toggle(current: applied, area: grown,
                                              original: original, maximized: applied), .restore(original))
    }

    func testAFilledWindowWithMemoryRestores() {
        XCTAssertEqual(GreenButtonZoom.toggle(current: area, area: area,
                                              original: original, maximized: nil), .restore(original))
    }

    func testResizingAfterAFillFillsAgain() {
        let maximized = CGRect(x: 0, y: 38, width: 1710, height: 1024)
        XCTAssertEqual(GreenButtonZoom.toggle(current: original, area: area,
                                              original: CGRect(x: 10, y: 10, width: 400, height: 300),
                                              maximized: maximized), .fill)
    }

    func testAnAlreadyFilledWindowWithoutMemoryShrinks() {
        XCTAssertEqual(GreenButtonZoom.toggle(current: area, area: area, original: nil, maximized: nil), .shrink)
    }
}

/// The cheap half of the press: one window-list scan, no Accessibility call unless the press landed
/// in the traffic-light band of the window under the pointer.
final class GreenButtonHitTestTests: XCTestCase {
    private func window(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
                        pid: Int32 = 1234, layer: Int = 0, alpha: Double = 1,
                        number: UInt32 = 7) -> [String: Any] {
        [
            kCGWindowBounds as String: ["X": x, "Y": y, "Width": width, "Height": height],
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowNumber as String: NSNumber(value: number),
        ]
    }

    func testTheZoomAreaIsMeasuredFromTheTopLeft() {
        let bounds = CGRect(x: 100, y: 50, width: 900, height: 700)
        // The green button of a standard title bar, about 60 pt in and 20 pt down.
        XCTAssertTrue(GreenButtonHitTest.isInZoomArea(CGPoint(x: 160, y: 70), windowBounds: bounds))
        XCTAssertTrue(GreenButtonHitTest.isInZoomArea(CGPoint(x: 142, y: 44), windowBounds: bounds))
        XCTAssertTrue(GreenButtonHitTest.isInZoomArea(CGPoint(x: 204, y: 96), windowBounds: bounds))
        // The close button, the minimise button and the title bar body are not ours.
        XCTAssertFalse(GreenButtonHitTest.isInZoomArea(CGPoint(x: 120, y: 70), windowBounds: bounds))
        XCTAssertFalse(GreenButtonHitTest.isInZoomArea(CGPoint(x: 300, y: 70), windowBounds: bounds))
        XCTAssertFalse(GreenButtonHitTest.isInZoomArea(CGPoint(x: 160, y: 300), windowBounds: bounds))
        XCTAssertFalse(GreenButtonHitTest.isInZoomArea(CGPoint(x: 160, y: 70), windowBounds: .zero))
    }

    func testTheFrontWindowIsTheOneUnderThePoint() {
        let windows = [
            window(x: 0, y: 0, width: 300, height: 200, number: 1),
            window(x: 0, y: 0, width: 900, height: 700, pid: 99, number: 2),
        ]
        let front = GreenButtonHitTest.frontWindow(at: CGPoint(x: 500, y: 400), in: windows, ownPID: 1)
        XCTAssertEqual(front?.pid, 99)
        XCTAssertEqual(front?.windowID, 2)
    }

    func testOurOwnWindowsInvisibleWindowsAndOverlaysAreSkipped() {
        let own = window(x: 0, y: 0, width: 900, height: 700, pid: 42)
        let invisible = window(x: 0, y: 0, width: 900, height: 700, alpha: 0)
        let overlay = window(x: 0, y: 0, width: 900, height: 700, layer: 25)
        let real = window(x: 0, y: 0, width: 900, height: 700, pid: 99)
        let front = GreenButtonHitTest.frontWindow(at: CGPoint(x: 400, y: 300),
                                                   in: [own, invisible, overlay, real], ownPID: 42)
        XCTAssertEqual(front?.pid, 99)
    }

    func testTinyWindowsAndPointsOutsideEveryWindowAreNotCandidates() {
        let tiny = window(x: 0, y: 0, width: 60, height: 40)
        XCTAssertNil(GreenButtonHitTest.frontWindow(at: CGPoint(x: 10, y: 10), in: [tiny], ownPID: 1))
        let big = window(x: 0, y: 0, width: 900, height: 700)
        XCTAssertNil(GreenButtonHitTest.frontWindow(at: CGPoint(x: 1200, y: 900), in: [big], ownPID: 1))
    }
}

/// The per-app pass-through list: games, emulators and players keep the native full screen.
final class GreenButtonExceptionTests: XCTestCase {
    func testSanitizingTrimsDeduplicatesAndKeepsOrder() {
        let sanitized = GreenButtonExceptions.sanitized([
            " com.valvesoftware.steam ", "", "   ", "com.apple.QuickTimePlayerX",
            "COM.VALVESOFTWARE.STEAM", "tv.plex.desktop",
        ])
        XCTAssertEqual(sanitized, ["com.valvesoftware.steam", "com.apple.QuickTimePlayerX", "tv.plex.desktop"])
    }

    func testSanitizingIsCapped() {
        let many = (0..<100).map { "com.example.app\($0)" }
        XCTAssertEqual(GreenButtonExceptions.sanitized(many).count, GreenButtonExceptions.maximumCount)
    }

    func testExclusionMatchesCaseInsensitivelyAndIgnoresEmptyInput() {
        let excluded = ["com.valvesoftware.steam"]
        XCTAssertTrue(GreenButtonExceptions.excludes(bundleIdentifier: "com.valvesoftware.steam", in: excluded))
        XCTAssertTrue(GreenButtonExceptions.excludes(bundleIdentifier: "COM.ValveSoftware.Steam", in: excluded))
        XCTAssertFalse(GreenButtonExceptions.excludes(bundleIdentifier: "com.apple.Safari", in: excluded))
        XCTAssertFalse(GreenButtonExceptions.excludes(bundleIdentifier: nil, in: excluded))
        XCTAssertFalse(GreenButtonExceptions.excludes(bundleIdentifier: "", in: excluded))
        XCTAssertFalse(GreenButtonExceptions.excludes(bundleIdentifier: "com.valvesoftware.steam", in: []))
    }

    func testStoredListIsSanitized() {
        let defaults = UserDefaults(suiteName: "green-button-exceptions-\(UUID().uuidString)")!
        defaults.set([" com.example.game ", "", "com.example.game"], forKey: GreenButtonExceptions.defaultsKey)
        XCTAssertEqual(GreenButtonExceptions.stored(defaults), ["com.example.game"])
        defaults.removePersistentDomain(forName: defaults.description)
    }
}

/// The Stage Manager strip sits inside `visibleFrame`, so maximize has to take its side away itself.
final class StageManagerReserveTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1710, height: 1110)
    private let visible = CGRect(x: 0, y: 0, width: 1710, height: 1074)

    func testDisabledToggleLeavesTheWorkAreaUntouched() {
        XCTAssertEqual(StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: false, stageManagerEnabled: true,
            autoHide: false, dockPosition: "bottom", stripFrames: [CGRect(x: 1626, y: 0, width: 84, height: 1074)]
        ), visible)
    }

    func testStageManagerOffOrAutoHiddenLeavesTheWorkAreaUntouched() {
        let strip = [CGRect(x: 1626, y: 0, width: 84, height: 1074)]
        XCTAssertEqual(StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: false,
            autoHide: false, dockPosition: "bottom", stripFrames: strip
        ), visible)
        XCTAssertEqual(StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: true, dockPosition: "bottom", stripFrames: strip
        ), visible)
        // An unset AutoHide key is not proof that the strip is pinned: it may still be hiding.
        XCTAssertEqual(StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: nil, dockPosition: "bottom", stripFrames: strip
        ), visible)
    }

    func testAMeasuredStripOnTheRightMovesTheTrailingEdge() {
        // The strip sits opposite the Dock, so a left Dock puts it on the right of the display.
        let frame = StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: false, dockPosition: "left", stripFrames: [CGRect(x: 1626, y: 0, width: 84, height: 1074)]
        )
        XCTAssertEqual(frame.maxX, 1618)
        XCTAssertEqual(frame.minX, visible.minX)
        XCTAssertEqual(frame.height, visible.height)
    }

    func testARightDockPutsTheStripOnTheLeft() {
        let frame = StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: false, dockPosition: "right", stripFrames: [CGRect(x: 0, y: 0, width: 84, height: 1074)]
        )
        XCTAssertEqual(frame.minX, 92)
        XCTAssertEqual(frame.maxX, visible.maxX)
    }

    func testAMissingStripFallsBackToSeventyFivePoints() {
        let right = StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: false, dockPosition: "left", stripFrames: []
        )
        XCTAssertEqual(right.maxX, screen.maxX - StageManagerReserve.fallbackStripWidth)

        let left = StageManagerReserve.adjustedFrame(
            visibleFrame: visible, screenFrame: screen, enabled: true, stageManagerEnabled: true,
            autoHide: false, dockPosition: "right", stripFrames: []
        )
        XCTAssertEqual(left.minX, screen.minX + StageManagerReserve.fallbackStripWidth)
    }

    func testTheReserveNeverEatsMoreThanEightPointsOfWidth() {
        let frame = StageManagerReserve.adjustedFrame(
            visibleFrame: CGRect(x: 0, y: 0, width: 90, height: 400), screenFrame: CGRect(x: 0, y: 0, width: 90, height: 400),
            enabled: true, stageManagerEnabled: true, autoHide: false, dockPosition: "left", stripFrames: []
        )
        XCTAssertEqual(frame.width, StageManagerReserve.minimumWidth)
    }

    func testOnlyANarrowSliverBesideTheExpectedEdgeIsAStrip() {
        // The real strip: narrow, on screen, flush with the right edge.
        XCTAssertTrue(StageManagerReserve.isReserveCandidate(
            CGRect(x: 1626, y: 0, width: 84, height: 1074), in: screen, onRight: true))
        // Too wide to be the strip (a drag proxy or desktop overlay).
        XCTAssertFalse(StageManagerReserve.isReserveCandidate(
            CGRect(x: 900, y: 0, width: 810, height: 1074), in: screen, onRight: true))
        // Flush with the other edge, while the strip is expected on the right.
        XCTAssertFalse(StageManagerReserve.isReserveCandidate(
            CGRect(x: 1626, y: 0, width: 84, height: 1074), in: screen, onRight: false))
        XCTAssertTrue(StageManagerReserve.isReserveCandidate(
            CGRect(x: 0, y: 0, width: 84, height: 1074), in: screen, onRight: false))
        // Off the screen.
        XCTAssertFalse(StageManagerReserve.isReserveCandidate(
            CGRect(x: 1710, y: 0, width: 84, height: 1074), in: screen, onRight: true))
        // Vertical debris.
        XCTAssertFalse(StageManagerReserve.isReserveCandidate(
            CGRect(x: 1626, y: 0, width: 84, height: 20), in: screen, onRight: true))
    }

    func testStripFramesComeOnlyFromVisibleWindowManagerWindows() {
        let bounds: [String: Any] = ["X": 1626, "Y": 36, "Width": 84, "Height": 1074]
        let windows: [[String: Any]] = [
            [kCGWindowOwnerName as String: "WindowManager", kCGWindowAlpha as String: 1,
             kCGWindowBounds as String: bounds],
            [kCGWindowOwnerName as String: "WindowManager", kCGWindowAlpha as String: 0,
             kCGWindowBounds as String: bounds],
            [kCGWindowOwnerName as String: "Dock", kCGWindowAlpha as String: 1,
             kCGWindowBounds as String: bounds],
        ]
        let frames = StageManagerReserve.stripFrames(from: windows, screenTop: 1110)
        XCTAssertEqual(frames, [CGRect(x: 1626, y: 0, width: 84, height: 1074)])
    }
}
