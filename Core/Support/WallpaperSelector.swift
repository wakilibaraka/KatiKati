import Foundation

/// The six sky families a wallpaper pack provides.
enum WallpaperSky: String, CaseIterable, Sendable {
    case clear, cloudy, rain, snow, storm, fog

    init(_ condition: WeatherCondition) {
        switch condition {
        case .clear: self = .clear
        case .partlyCloudy, .cloudy: self = .cloudy
        case .drizzle, .rain, .showers: self = .rain
        case .snow: self = .snow
        case .thunderstorm: self = .storm
        case .fog: self = .fog
        }
    }
}

// MARK: - DW-1 · environment mimicry (City · Countryside · Terrain)

/// What the user pinned. `auto` lets `TerrainMimicCatalog` pick from the weather location's own name and
/// latitude, so the wallpaper fits the place without another permission, network call or prompt.
enum WallpaperTerrain: String, CaseIterable, Codable, Sendable {
    case auto, city, countryside, terrain
    // DW-13 · the nature rotation. Each is a full painted scene (not a photo) that follows the clock,
    // the forecast and the moon; Auto distributes them across displays so every screen gets its own.
    case forest, river, mountain, hill, plain, grass, flower
}

/// A resolved scene. Terrain splits in two because "mountains" and "coast" are different pictures, and the
/// plan names both (`alpine`, `coast`); the pin stays the coarse three-way `WallpaperTerrain`.
enum WallpaperScene: String, CaseIterable, Sendable {
    case city, countryside, alpine, coast
    // DW-13 · nature scenes. The older four stay for stored settings and the Auto name/latitude rules.
    case forest, river, mountain, hill, plain, grass, flower
}

/// Everything a renderer needs for one frame: the sky, the light, the layered silhouettes and the three
/// hues the dock accent is sampled from. Pure and comparable, so the scene is unit-tested, not eyeballed.
struct WallpaperEnvironment: Equatable, Sendable {
    var scene: WallpaperScene
    var skyTop: SkyRGB
    var skyBottom: SkyRGB
    /// Sun/moon glow tint and how strong it is (0…1) — 0 when the sky is overcast.
    var glow: SkyRGB
    var glowStrength: Double
    /// Silhouette colours, farthest (lightest) to nearest (darkest) — 3 for the land scenes, 3 skyline bands
    /// for the city.
    var layers: [SkyRGB]
    /// Three hues the dock accent samples: sky top, horizon, nearest silhouette.
    var accent: [SkyRGB]
}

enum TerrainMimicCatalog {
    /// Words in a place name that make a scene the obvious pick. Lowercased, substring-matched: the feed
    /// gives a city name, not coordinates, and inventing a coastline detector would be a guess.
    static let cityWords = ["city", "downtown", "midtown", "uptown", "metropolis", "new york", "tokyo",
                            "london", "paris", "berlin", "madrid", "rome", "milan", "barcelona", "amsterdam",
                            "shanghai", "beijing", "shenzhen", "singapore", "dubai", "seoul", "sydney",
                            "chicago", "toronto", "boston", "miami", "los angeles", "san francisco"]
    static let coastWords = ["coast", "coastal", "beach", "bay", "harbour", "harbor", "port", "island",
                             "sea", "seaside", "shore", "marina", "lido", "riviera"]
    static let countrysideWords = ["farm", "field", "meadow", "valley", "village", "rural", "country",
                                   "hill", "hills", "pasture", "prairie", "vineyard", "ridge"]
    // DW-13 · a place name can now pick a nature scene, not only city/coast/countryside.
    static let forestWords = ["forest", "wood", "woods", "woodland", "pine", "timber", "jungle", "grove"]
    static let riverWords = ["river", "lake", "stream", "creek", "brook", "water", "falls", "rapids", "delta"]
    static let mountainWords = ["mountain", "mount", "peak", "alpine", "summit", "sierra", "andes", "himalaya"]
    static let hillWords = ["hill", "hills", "foothill", "knoll", "downs", "moor"]
    static let plainWords = ["plain", "plains", "prairie", "steppe", "tundra", "flatland", "savanna", "savannah"]
    static let grassWords = ["grass", "grassland", "meadow", "pasture", "green", "field"]
    static let flowerWords = ["flower", "flowers", "bloom", "blossom", "garden", "tulip", "lavender", "rose"]

    /// The scene to draw for a pin, the weather location's latitude and its name.
    static func resolve(_ terrain: WallpaperTerrain, latitude: Double? = nil, cityName: String = "") -> WallpaperScene {
        let name = cityName.lowercased()
        func names(_ words: [String]) -> Bool { words.contains { name.contains($0) } }
        switch terrain {
        case .city: return .city
        case .countryside: return .countryside
        case .terrain: return names(coastWords) ? .coast : .alpine
        case .forest: return .forest
        case .river: return .river
        case .mountain: return .mountain
        case .hill: return .hill
        case .plain: return .plain
        case .grass: return .grass
        case .flower: return .flower
        case .auto:
            if names(coastWords) { return .coast }
            if names(cityWords) { return .city }
            if names(forestWords) { return .forest }
            if names(riverWords) { return .river }
            if names(mountainWords) { return .mountain }
            if names(flowerWords) { return .flower }
            if names(plainWords) { return .plain }
            // DW-13 added grass; it must not swallow the DW-1 countryside rule: "Somerset Valley" is a
            // valley, and only a word that names grass itself resolves to the grass scene.
            if names(grassWords) { return .grass }
            if names(countrysideWords) { return .countryside }
            if names(hillWords) { return .hill }
            // No word to go on: high latitudes read as mountain country, everything else as countryside.
            if let latitude, abs(latitude) >= 45 { return .alpine }
            return .countryside
        }
    }

    /// The scene for one phase and sky. The sky comes from the same `SkyPalette` the pack paints with, so the
    /// wallpaper, the glass tint and the dock accent always agree; the layers are derived and darkened from it.
    static func environment(scene: WallpaperScene, phase: SolarPhase, sky: WallpaperSky) -> WallpaperEnvironment {
        let stops = SkyPalette.stops(phase: phase, sky: sky)
        let dark = phase == .night || phase == .dusk
        let glow = dark ? SkyRGB(r: 0.82, g: 0.87, b: 1.0) : SkyRGB(r: 1.0, g: 0.93, b: 0.76)
        let overcast = sky != .clear && sky != .cloudy
        let glowStrength = overcast ? 0.0 : (sky == .cloudy ? 0.18 : (phase == .day || phase == .golden ? 0.45 : 0.3))
        return WallpaperEnvironment(
            scene: scene,
            skyTop: stops.top,
            skyBottom: stops.bottom,
            glow: glow,
            glowStrength: glowStrength,
            layers: layers(for: scene, sky: stops.bottom, dark: dark),
            accent: [stops.top, stops.bottom, layers(for: scene, sky: stops.bottom, dark: dark).last ?? stops.bottom]
        )
    }

    /// Three silhouette bands. The city's are near-black skyline bands; the land scenes step down from the
    /// horizon colour so the nearest ridge reads heaviest.
    static func layers(for scene: WallpaperScene, sky: SkyRGB, dark: Bool) -> [SkyRGB] {
        let shade: SkyRGB = dark ? SkyRGB(r: 0.05, g: 0.06, b: 0.12) : SkyRGB(r: 0.16, g: 0.15, b: 0.22)
        switch scene {
        case .city:
            return [sky.mixed(with: shade, 0.55), sky.mixed(with: shade, 0.75), sky.mixed(with: shade, 0.9)]
        case .countryside:
            return [sky.mixed(with: shade, 0.30), sky.mixed(with: shade, 0.50), sky.mixed(with: shade, 0.70)]
        case .alpine:
            // Snow on the far ridge: it stays lighter than the sky's own horizon in daylight.
            let snow = dark ? sky.mixed(with: SkyRGB(r: 0.55, g: 0.6, b: 0.75), 0.25) : sky.mixed(with: SkyRGB(r: 1, g: 1, b: 1), 0.22)
            return [snow, sky.mixed(with: shade, 0.55), sky.mixed(with: shade, 0.8)]
        case .coast:
            let water = sky.mixed(with: SkyRGB(r: 0.04, g: 0.18, b: 0.32), dark ? 0.6 : 0.45)
            return [sky.mixed(with: shade, 0.35), sky.mixed(with: shade, 0.6), water]
        case .mountain:
            let snow = dark ? sky.mixed(with: SkyRGB(r: 0.55, g: 0.6, b: 0.75), 0.25) : sky.mixed(with: SkyRGB(r: 1, g: 1, b: 1), 0.24)
            return [snow, sky.mixed(with: shade, 0.52), sky.mixed(with: shade, 0.80)]
        case .forest:
            let green = SkyRGB(r: 0.10, g: 0.30, b: 0.16)
            return [sky.mixed(with: green, 0.38), sky.mixed(with: green, 0.58), sky.mixed(with: green, 0.80)]
        case .river:
            let water = sky.mixed(with: SkyRGB(r: 0.05, g: 0.24, b: 0.38), dark ? 0.55 : 0.42)
            return [sky.mixed(with: shade, 0.28), sky.mixed(with: shade, 0.46), water]
        case .hill:
            let green = SkyRGB(r: 0.16, g: 0.38, b: 0.22)
            return [sky.mixed(with: green, 0.30), sky.mixed(with: green, 0.52), sky.mixed(with: green, 0.72)]
        case .plain:
            let warm = SkyRGB(r: 0.34, g: 0.38, b: 0.20)
            return [sky.mixed(with: shade, 0.20), sky.mixed(with: warm, 0.42), sky.mixed(with: warm, 0.62)]
        case .grass:
            let green = SkyRGB(r: 0.14, g: 0.40, b: 0.18)
            return [sky.mixed(with: green, 0.34), sky.mixed(with: green, 0.56), sky.mixed(with: green, 0.76)]
        case .flower:
            let green = SkyRGB(r: 0.18, g: 0.34, b: 0.20)
            return [sky.mixed(with: green, 0.30), sky.mixed(with: green, 0.50), sky.mixed(with: green, 0.70)]
        }
    }

    /// DW-13 · the scenes to paint, one per display. Auto and Terrain rotate the nature list so a two-display desk
    /// never shows the same picture twice; a pinned scene stays on every display (the pin is an instruction).
    static let natureRotation: [WallpaperScene] = [
        .forest, .river, .mountain, .hill, .plain, .grass, .flower, .alpine, .countryside, .coast, .city
    ]

    static func scenes(for terrain: WallpaperTerrain, latitude: Double? = nil, cityName: String = "",
                       displayCount: Int) -> [WallpaperScene] {
        let count = max(displayCount, 1)
        let base = resolve(terrain, latitude: latitude, cityName: cityName)
        guard count > 1, terrain == .auto || terrain == .terrain else {
            return Array(repeating: base, count: count)
        }
        let start = natureRotation.firstIndex(of: base) ?? 0
        return (0..<count).map { natureRotation[(start + $0) % natureRotation.count] }
    }
}

/// `DOCK_WALLPAPER_PHASE` parsing: `dusk` or `dusk:rain`. Unknown words → nil (override ignored).

