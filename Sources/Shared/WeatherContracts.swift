import Foundation

public enum Sky: Equatable, Sendable {
    case clear, fair, cloudy, fog, drizzle, rain, showers, snow, storm

    /// WMO weather codes, as Open-Meteo reports them.
    public init(code: Int) {
        switch code {
        case 0: self = .clear
        case 1, 2: self = .fair
        case 45, 48: self = .fog
        case 51...57: self = .drizzle
        case 61...67: self = .rain
        case 71...77, 85, 86: self = .snow
        case 80...82: self = .showers
        case 95...99: self = .storm
        default: self = .cloudy
        }
    }

    public var isWet: Bool { [.drizzle, .rain, .showers, .snow, .storm].contains(self) }
}

public struct WeatherHour: Equatable, Sendable {
    public var start: Date
    public var degrees: Double
    public var sky: Sky
    public var isDay: Bool
    /// Percent.
    public var rainChance: Int
    public init(start: Date, degrees: Double, sky: Sky, isDay: Bool, rainChance: Int) {
        self.start = start; self.degrees = degrees; self.sky = sky; self.isDay = isDay; self.rainChance = rainChance
    }
}

public struct Forecast: Equatable, Sendable {
    public var place: String
    public var degrees: Double
    public var sky: Sky
    public var isDay: Bool
    public var low: Double
    public var high: Double
    public var hours: [WeatherHour]
    public init(place: String, degrees: Double, sky: Sky, isDay: Bool, low: Double, high: Double, hours: [WeatherHour]) {
        self.place = place; self.degrees = degrees; self.sky = sky; self.isDay = isDay
        self.low = low; self.high = high; self.hours = hours
    }
}

/// Shown in place of the weather while the battery runs low.
public struct LowBattery: Equatable, Sendable {
    public var percent: Int
    /// nil while macOS is still working it out.
    public var minutesLeft: Int?
    public init(percent: Int, minutesLeft: Int?) { self.percent = percent; self.minutesLeft = minutesLeft }
}

/// The next appointment, shown in place of the weather shortly before it starts. Stays on this Mac.
public struct Appointment: Equatable, Sendable {
    public var title: String
    public var start: Date
    /// Opens it in Apple's calendar.
    public var link: URL?
    public init(title: String, start: Date, link: URL?) { self.title = title; self.start = start; self.link = link }
}
