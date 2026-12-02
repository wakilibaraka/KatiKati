import CoreGraphics
import XCTest
@testable import KatiKati

/// Phase 1.1 — the preset registry's identity, alias, capability and per-display contracts.
final class NotchPresetRegistryTests: XCTestCase {
    func testRegistryHasNoDuplicatesAndCoversEveryIdentity() {
        XCTAssertEqual(NotchPresetRegistry.duplicateIDs, [])
        XCTAssertEqual(NotchPresetRegistry.all.count, NotchPresetID.allCases.count)
        XCTAssertEqual(Set(NotchPresetRegistry.all.map(\.id)), Set(NotchPresetID.allCases))
    }

    func testShippedRawValuesAreTheStoredPreferenceValues() {
        XCTAssertEqual(NotchPresetID.full.storedValue, "boring")
        XCTAssertEqual(NotchPresetID.compact.storedValue, "classic")
        XCTAssertEqual(NotchPresetID.liquid.storedValue, "liquid")
        XCTAssertEqual(NotchPresetID.dynamicIsland.storedValue, "dynamicIsland")
        XCTAssertEqual(NotchPresetID.funNotch.storedValue, "funNotch")
        XCTAssertEqual(NotchPresetID.workspace.storedValue, "workspace")
        XCTAssertEqual(NotchPresetID.lintel.storedValue, "lintel")
        XCTAssertEqual(NotchPresetID.spacious.storedValue, "spacious")
    }

    func testSuperGlassAliasStillResolvesToDynamicIsland() {
        XCTAssertEqual(NotchPresetID(storedValue: "superGlass"), .dynamicIsland)
        XCTAssertEqual(NotchPresetID(storedValue: "dynamicIsland"), .dynamicIsland)
        XCTAssertEqual(NotchPresetID.legacyAliases["superGlass"], .dynamicIsland)
    }

    func testUnknownStoredValueDoesNotInventAPreset() {
        XCTAssertNil(NotchPresetID(storedValue: "mewNotch"))
        XCTAssertNil(NotchPresetID(storedValue: ""))
        XCTAssertNil(NotchPresetID(storedValue: "Workspace "))
    }

    func testShippedSkinsRoundTripThroughIdentity() {
        for descriptor in NotchPresetRegistry.available {
            guard let skin = descriptor.id.liveSkin else {
                return XCTFail("available preset \(descriptor.id) has no renderer")
            }
            XCTAssertEqual(NotchPresetID(skin), descriptor.id)
            XCTAssertEqual(NotchPresetRegistry.descriptor(forSkin: skin)?.id, descriptor.id)
        }
    }

    func testPlannedPresetsAreRegisteredButNotOffered() {
        for id in [NotchPresetID.workspace, .lintel, .spacious] {
            XCTAssertNotNil(NotchPresetRegistry.descriptor(for: id), "\(id) must stay registered")
            XCTAssertFalse(id.isAvailable, "\(id) has no renderer yet and must not be offered")
            XCTAssertNil(id.liveSkin)
        }
        XCTAssertEqual(NotchPresetRegistry.available.count, 5)
        XCTAssertEqual(NotchPresetRegistry.available.map(\.id),
                       [.full, .compact, .liquid, .dynamicIsland, .funNotch])
    }

    /// Pins the descriptor flags to the live skin flags so Phase 1.2 can route on capabilities without a
    /// behavior change: the two sources must agree for every shipped preset.
    func testCapabilitiesMatchTheCurrentSkinRouting() {
        for descriptor in NotchPresetRegistry.available {
            guard let skin = descriptor.id.liveSkin else { return XCTFail("missing skin") }
            let capabilities = descriptor.capabilities
            XCTAssertEqual(capabilities.drawsOwnShell, skin.usesFunNotchShell, "\(descriptor.id) shell")
            XCTAssertEqual(capabilities.usesIslandSurface, skin.usesIslandSurfaceEngine, "\(descriptor.id) surface")
            XCTAssertEqual(capabilities.opensToBentoSuite, skin.opensDirectlyToBentoSuite, "\(descriptor.id) bento")
            XCTAssertEqual(capabilities.usesMetalLiquidMorph, skin.usesMetalLiquidMorph, "\(descriptor.id) morph")
            XCTAssertEqual(capabilities.usesLiquidGlassBackdrop, skin.usesLiquidGlassBackdrop, "\(descriptor.id) glass")
        }
    }

    func testDescriptorGeometryUsesTheSkinGeometry() {
        XCTAssertEqual(NotchPresetRegistry.descriptor(for: .full)?.openSize, NotchGeometry.openSize(for: .boring))
        XCTAssertEqual(NotchPresetRegistry.descriptor(for: .funNotch)?.openSize,
                       NotchGeometry.openSize(for: .funNotch))
        XCTAssertEqual(NotchPresetRegistry.descriptor(for: .workspace)?.openSize,
                       NotchGeometry.funNotchOpenSize)
    }

    func testSearchOnlyReturnsOfferedPresets() {
        XCTAssertEqual(NotchPresetRegistry.search("liquid").map(\.id), [.liquid])
        XCTAssertEqual(NotchPresetRegistry.search("funnotch").map(\.id), [.funNotch])
        XCTAssertEqual(NotchPresetRegistry.search("nano").map(\.id), [])
        XCTAssertEqual(NotchPresetRegistry.search("   ").count, NotchPresetRegistry.available.count)
        // A planned preset is registered but carries no shipped copy.
        XCTAssertNil(NotchPresetRegistry.descriptor(for: .workspace)?.title)
    }

    func testPerDisplayOverridePrefersUUIDThenNameThenFallback() {
        let overrides = ["UUID-1": "funNotch", "LG UltraFine": "classic"]
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "LG UltraFine", displayUUID: "UUID-1",
                                                   fallback: .liquid, overrides: overrides), .funNotch)
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "LG UltraFine", displayUUID: "UUID-2",
                                                   fallback: .liquid, overrides: overrides), .compact)
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "Built-in", displayUUID: "UUID-3",
                                                   fallback: .full, overrides: overrides), .full)
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "LG UltraFine", displayUUID: "",
                                                   fallback: .full, overrides: overrides), .compact)
    }

    func testPerDisplayOverrideIgnoresUnknownAliasesAndUnrenderedPresets() {
        // A newer build may save a preset this build does not render; the panel must keep its fallback.
        let overrides = ["UUID-1": "spacious", "UUID-2": "mewNotch", "UUID-3": "superGlass"]
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "d", displayUUID: "UUID-1",
                                                   fallback: .liquid, overrides: overrides), .liquid)
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "d", displayUUID: "UUID-2",
                                                   fallback: .liquid, overrides: overrides), .liquid)
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "d", displayUUID: "UUID-3",
                                                   fallback: .liquid, overrides: overrides), .dynamicIsland)
    }

    func testEmptyOverridesKeepTheFallback() {
        XCTAssertEqual(NotchPresetRegistry.resolve(display: "Built-in", fallback: .funNotch, overrides: [:]), .funNotch)
    }

    // MARK: - 1.2 renderer routing

    /// The exact mapping the view switch used before plan 1.2. If capability routing ever diverges, this
    /// fails instead of letting a preset quietly change renderer.
    func testRenderRouteMatchesThePreMigrationSwitch() {
        let expected: [LiveIslandSkin: NotchPresetRenderRoute] = [
            .boring: .legacy,
            .classic: .legacy,
            .liquid: .liquidShell,
            .dynamicIsland: .islandSurface,
            .funNotch: .funNotchShell,
        ]
        for skin in LiveIslandSkin.allCases {
            XCTAssertEqual(skin.renderRoute, expected[skin], "\(skin.rawValue) changed renderer")
            XCTAssertEqual(NotchPresetRegistry.renderRoute(forSkin: skin), expected[skin], "\(skin.rawValue) registry")
        }
        for descriptor in NotchPresetRegistry.all {
            XCTAssertEqual(NotchPresetRegistry.renderRoute(for: descriptor.id),
                           descriptor.capabilities.renderRoute, "\(descriptor.id) descriptor")
        }
    }

    /// Every routing flag a call site reads through `LiveIslandSkin` must come from the descriptor, so live
    /// and preview cannot disagree about which renderer or layout a preset gets.
    func testSkinFlagsDelegateToDescriptorCapabilities() {
        for skin in LiveIslandSkin.allCases {
            guard let capabilities = NotchPresetRegistry.descriptor(forSkin: skin)?.capabilities else {
                return XCTFail("unregistered skin \(skin.rawValue)")
            }
            XCTAssertEqual(skin.usesFunNotchShell, capabilities.drawsOwnShell, "\(skin.rawValue) shell")
            XCTAssertEqual(skin.usesIslandSurfaceEngine, capabilities.usesIslandSurface, "\(skin.rawValue) surface")
            XCTAssertEqual(skin.opensDirectlyToBentoSuite, capabilities.opensToBentoSuite, "\(skin.rawValue) bento")
            XCTAssertEqual(skin.usesMetalLiquidMorph, capabilities.usesMetalLiquidMorph, "\(skin.rawValue) morph")
            XCTAssertEqual(skin.usesLiquidGlassBackdrop, capabilities.usesLiquidGlassBackdrop, "\(skin.rawValue) glass")
        }
    }

    func testPlannedPresetsRouteByDeclaredCapability() {
        // Workspace/Lintel/Spacious declare no shell, morph or island-surface capability yet, so they route
        // to the legacy body until their own renderers land — never to an unrelated shipped renderer.
        for id in [NotchPresetID.workspace, .lintel, .spacious] {
            XCTAssertEqual(NotchPresetRegistry.renderRoute(for: id), .legacy, "\(id)")
        }
    }

    func testRenderRoutePrecedenceIsStable() {
        XCTAssertEqual(NotchPresetCapabilities(drawsOwnShell: true, usesIslandSurface: true).renderRoute,
                       .funNotchShell)
        XCTAssertEqual(NotchPresetCapabilities(usesIslandSurface: true, usesMetalLiquidMorph: true).renderRoute,
                       .liquidShell)
        XCTAssertEqual(NotchPresetCapabilities(usesIslandSurface: true).renderRoute, .islandSurface)
        XCTAssertEqual(NotchPresetCapabilities().renderRoute, .legacy)
    }
}
