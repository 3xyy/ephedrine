import Foundation

/// When a page last asked for something, and when you last did something there. They
/// differ: a page left open in some tab asks on and on. Each question says how long
/// ago you touched the page.
public struct PageUse: Equatable, Sendable {
    public private(set) var asked = Date.distantPast, used = Date.distantPast
    public init() {}

    /// `idle`: seconds since you did something on the page; nil: just now.
    public mutating func ask(idle: Double?, now: Date) {
        asked = now
        used = max(used, now.addingTimeInterval(-max(0, idle ?? 0)))
    }
    /// You're at it: everything is kept ready, what commands printed too.
    public func inUse(_ now: Date) -> Bool { now.timeIntervalSince(used) < 600 }
    /// A page is open somewhere, looked at or not.
    public func isOpen(_ now: Date) -> Bool { now.timeIntervalSince(asked) < 60 }
    /// Left open and forgotten: the browser's page is closed.
    public func isForgotten(_ now: Date) -> Bool { now.timeIntervalSince(used) > 12 * 3600 }
}

/// What a question says about that.
public func pageIdle(_ body: Data) -> Double? { ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["idle"] as? Double }
