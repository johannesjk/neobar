import Foundation
import Shared

public struct WeatherPlace: Equatable, Sendable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Rounded to about ten kilometres: enough for the weather, and all the service gets to know.
    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.latitude = (latitude * 10).rounded() / 10
        self.longitude = (longitude * 10).rounded() / 10
    }
}

/// The weather from Open-Meteo, a free service without a key. Has no timer of its own: whoever shows the
/// weather asks now and then, and only an old forecast leads to a request.
@MainActor public final class WeatherMonitor {
    public var onForecast: ((Forecast?) -> Void)?
    public var place: WeatherPlace? {
        didSet {
            guard place != oldValue else { return }
            task?.cancel()
            task = nil
            fetched = nil
            tried = nil
            failures = 0
            onForecast?(nil)
            refreshIfOld()
        }
    }

    private static let freshFor: TimeInterval = 30 * 60
    /// Soon at first, since after waking up the network often takes a moment, then less often.
    nonisolated static func retryAfter(failures: Int) -> TimeInterval { failures < 4 ? 50 : 5 * 60 }
    private static let goodFor: TimeInterval = 3 * 3600

    private var task: Task<Void, Never>?
    private var fetched: Date?
    private var tried: Date?
    private var failures = 0
    private let load: @Sendable (WeatherPlace) async throws -> Forecast

    /// No cookies, no cache on disk, no name of this app.
    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpAdditionalHeaders = ["User-Agent": "weather-client"]
        setup.httpShouldSetCookies = false
        setup.timeoutIntervalForRequest = 15
        return URLSession(configuration: setup)
    }()

    public convenience init() { self.init(load: { try await Self.load($0) }) }
    init(load: @escaping @Sendable (WeatherPlace) async throws -> Forecast) { self.load = load }

    public func refreshIfOld(now: Date = Date()) {
        guard let place, task == nil else { return }
        if let fetched {
            // The clock may have been set back.
            let age = abs(now.timeIntervalSince(fetched))
            if age < Self.freshFor { return }
            if age > Self.goodFor {
                self.fetched = nil
                onForecast?(nil)
            }
        }
        if let tried, abs(now.timeIntervalSince(tried)) < Self.retryAfter(failures: failures) { return }
        tried = now
        task = Task { [weak self, load] in
            let forecast = try? await load(place)
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            guard let forecast else {
                self.failures += 1
                return
            }
            self.failures = 0
            self.fetched = now
            self.tried = nil
            self.onForecast?(forecast)
        }
    }

    /// The best match for a name the user typed.
    public static func find(_ name: String) async throws -> WeatherPlace? {
        struct Answer: Decodable {
            struct Place: Decodable { var name: String; var latitude: Double; var longitude: Double }
            var results: [Place]?
        }
        let answer: Answer = try await get("https://geocoding-api.open-meteo.com/v1/search",
                                           ["name": name, "count": "1", "language": "de", "format": "json"])
        return answer.results?.first.map { WeatherPlace(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) }
    }

    private static func get<T: Decodable>(_ address: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents(string: address)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await session.data(from: parts.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct Answer: Decodable {
        struct Current: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }
        struct Hourly: Decodable {
            var time: [Double]; var temperature_2m: [Double?]; var weather_code: [Int?]
            var is_day: [Int?]; var precipitation_probability: [Int?]
        }
        struct Daily: Decodable { var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?] }
        var current: Current
        var hourly: Hourly
        var daily: Daily
    }

    private static func load(_ place: WeatherPlace) async throws -> Forecast {
        let answer: Answer = try await get("https://api.open-meteo.com/v1/forecast", [
            "latitude": String(place.latitude), "longitude": String(place.longitude),
            "current": "temperature_2m,weather_code,is_day",
            "hourly": "temperature_2m,weather_code,is_day,precipitation_probability",
            "daily": "temperature_2m_max,temperature_2m_min",
            "timeformat": "unixtime", "timezone": "auto", "forecast_days": "2",
        ])
        let all = answer.hourly
        let count = [all.time.count, all.temperature_2m.count, all.weather_code.count,
                     all.is_day.count, all.precipitation_probability.count].min() ?? 0
        let hours = (0..<count).compactMap { i -> WeatherHour? in
            guard let degrees = all.temperature_2m[i], let code = all.weather_code[i] else { return nil }
            return WeatherHour(start: Date(timeIntervalSince1970: all.time[i]), degrees: degrees, sky: Sky(code: code),
                               isDay: all.is_day[i] != 0, rainChance: all.precipitation_probability[i] ?? 0)
        }
        let now = answer.current
        return Forecast(place: place.name, degrees: now.temperature_2m, sky: Sky(code: now.weather_code), isDay: now.is_day != 0,
                        low: (answer.daily.temperature_2m_min.first ?? nil) ?? now.temperature_2m,
                        high: (answer.daily.temperature_2m_max.first ?? nil) ?? now.temperature_2m, hours: hours)
    }
}
