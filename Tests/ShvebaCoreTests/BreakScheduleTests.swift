import Testing
@testable import ShvebaCore

private let minute = 60.0

private func schedule(after minutes: Double = 0) -> BreakSchedule {
    var schedule = BreakSchedule(eyeInterval: 20 * minute, standInterval: 90 * minute)
    for _ in 0..<Int(minutes) { schedule.advance(by: minute, idle: 0) }
    return schedule
}

@Test func eyeBreakIsDueAfterTwentyMinutes() {
    #expect(schedule(after: 19).due == nil)
    #expect(schedule(after: 20).due == .eyes)
}

@Test func aWorkingStretchGivesFourEyeBreaksThenAStandBreak() {
    var s = schedule(), shown: [String] = []
    for m in 1...90 {
        s.advance(by: minute, idle: 0)
        if let kind = s.due { shown.append("\(kind.rawValue)@\(m)"); s.finish(kind) }
    }
    #expect(shown == ["eyes@20", "eyes@40", "eyes@60", "eyes@80", "stand@90"])
    #expect(s.remaining(until: .eyes) == 20 * minute)
    #expect(s.remaining(until: .stand) == 90 * minute)
}

@Test func eyeBreakFoldsIntoANearbyStandBreak() {
    var s = BreakSchedule(eyeInterval: 20 * minute, standInterval: 21 * minute)
    for _ in 0..<20 { s.advance(by: minute, idle: 0) }
    #expect(s.due == nil)
    #expect(s.untilNextBreak == minute)
    s.advance(by: minute, idle: 0)
    #expect(s.due == .stand)
}

@Test func idleTimeIsNotCounted() {
    var s = schedule(after: 10)
    s.advance(by: minute, idle: 3 * minute)
    #expect(s.remaining(until: .eyes) == 10 * minute)
}

@Test func beingAwayOrAsleepRestartsBothTimers() {
    var idle = schedule(after: 15), asleep = schedule(after: 15)
    idle.advance(by: 10, idle: 5 * minute)
    asleep.advance(by: 60 * minute, idle: 0)
    for s in [idle, asleep] {
        #expect(s.remaining(until: .eyes) == 20 * minute)
        #expect(s.remaining(until: .stand) == 90 * minute)
    }
}

@Test(arguments: BreakKind.allCases) func snoozeBringsTheSameBreakBack(kind: BreakKind) {
    var s = BreakSchedule(eyeInterval: 20 * minute, standInterval: 90 * minute)
    s.snooze(kind, for: 5 * minute)
    #expect(s.due == nil)
    for _ in 0..<5 { s.advance(by: minute, idle: 0) }
    #expect(s.due == kind)
}
