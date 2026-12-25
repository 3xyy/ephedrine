import Foundation
import Testing
@testable import EphedrineCore

@Test func aPercentageCanBeTypedAnyWay() {
    let f = ValueField.pauseLevel
    for t in ["87", "87%", " 87 % ", "087"] { #expect(f.parse(t) == 87, "\(t)") }
    for t in ["", "100", "8.5", "-5", "87 percent", "1000", "x", "٨٧"] { #expect(f.parse(t) == nil, "\(t)") }
    #expect(f.parse("off") == 0 && f.parse("OFF ") == 0 && f.parse("of") == 0 && f.parse("o") == nil)
    #expect(f.parse("0") == 0 && f.parse("0%") == 0 && ValueField.lidCap.parse("0") == 0)
    #expect(ValueField.batteryFloor.parse("0") == nil && ValueField.outage.parse("0") == nil)   // no off there
    #expect(ValueField.usageAlert.parse("100") == 100)
}

@Test func theBatteryNeverGoesUnderTenPercent() {
    let f = ValueField.batteryFloor
    #expect(f.parse("9") == nil && f.parse("10") == 10 && f.parse("37") == 37 && f.parse("99") == 99)
    #expect(f.parse("only on") == lidOnlyPluggedIn && f.text(lidOnlyPluggedIn) == "Only on the charger")
}

@Test func aTimeCanBeTypedAnyWay() {
    for (t, secs) in [("90", 5400), ("90 min", 5400), ("1h 30m", 5400), ("1h30m", 5400), ("1.5 h", 5400), ("1,5h", 5400), ("1 Hour 30 Minutes", 5400),
                      ("45s", 45), ("45 sec", 45), ("2 days", 172_800), ("1d 2h", 93600)] { #expect(parseTime(t) == secs, "\(t)") }
    for t in ["", "h", "1h 30", "5 bananas", "1:30", "-5 min", "1.2.3 h", "999999999 days"] { #expect(parseTime(t) == nil, "\(t)") }
}

@Test func aTimeOutsideTheRangeIsRefusedAndTheHintSaysWhatFits() {
    let f = ValueField.lidCap
    #expect(f.parse("4 min") == nil && f.parse("5 min") == 300 && f.parse("7 days") == 604_800 && f.parse("8 days") == nil && f.parse("no limit") == 0)
    #expect(f.hint == "Type a time from 5 minutes to 7 days, like 45 min or 1h 30m, or “No limit”.")
    #expect(ValueField.batteryFloor.hint == "Type a number from 10 to 99, or “Only on the charger”.")
}

/// What the field shows can always be entered again, for every common value and many others.
@Test func whatAFieldShowsReadsBackTheSame() {
    let fields: [ValueField] = [.pauseLevel, .usageAlert, .batteryFloor, .lowPowerFloor, .lidCap, .background, .outage, .stayAwake, .grace(displayMins: 10, fallback: 120), .grace(displayMins: 0, fallback: 90)]
    for f in fields {
        let step = max(1, (f.range.upperBound - f.range.lowerBound) / 997)
        for v in Array(stride(from: f.range.lowerBound, through: f.range.upperBound, by: step)) + f.presets + f.named.map(\.value) + [f.range.upperBound] {
            #expect(f.parse(f.text(v)) == v, "\(f.text(v))")
        }
        for c in f.choices { #expect(f.parse(c) != nil, "\(c)") }
    }
}

@Test func theTimeForBackgroundCommandsIsYourOwn() {
    let d = scratchDefaults()
    #expect(AppSettings(defaults: d).backgroundLimit == 7200)
    let f = ValueField.background
    #expect(f.parse("3h 15m") == 11700 && f.parse("off") == 0 && f.parse("0") == 0 && f.parse("no limit") == -1 && f.parse("1 min") == nil)
    AppSettings(defaults: d).backgroundLimit = 11700
    #expect(AppSettings(defaults: d).backgroundLimit == 11700)
    for (saved, read) in [(-1, -1), (0, 0), (-7, 0), (10, 300), (99_999_999, 7 * 86400)] { d.set(saved, forKey: "backgroundLimit"); #expect(AppSettings(defaults: d).backgroundLimit == read) }
}

@Test func theWaitCanFollowTheDisplay() {
    #expect(ValueField.grace(displayMins: 10, fallback: 120).text(-1) == "Same as the display (10 minutes)")
    #expect(ValueField.grace(displayMins: 0, fallback: 120).text(-1) == "Same as the display (2 minutes)")
    #expect(ValueField.grace(displayMins: 10, fallback: 120).parse("same") == -1)
}

@Test func aLidLimitInHoursIsKeptAfterTheUpdate() {
    let d = scratchDefaults()
    d.set(4, forKey: "lidClosedCapHours")
    #expect(AppSettings(defaults: d).lidClosedCap == 4 * 3600)
    d.set(5400, forKey: "lidClosedCap")
    #expect(AppSettings(defaults: d).lidClosedCap == 5400)
}

@Test func aSavedValueThatMakesNoSenseIsBroughtIntoRange() {
    let d = scratchDefaults()
    d.set(250, forKey: "pauseAtSession"); d.set(-3, forKey: "pauseAtWeek"); d.set(400, forKey: "usageAlert"); d.set(2, forKey: "lowPowerFloor"); d.set(10, forKey: "lidClosedCap")
    let s = AppSettings(defaults: d)
    #expect(s.pauseAtSession == 99 && s.pauseAtWeek == 0 && s.usageAlert == 100 && s.lowPowerFloor == 5 && s.lidClosedCap == 300)
    #expect(ValueField.pauseLevel.clamped(0) == 0 && ValueField.batteryFloor.clamped(100) == 100 && ValueField.pauseLevel.clamped(87) == 87)
}

@Test func stayAwakeTakesAnyTimeUpToThirtyDays() {
    let f = ValueField.stayAwake
    #expect(f.parse("3h 20m") == 12_000 && f.parse("1 min") == 60 && f.parse("30 days") == Int(maxStayAwake))
    #expect(f.parse("off") == 0 && f.parse("Until I turn it off") == -1)
    #expect(f.parse("30 s") == nil && f.parse("31 days") == nil)
    #expect(f.text(-1) == "Until I turn it off" && f.text(0) == "Off")
}

@Test func daysAreTypedAsDays() {
    let f = ValueField.messagesDays
    #expect(f.parse("14") == 14 && f.parse("1 day") == 1 && f.parse("3 days") == 3 && f.parse("2 weeks") == 14 && f.parse("1 week") == 7 && f.parse("30d") == 30)
    #expect(f.parse("0") == nil && f.parse("366") == nil && f.parse("36h") == nil && f.parse("soon") == nil && f.parse("48h") == 2)
    #expect(f.text(14) == "14 days" && f.text(1) == "1 day" && f.choices == ["3 days", "7 days", "14 days", "30 days"] && f.clamped(9999) == 365)
    let d = scratchDefaults()
    #expect(AppSettings(defaults: d).messagesDays == 14 && AppSettings(defaults: d).messagesCount)
    d.set(-4, forKey: "messagesDays"); d.set(false, forKey: "messagesCount")
    #expect(AppSettings(defaults: d).messagesDays == 1 && !AppSettings(defaults: d).messagesCount)
}
