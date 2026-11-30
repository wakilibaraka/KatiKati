import Foundation

/// Phase 10b-2 — colours of the built-in procedural "Sky" wallpaper pack. Pure, so the 30 looks are tested
/// and frozen; the CoreGraphics renderer lives in the app layer.
struct SkyRGB: Equatable, Sendable {
    var r: Double, g: Double, b: Double

    func mixed(with other: SkyRGB, _ t: Double) -> SkyRGB {
        SkyRGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }
}

enum SkyPalette {
    /// (top, bottom) gradient stops for a phase × sky pair.
    static func stops(phase: SolarPhase, sky: WallpaperSky) -> (top: SkyRGB, bottom: SkyRGB) {
        let base = baseStops(phase)
        let (target, amount) = weatherShift(sky, phase: phase)
        return (base.top.mixed(with: target, amount), base.bottom.mixed(with: target, amount))
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> SkyRGB {
        SkyRGB(r: Double(r) / 255, g: Double(g) / 255, b: Double(b) / 255)
    }

    private static func baseStops(_ phase: SolarPhase) -> (top: SkyRGB, bottom: SkyRGB) {
        switch phase {
        case .night: return (rgb(10, 16, 44), rgb(44, 40, 96))
        case .dawn: return (rgb(88, 92, 168), rgb(250, 168, 124))
        case .day: return (rgb(48, 140, 236), rgb(168, 214, 250))
        case .golden: return (rgb(92, 140, 214), rgb(255, 190, 110))
        case .dusk: return (rgb(54, 40, 112), rgb(232, 98, 108))
        }
    }

    /// Weather pulls the base toward a grey (or white for snow) by an amount; clear leaves it alone.
    private static func weatherShift(_ sky: WallpaperSky, phase: SolarPhase) -> (SkyRGB, Double) {
        let dark = phase == .night || phase == .dusk
        switch sky {
        case .clear: return (rgb(128, 128, 128), 0)
        case .cloudy: return (dark ? rgb(60, 64, 82) : rgb(150, 158, 172), 0.45)
        case .rain: return (dark ? rgb(38, 46, 62) : rgb(96, 110, 128), 0.6)
        case .storm: return (dark ? rgb(24, 26, 40) : rgb(58, 64, 82), 0.72)
        case .snow: return (dark ? rgb(120, 132, 156) : rgb(232, 240, 250), 0.55)
        case .fog: return (dark ? rgb(84, 90, 104) : rgb(200, 206, 214), 0.65)
        }
    }
}

extension SunTimes {
    /// Parses Open-Meteo's `yyyy-MM-dd'T'HH:mm` strings (the feed's local time) in `calendar`'s time zone.
    /// Nil when either string is missing or malformed.
    static func parse(sunrise: String?, sunset: String?, calendar: Calendar = .current) -> SunTimes? {
        func date(_ s: String?) -> Date? {
            guard let s, s.count >= 16 else { return nil }
            let p = s.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
            guard p.count >= 5 else { return nil }
            return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4]))
        }
        guard let rise = date(sunrise), let set = date(sunset) else { return nil }
        return SunTimes(sunrise: rise, sunset: set)
    }
}

// MARK: - DW-12 · the painted sky

/// The stops a frame's sky is painted with, the haze that air puts between two ridges, and the light the crests
/// catch. Pure: a function of the resolved environment alone, so the same frame paints identically every time.
struct WallpaperSkyLight: Equatable, Sendable {
    var zenith: SkyRGB
    var upper: SkyRGB
    var lower: SkyRGB
    var horizon: SkyRGB
    /// The air between the ridge bands — the horizon colour, warmed by the same glow the sky has.
    var haze: SkyRGB
    /// Sun / moon light: the rim of every ridge and the water's glitter path.
    var light: SkyRGB
}

enum WallpaperArt {
    /// Pushes a colour away from its own grey. The two palette stops a frame is built from are deliberately calm;
    /// the painted sky is not, or a 5K frame reads as a flat swatch instead of weather.
    static func vivid(_ c: SkyRGB, _ amount: Double) -> SkyRGB {
        func channel(_ v: Double) -> Double { min(max(v, 0), 1) }
        let grey = (c.r + c.g + c.b) / 3
        let k = 1 + amount
        return SkyRGB(r: channel(grey + (c.r - grey) * k),
                      g: channel(grey + (c.g - grey) * k),
                      b: channel(grey + (c.b - grey) * k))
    }

    /// Toward white and toward black: the two moves the sky and the ridge bodies are built from.
    static func lifted(_ c: SkyRGB, _ t: Double) -> SkyRGB { c.mixed(with: SkyRGB(r: 1, g: 1, b: 1), t) }
    static func deepened(_ c: SkyRGB, _ t: Double) -> SkyRGB { c.mixed(with: SkyRGB(r: 0.02, g: 0.02, b: 0.04), t) }

    /// The sky a frame is painted with. The horizon takes the environment's own glow, so the sun and moon, the
    /// haze between the ridges and the dock accent all belong to one light.
    static func light(for environment: WallpaperEnvironment) -> WallpaperSkyLight {
        let top = vivid(environment.skyTop, 0.34)
        let bottom = vivid(environment.skyBottom, 0.26)
        return WallpaperSkyLight(
            zenith: deepened(top, 0.14),
            upper: top.mixed(with: bottom, 0.46),
            // The glow warms the last degrees above the horizon; further down the sky keeps its own colour, which
            // is what stops a day frame from turning into grey haze.
            lower: bottom.mixed(with: environment.glow, 0.08),
            horizon: bottom.mixed(with: environment.glow, 0.20),
            // Air is a touch dimmer than the direct horizon light, never brighter, or the farthest ridge glows.
            haze: deepened(bottom.mixed(with: environment.glow, 0.30), 0.06),
            light: environment.glow
        )
    }

    /// How much of the light a ridge's crest catches: the farthest band most, the nearest almost none — the sun is
    /// behind all of them — scaled by how much glow the sky has at all.
    static func crestStrength(index: Int, of count: Int, glow: Double) -> Double {
        guard count > 0 else { return 0 }
        let depth = 1 - Double(index) / Double(count)
        return min(max(depth * depth * (0.35 + 0.65 * glow), 0), 1)
    }

    /// Air between two ridges: the farther band keeps more of the horizon's haze in front of it.
    static func hazeStrength(index: Int, of count: Int) -> Double {
        guard count > 1 else { return 0.18 }
        return 0.30 * (1 - Double(index) / Double(count - 1)) + 0.06
    }

    /// Fine relief on top of the main ridge: three short waves that differ per band, so the crest reads as rock and
    /// trees at 5K instead of a smooth curve. Bounded to −1…1.
    static func crag(x: Double, layer: Int) -> Double {
        let a = sin(x * (23.0 + Double(layer) * 5.3) + Double(layer) * 2.1)
        let b = sin(x * (57.0 + Double(layer) * 11.7) + 1.4)
        let c = sin(x * (131.0 + Double(layer) * 17.1) + 0.7)
        return 0.55 * a + 0.30 * b + 0.15 * c
    }

    /// The peak each ridge band rises to. Bands stacked on the same peak read as one flat fold, so every scene gives
    /// its bands their own summit and the silhouettes interleave like a real range.
    static func peakX(scene: WallpaperScene, layer: Int, of count: Int) -> Double {
        switch scene {
        case .coast, .river: return 0.28 + 0.14 * Double(layer % 3)
        case .alpine, .mountain: return [0.50, 0.30, 0.68][max(layer, 0) % 3]
        case .countryside, .hill, .plain, .grass, .flower, .forest:
            return [0.38, 0.62, 0.44][max(layer, 0) % 3]
        case .city: return 0.5
        }
    }

    /// The material a band is made of: a forest, a rock face, a sea cliff. The band keeps its own luminance — that is
    /// what places it in the stack — and takes the material's hue, mixed partly back toward the sky's own tint. Without
    /// this every ridge is a darkened sky and a nature wallpaper comes out grey.
    static func material(_ band: SkyRGB, scene: WallpaperScene) -> SkyRGB {
        let anchor: SkyRGB
        switch scene {
        case .countryside: anchor = SkyRGB(r: 0.22, g: 0.45, b: 0.28)
        case .alpine: anchor = SkyRGB(r: 0.34, g: 0.36, b: 0.48)
        case .coast: anchor = SkyRGB(r: 0.18, g: 0.34, b: 0.42)
        case .city: anchor = SkyRGB(r: 0.24, g: 0.24, b: 0.31)
        case .mountain: anchor = SkyRGB(r: 0.30, g: 0.34, b: 0.46)
        case .forest: anchor = SkyRGB(r: 0.10, g: 0.30, b: 0.16)
        case .river: anchor = SkyRGB(r: 0.12, g: 0.32, b: 0.36)
        case .hill: anchor = SkyRGB(r: 0.18, g: 0.40, b: 0.24)
        case .plain: anchor = SkyRGB(r: 0.36, g: 0.40, b: 0.22)
        case .grass: anchor = SkyRGB(r: 0.14, g: 0.42, b: 0.18)
        case .flower: anchor = SkyRGB(r: 0.20, g: 0.36, b: 0.22)
        }
        func luma(_ c: SkyRGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        let ratio = luma(band) / max(luma(anchor), 0.001)
        func channel(_ v: Double) -> Double { min(max(v, 0), 1) }
        let tinted = SkyRGB(r: channel(anchor.r * ratio), g: channel(anchor.g * ratio), b: channel(anchor.b * ratio))
        return tinted.mixed(with: band, 0.45)
    }
}
