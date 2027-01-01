import SwiftUI
import CoreLocation

/// Light that follows the real day: cool at dawn, clear at noon, amber at sunset, deep blue at night.
/// The glow also travels across the card from left to right with the sun.
struct Sky: View {
    let now: Date, sunrise: Double, sunset: Double      // hours since midnight
    @Environment(\.colorScheme) private var scheme

    private static func mix(_ a: (Double, Double, Double, Double), _ b: (Double, Double, Double, Double), _ t: Double) -> (Double, Double, Double, Double) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t, a.3 + (b.3 - a.3) * t)
    }

    static func light(at h: Double, sunrise: Double, sunset: Double) -> (Double, Double, Double, Double) {
        let night = (0.17, 0.25, 0.62, 0.30), dawn = (0.52, 0.74, 0.98, 0.42), noon = (1.0, 0.98, 0.90, 0.38), amber = (1.0, 0.62, 0.28, 0.46)
        let noonTime = (sunrise + sunset) / 2
        let keys = [(0.0, night), (sunrise - 1.2, night), (sunrise + 0.3, dawn), (noonTime, noon), (max(noonTime + 0.1, sunset - 1.6), noon), (sunset, amber), (sunset + 1.4, night), (24.0, night)]
            .sorted { $0.0 < $1.0 }
        for (a, b) in zip(keys, keys.dropFirst()) where h >= a.0 && h <= b.0 {
            let t = b.0 > a.0 ? (h - a.0) / (b.0 - a.0) : 0
            return mix(a.1, b.1, t * t * (3 - 2 * t))
        }
        return night
    }

    var body: some View {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let h = Double(c.hour!) + Double(c.minute!) / 60
        let l = Self.light(at: h, sunrise: sunrise, sunset: sunset)
        let strength = l.3 * (scheme == .dark ? 0.5 : 1)
        let day = min(max((h - sunrise) / max(1, sunset - sunrise), 0), 1)
        RadialGradient(colors: [Color(red: l.0, green: l.1, blue: l.2).opacity(strength), Color(red: l.0, green: l.1, blue: l.2).opacity(0)],
                       center: UnitPoint(x: 0.1 + 0.8 * day, y: 0.0), startRadius: 0, endRadius: 330)
            .animation(.linear(duration: 2), value: now)
    }
}

struct DayWeather: Equatable { let symbol: String, high: Int, low: Int, sunrise: Double, sunset: Double }
struct Forecast: Equatable { var symbol: String, temperature: Int, days: [Date: DayWeather] }

/// Optional and off by default. Sends a location rounded to about 11 km to open-meteo.com, nothing else.
@MainActor
final class WeatherService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var lastFetch = Date.distantPast
    var onUpdate: (Forecast) -> Void = { _ in }
    var onDenied: () -> Void = {}

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastFetch) > 30 * 60 else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: onDenied()
        default: lastFetch = Date(); manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated {
            if m.authorizationStatus == .notDetermined { return }
            if UserDefaults.standard.bool(forKey: "weather") { refresh(force: true) }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        NSLog("Weather location: %@", error.localizedDescription)
        MainActor.assumeIsolated { lastFetch = Date().addingTimeInterval(-25 * 60) }      // try again in 5 minutes
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let c = l.last?.coordinate else { return }
        Task { @MainActor in
            do { onUpdate(try await Self.fetch(latitude: c.latitude, longitude: c.longitude)) }
            catch { NSLog("Weather: %@", error.localizedDescription); lastFetch = Date().addingTimeInterval(-25 * 60) }
        }
    }

    static func fetch(latitude: Double, longitude: Double) async throws -> Forecast {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), latitude)),
            .init(name: "longitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "7"),
            .init(name: "temperature_unit", value: Locale.current.measurementSystem == .us ? "fahrenheit" : "celsius"),
        ]
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": "desktop-calendar"]
        return try parse(await URLSession(configuration: config).data(from: u.url!).0)
    }

    static func parse(_ data: Data) throws -> Forecast {
        struct Raw: Decodable {
            struct Current: Decodable { let temperature_2m: Double, weather_code: Int, is_day: Int }
            struct Daily: Decodable { let time: [String], weather_code: [Int], temperature_2m_max: [Double], temperature_2m_min: [Double], sunrise: [String], sunset: [String] }
            let current: Current, daily: Daily
        }
        let r = try JSONDecoder().decode(Raw.self, from: data), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        func hours(_ s: String) -> Double { let p = s.suffix(5).split(separator: ":").compactMap { Double($0) }; return p.count == 2 ? p[0] + p[1] / 60 : 12 }
        let d = r.daily
        var days: [Date: DayWeather] = [:]
        for i in d.time.indices {
            guard let date = f.date(from: d.time[i]), [d.weather_code.count, d.temperature_2m_max.count, d.temperature_2m_min.count, d.sunrise.count, d.sunset.count].min()! > i else { continue }
            days[Calendar.current.startOfDay(for: date)] = DayWeather(symbol: symbol(d.weather_code[i], day: true), high: Int(d.temperature_2m_max[i].rounded()),
                                                                      low: Int(d.temperature_2m_min[i].rounded()), sunrise: hours(d.sunrise[i]), sunset: hours(d.sunset[i]))
        }
        return Forecast(symbol: symbol(r.current.weather_code, day: r.current.is_day == 1), temperature: Int(r.current.temperature_2m.rounded()), days: days)
    }

    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: day ? "sun.max" : "moon.stars"
        case 1, 2: day ? "cloud.sun" : "cloud.moon"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51...57: "cloud.drizzle"
        case 71...77, 85, 86: "cloud.snow"
        case 95...99: "cloud.bolt.rain"
        default: "cloud.rain"
        }
    }
}
