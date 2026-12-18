import Foundation

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    var id: String { rawValue }
    var symbol: String { self == .celsius ? "°C" : "°F" }
    var title: String { self == .celsius ? "Celsius (°C)" : "Fahrenheit (°F)" }

    func value(fromCelsius value: Double) -> Double {
        self == .celsius ? value : value * 9 / 5 + 32
    }

    func celsius(from value: Double) -> Double {
        self == .celsius ? value : (value - 32) * 5 / 9
    }

    func number(_ celsius: Double, decimals: Int = 0) -> String {
        guard celsius.isFinite else { return "N/A" }
        return value(fromCelsius: celsius).formatted(.number.precision(.fractionLength(decimals)).grouping(.never))
    }

    func text(_ celsius: Double, decimals: Int = 0) -> String {
        let value = number(celsius, decimals: decimals)
        return value == "N/A" ? value : value + symbol
    }

    func threshold(_ celsius: Int) -> String {
        value(fromCelsius: Double(celsius)).formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) + symbol
    }
}

enum TemperatureSelection: Codable, Equatable, Hashable {
    case hottest
    case group(String)
    case sensor(String)

    var title: String {
        switch self {
        case .hottest: return "Hottest component"
        case .group(let name): return name
        case .sensor(let key): return key.hasPrefix("HID:") ? String(key.dropFirst(4)) : key
        }
    }
}

struct SensorSummary: Identifiable, Equatable {
    var id: String
    var name: String
    var source: String
    var celsius: Double
    var channelCount: Int

    static func identity(for key: String) -> String {
        // HID enumeration indices are not persistent hardware identities. Pin the
        // named reading instead, taking the hottest channel for duplicate names.
        guard key.hasPrefix("HID:"), let colon = key.lastIndex(of: ":"),
              Int(key[key.index(after: colon)...]) != nil else { return key }
        return String(key[..<colon])
    }

    static func collect(_ readings: [TemperatureReading]) -> [SensorSummary] {
        let valid = readings.filter { SMCController.isValidTemperature($0.celsius) }
        return Dictionary(grouping: valid, by: { identity(for: $0.key) }).map { key, channels in
            let hid = key.hasPrefix("HID:")
            return SensorSummary(id: key, name: hid ? String(key.dropFirst(4)) : key,
                                 source: hid ? "HID" : "SMC",
                                 celsius: channels.map(\.celsius).max() ?? 0,
                                 channelCount: channels.count)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct TemperatureRange: Equatable {
    var minimum: Double
    var maximum: Double

    mutating func include(_ value: Double) {
        minimum = min(minimum, value)
        maximum = max(maximum, value)
    }
}
