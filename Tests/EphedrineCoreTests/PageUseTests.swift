import Foundation
import Testing
@testable import EphedrineCore

private let t0 = Date(timeIntervalSince1970: 1_798_020_000)

@Test func aTabLeftOpenIsntUse() {
    var p = PageUse()
    #expect(!p.inUse(t0) && !p.isOpen(t0) && p.isForgotten(t0))
    p.ask(idle: 0, now: t0)
    #expect(p.inUse(t0) && p.isOpen(t0) && !p.isForgotten(t0))
    // It asks on, every minute, for 13 hours. Nobody touches it.
    for m in 1...(13 * 60) {
        let now = t0.addingTimeInterval(Double(m) * 60)
        p.ask(idle: Double(m) * 60, now: now)
        #expect(p.isOpen(now) && p.inUse(now) == (m < 10) && p.isForgotten(now) == (m > 720), "\(m)")
    }
    let back = t0.addingTimeInterval(14 * 3600)
    p.ask(idle: 2, now: back)
    #expect(p.inUse(back) && !p.isForgotten(back))
    // Another page, idle for long, doesn't take that away. Nor does one from the future.
    p.ask(idle: 9000, now: back)
    #expect(p.inUse(back))
    p.ask(idle: -9_000_000, now: back)
    #expect(p.isForgotten(back.addingTimeInterval(12 * 3600 + 5)))
    #expect(!p.isOpen(back.addingTimeInterval(61)))
}

@Test func aQuestionSaysHowLongYouveBeenAway() {
    #expect(pageIdle(Data("{\"idle\":42}".utf8)) == 42 && pageIdle(Data("{}".utf8)) == nil && pageIdle(Data("x".utf8)) == nil && pageIdle(Data()) == nil)
}
