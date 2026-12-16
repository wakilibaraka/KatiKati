import SwiftUI

/// Phase 10b-3 / DW-3 (optional): a soft tint over the dock surface that follows the desktop's own atmosphere.
/// It draws the same resolved environment the wallpaper engine paints (sun phase, weather, environment pin) so
/// glass and desktop share one palette — and when the user picked a dock accent, the accent's own stop list is
/// laid down instead, which is where solid / gradient / mesh / wallpaper-adaptive become visible on the bar.
/// Mounted only while `Tint Dock by Time of Day` is on, so there is no timeline (and no wake-up) otherwise.
struct PhaseSurfaceTint: View {
    let cornerRadius: CGFloat
    @EnvironmentObject private var weatherService: WeatherService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wallpaperRevision = 0

    var body: some View {
        TimelineView(.periodic(from: Date(), by: reduceMotion ? 900 : 300)) { context in
            self.content(at: context.date)
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: BridgeContract.wijetiChanged)) { _ in
            wallpaperRevision &+= 1
        }
    }

    @ViewBuilder
    private func content(at date: Date) -> some View {
        let state = weatherService.currentState
        let times = state.sunTimes(on: date) ?? SunTimes(sunrise: nil, sunset: nil, polar: state.isNight ? .night : .day)
        let sample = SolarDaylightEvaluator.sample(at: date, times: times)
        // The bar follows the live forecast and the wallpaper palette Wijeti publishes on the bridge.
        let sky = WallpaperSky(state.conditionFamily)
        let scene = TerrainMimicCatalog.resolve(.auto, latitude: state.latitude, cityName: state.cityName)
        let environment = TerrainMimicCatalog.environment(scene: scene, phase: sample.phase.solarPhase, sky: sky)
        let accent = DockAccentSpec.decode(UserDefaults.standard.data(forKey: DockAccentSpec.defaultsKey))
        let stops = accent.resolved(wallpaperAccent: WijetiBridgeService.shared.wallpaperAccentHexes)
        let luminance = WijetiBridgeService.shared.wallpaperLuminance
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        shape
            .fill(fill(for: accent.style, stops: stops, environment: environment, luminance: luminance))
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: sample.phase)
    }

    /// The paint for one accent style. A solid is one flat wash, a gradient runs along the accent's own angle, and
    /// a mesh adds a soft second axis so three or four hues blend instead of banding.
    private func fill(for style: DockAccentStyle, stops: [DockAccentColor], environment: WallpaperEnvironment, luminance: Double?) -> AnyShapeStyle {
        let wash = Self.washOpacity(forWallpaperLuminance: luminance)
        let colors = stops.isEmpty ? legacyColors(environment, wash: wash) : stops.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        let angle = UserDefaults.standard.data(forKey: DockAccentSpec.defaultsKey)
            .flatMap { try? JSONDecoder().decode(DockAccentSpec.self, from: $0) }?.angleDegrees ?? 90
        switch style {
        case .solid:
            return AnyShapeStyle(colors[0].opacity(wash * 0.9))
        case .mesh where colors.count >= 3:
            return AnyShapeStyle(
                LinearGradient(colors: colors.map { $0.opacity(wash) }, startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        case .linearGradient, .mesh, .wallpaperAdaptive:
            let points = Self.endpoints(for: angle)
            return AnyShapeStyle(LinearGradient(colors: colors.map { $0.opacity(wash) },
                                                startPoint: points.start, endPoint: points.end))
        }
    }

    /// A bright picture gets a lighter wash so the dock keeps its contrast; a dark picture gets a slightly deeper one.
    static func washOpacity(forWallpaperLuminance luminance: Double?) -> Double {
        guard let luminance else { return 0.20 }
        return 0.24 - 0.10 * min(max(luminance, 0), 1)
    }

    /// No accent stop at all (an empty sample): keep the pre-DW-3 phase wash so the bar never loses its tint.
    private func legacyColors(_ environment: WallpaperEnvironment, wash: Double) -> [Color] {
        [Color(red: environment.skyTop.r, green: environment.skyTop.g, blue: environment.skyTop.b).opacity(wash * 0.8),
         Color(red: environment.skyBottom.r, green: environment.skyBottom.g, blue: environment.skyBottom.b).opacity(wash * 1.1)]
    }

    /// 0° runs left→right, 90° top→bottom (the same convention the Settings stage preview shows).
    static func endpoints(for angleDegrees: Double) -> (start: UnitPoint, end: UnitPoint) {
        let radians = angleDegrees * .pi / 180
        let dx = cos(radians) / 2, dy = sin(radians) / 2
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

}
