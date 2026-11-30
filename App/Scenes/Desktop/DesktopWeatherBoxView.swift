import SwiftUI

/// Desktop Weather: current conditions from the app's shared `WeatherService`.
struct DesktopWeatherBoxView: View {
    @ObservedObject var service: WeatherService
    @AppStorage(WeatherUnits.temperatureKey) private var tempUnit: TemperatureUnit = .celsius

    private func temperature(_ celsius: Double) -> String {
        WeatherUnits.degrees(celsius, tempUnit)
    }

    var body: some View {
        let state = service.currentState
        Group {
            if state.hasData {
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        if !service.savedCities.cities.isEmpty {
                            Button { service.step(by: -1) } label: {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                        }
                        Text(verbatim: state.cityName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !service.savedCities.cities.isEmpty {
                            Button { service.step(by: 1) } label: {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: state.glyphName).font(.system(size: 30)).symbolRenderingMode(.multicolor)
                        Button { tempUnit = tempUnit == .celsius ? .fahrenheit : .celsius } label: {
                            Text(verbatim: temperature(state.temperatureCelsius))
                                .font(.system(size: 44, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(.plain)
                        .help(Text("Switch between °C and °F"))
                    }
                    Text(verbatim: state.conditionText).font(.system(size: 12))
                    Text(verbatim: "\(temperature(state.highCelsius)) / \(temperature(state.lowCelsius))")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "cloud.sun").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No forecast yet").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
    }
}


/// Desktop Clock: the same time, date and weather face as the wallpaper and lock-screen clock, hosted as a
/// draggable desktop box so it shares the To-Do / Quick Capture widget behaviour. It follows the Wallpaper
/// Widgets settings (12/24-hour, date, weather) and never draws its own card — the desktop chrome provides it.
struct DesktopClockBoxView: View {
    @ObservedObject var weather: WeatherService
    @State private var config = WallpaperWidgetStore.load()

    private var weatherLine: String? {
        let state = weather.currentState
        guard state.hasData else { return nil }
        return WallpaperClockFormatter.weather(
            temperatureCelsius: state.temperatureCelsius,
            condition: state.conditionText
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: WallpaperClockFormatter.time(context.date, uses24Hour: config.uses24Hour))
                        .font(.system(size: 54, weight: .thin, design: .rounded))
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                    if !config.uses24Hour {
                        Text(verbatim: WallpaperClockFormatter.meridiem(context.date, uses24Hour: false))
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: WallpaperClockFormatter.time(context.date, uses24Hour: config.uses24Hour) + " " + WallpaperClockFormatter.meridiem(context.date, uses24Hour: config.uses24Hour)))
                if config.showsDate {
                    Text(verbatim: WallpaperClockFormatter.day(context.date))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if config.showsWeather, let line = weatherLine {
                    Text(verbatim: line)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: WallpaperWidgetStore.didChangeNotification)) { _ in
            config = WallpaperWidgetStore.load()
        }
        .padding(12)
    }
}
