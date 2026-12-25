import Foundation

/// A setting you can type yourself or pick from common values: a percentage or
/// a time (kept in seconds) or days, plus names for special values ("Off").
public struct ValueField: Equatable, Sendable {
    public enum Unit: Equatable, Sendable { case percent, time, days }
    public struct Named: Equatable, Sendable {
        public let name: String, value: Int
        public init(_ name: String, _ value: Int) { self.name = name; self.value = value }
    }

    public let unit: Unit
    public let range: ClosedRange<Int>
    public let presets: [Int]
    public let named: [Named]

    public init(_ unit: Unit, _ range: ClosedRange<Int>, presets: [Int], named: [Named] = []) {
        self.unit = unit; self.range = range; self.presets = presets; self.named = named
    }

    /// The common values, for the field's list.
    public var choices: [String] { presets.map(text) + named.map(\.name) }

    public func text(_ value: Int) -> String {
        if let n = named.first(where: { $0.value == value }) { return n.name }
        switch unit {
        case .percent: return "\(value)%"
        case .time: return spelledTime(value)
        case .days: return spelledTime(value * 86400)
        }
    }

    /// What was typed, or nil when it isn't a value this setting takes.
    public func parse(_ typed: String) -> Int? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        // "off", or the start of a longer name: "same", "only on".
        if let n = named.first(where: { $0.name.lowercased() == t }) ?? (t.count >= 2 ? named.first { $0.name.lowercased().hasPrefix(t) } : nil) { return n.value }
        let v: Int?
        switch unit {
        case .percent:
            let digits = (t.hasSuffix("%") ? String(t.dropLast()) : t).trimmingCharacters(in: .whitespaces)
            v = digits.count <= 3 && digits.allSatisfy { $0.isASCII && $0.isNumber } ? Int(digits) : nil
        case .time: v = parseTime(t)
        case .days:
            // A bare number is days.
            let whole = parseTime(t.last?.isNumber == true ? t + "d" : t.hasSuffix("weeks") || t.hasSuffix("week") ? t.replacingOccurrences(of: "week", with: "day") : t)
            let secs = whole.map { t.contains("week") ? $0 * 7 : $0 }
            v = secs.flatMap { $0 % 86400 == 0 ? $0 / 86400 : nil }
        }
        // 0 is off, where there is an off.
        return v.flatMap { v in range.contains(v) || (v == 0 && named.contains { $0.value == 0 }) ? v : nil }
    }

    /// Shown when `parse` says no.
    public var hint: String {
        let names = named.isEmpty ? "" : ", or “\(named[0].name)”"
        switch unit {
        case .percent: return "Type a number from \(range.lowerBound) to \(range.upperBound)\(names)."
        case .time: return "Type a time from \(spelledTime(range.lowerBound)) to \(spelledTime(range.upperBound)), like 45 min or 1h 30m\(names)."
        case .days: return "Type a number of days from \(range.lowerBound) to \(range.upperBound)\(names)."
        }
    }

    /// A saved value made safe: another app or an old version may have written anything.
    /// At or below "Off" it's off: rounding -3 up to the lowest level would pause the agents for good.
    public func clamped(_ value: Int) -> Int {
        if named.contains(where: { $0.value == value }) { return value }
        if let off = named.map(\.value).filter({ $0 < range.lowerBound }).max(), value < off { return off }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// "1h 30m", "90 min", "2 days", "1.5 h", "45s"; a bare number is minutes.
/// nil when any part isn't a time. In whole seconds.
public func parseTime(_ typed: String) -> Int? {
    var rest = Substring(typed.lowercased().replacingOccurrences(of: ",", with: "."))
    var total = 0.0, parts = 0, bare = false
    func skipSpaces() { while rest.first?.isWhitespace == true { rest.removeFirst() } }
    skipSpaces()
    while !rest.isEmpty {
        let number = rest.prefix { ($0.isASCII && $0.isNumber) || $0 == "." }
        guard let n = Double(number), number.count <= 8 else { return nil }
        rest.removeFirst(number.count); skipSpaces()
        let word = rest.prefix { $0.isLetter }
        rest.removeFirst(word.count); skipSpaces()
        switch word {
        case "d", "day", "days": total += n * 86400
        case "h", "hr", "hrs", "hour", "hours": total += n * 3600
        case "m", "min", "mins", "minute", "minutes": total += n * 60
        case "s", "sec", "secs", "second", "seconds": total += n
        case "": total += n * 60; bare = true
        default: return nil
        }
        parts += 1
    }
    guard parts > 0, !(bare && parts > 1), total < 1e8 else { return nil }   // "1h 30" could mean two things
    return Int(total.rounded())
}

/// "45 seconds", "1 hour 30 minutes", "2 days".
public func spelledTime(_ secs: Int) -> String {
    let parts = [(secs / 86400, "day"), (secs % 86400 / 3600, "hour"), (secs % 3600 / 60, "minute"), (secs % 60, "second")]
        .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
    return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
}

public extension ValueField {
    static let pauseLevel = ValueField(.percent, 1...99, presets: [70, 80, 90, 95], named: [Named("Off", 0)])
    static let usageAlert = ValueField(.percent, 1...100, presets: [70, 80, 90, 95], named: [Named("Off", 0)])
    static let batteryFloor = ValueField(.percent, minBatteryFloor...99, presets: [80, 50, 30, 20, 10], named: [Named("Only on the charger", lidOnlyPluggedIn)])
    static let lowPowerFloor = ValueField(.percent, 5...99, presets: [50, 40, 30], named: [Named("Off", 0)])
    static let lidCap = ValueField(.time, 300...(7 * 86400), presets: [1, 2, 4, 8, 12].map { $0 * 3600 }, named: [Named("No limit", 0)])
    /// 0 is off, -1 until it's turned off. The shortest and longest a Stay awake timer can run.
    static let stayAwake = ValueField(.time, 60...Int(maxStayAwake), presets: [1800, 3600, 7200], named: [Named("Off", 0), Named("Until I turn it off", -1)])
    /// How long a command left running in the background may keep the Mac awake.
    static let background = ValueField(.time, 300...(7 * 86400), presets: [1, 2, 4, 8].map { $0 * 3600 }, named: [Named("Off", 0), Named("No limit", -1)])
    static let messagesDays = ValueField(.days, 1...365, presets: [3, 7, 14, 30])
    static let outage = ValueField(.time, 10...86400, presets: [30, 90, 300])
    /// -1 follows the display's own time, `displayMins` (0: it never turns off, so `fallback` seconds count).
    static func grace(displayMins: Int, fallback: Int) -> ValueField {
        let now = displayMins > 0 ? spelledTime(displayMins * 60) : spelledTime(fallback)
        return ValueField(.time, 15...(12 * 3600), presets: [15, 30, 60, 120, 300], named: [Named("Same as the display (\(now))", -1)])
    }
}
