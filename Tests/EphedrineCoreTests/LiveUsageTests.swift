import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_797_900_000)
private func due(_ ago: Double?, open: Bool = false, failed: Bool = false, resets: [Double] = []) -> Bool {
    claudeUsageDue(lastAsked: ago.map { now.addingTimeInterval(-$0) }, menuOpen: open, failed: failed,
                   resets: resets.map { now.addingTimeInterval($0) }, now: now)
}

@Test func usageIsAskedForMoreOftenWhileTheMenuIsOpen() {
    #expect(due(nil)); #expect(due(nil, failed: true))
    #expect(!due(170)); #expect(due(181))
    #expect(due(61, open: true)); #expect(!due(59, open: true)); #expect(!due(61))
}

@Test func usageIsAskedForRightAfterAReset() {
    #expect(due(30, resets: [-1])); #expect(due(30, resets: [90, -1]))
    #expect(!due(30, resets: [1]))        // still to come
    #expect(!due(30, resets: [-40]))      // the last answer is from after it
    #expect(!due(5, resets: [-1]))        // the time it gives wobbles by a second: not over and over
}

@Test func usageIsLeftAloneAfterAFailure() {
    #expect(!due(100, open: true, failed: true)); #expect(!due(100, failed: true, resets: [-1]))
    #expect(due(181, open: true, failed: true))
}

/// What the open menu redraws from: a minute later the mark has moved on, with the same answer.
@Test func theMarkMovesWithoutANewAnswer() throws {
    let l = UsageLimit(key: "session", label: "Session (5h)", percent: 50, resetsAt: now.addingTimeInterval(3 * 3600), window: 5 * 3600)
    let a = try #require(usagePace(l, now: now)), b = try #require(usagePace(l, now: now.addingTimeInterval(60)))
    #expect(b.elapsed > a.elapsed); #expect(a.nowText == "Now: 2 hr 0 min of 5 hr"); #expect(b.nowText == "Now: 2 hr 1 min of 5 hr")
    #expect(a != b)
}
