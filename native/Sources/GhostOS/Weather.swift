// Weather for the welcome screen, from Open-Meteo (free, no key, https://open-meteo.com).
// Location: Budapest city centre (fixed). Only these city coordinates are sent, never the phone's GPS.
// Refreshed at most every 15 minutes.
import Foundation

struct WeatherNow: Equatable {
    var temperature: Int
    var high: Int
    var low: Int
    var summary: String
    var code: Int
    var isDay: Bool
    /// Today's highest chance of rain, % (nil if Open-Meteo didn't send it).
    var rainChance: Int? = nil
    /// Today's sunset, "HH:mm".
    var sunset: String? = nil

    /// Apple SF Symbol for the lens icon (drawn on the phone, sent as a small picture).
    var symbol: String {
        switch code {
        case 0, 1: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55, 56, 57: "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: "cloud.snow.fill"
        case 95, 96, 99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
}

enum WeatherService {
    private static let url = URL(string:
        "https://api.open-meteo.com/v1/forecast?latitude=47.50&longitude=19.04"
        + "&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunset"
        + "&timezone=Europe%2FBudapest&forecast_days=1")!

    private struct Response: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int? }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]; let temperature_2m_min: [Double]
            let precipitation_probability_max: [Int?]?; let sunset: [String]?
        }
        let current: Current
        let daily: Daily
    }

    static func fetch() async throws -> WeatherNow {
        let (data, _) = try await URLSession.shared.data(from: url)
        let r = try JSONDecoder().decode(Response.self, from: data)
        return WeatherNow(
            temperature: Int(r.current.temperature_2m.rounded()),
            high: Int((r.daily.temperature_2m_max.first ?? r.current.temperature_2m).rounded()),
            low: Int((r.daily.temperature_2m_min.first ?? r.current.temperature_2m).rounded()),
            summary: describe(r.current.weather_code),
            code: r.current.weather_code,
            isDay: (r.current.is_day ?? 1) == 1,
            rainChance: r.daily.precipitation_probability_max?.first ?? nil,
            sunset: r.daily.sunset?.first.map { String($0.suffix(5)) }   // "2026-11-27T15:58" → "15:58"
        )
    }

    /// WMO weather codes (Open-Meteo docs) in a few plain words.
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: "clear"
        case 1: "mostly clear"
        case 2: "partly cloudy"
        case 3: "cloudy"
        case 45, 48: "fog"
        case 51, 53, 55, 56, 57: "drizzle"
        case 61, 63, 65, 66, 67, 80, 81, 82: "rain"
        case 71, 73, 75, 77, 85, 86: "snow"
        case 95, 96, 99: "thunderstorm"
        default: "-"
        }
    }
}
