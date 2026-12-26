import Foundation

public enum BreakKind: String, Sendable, CaseIterable {
    case eyes, stand
}

/// The pure timing rules: how much screen time has built up, and which break is due.
/// It holds no clock of its own, so every rule can be tested without waiting.
public struct BreakSchedule: Sendable {
    /// An eye break this close to a stand break is folded into it, so two breaks never come back to back.
    public static let mergeWindow: TimeInterval = 2 * 60
    /// Without input for this long, screen time stops counting.
    public static let idleThreshold: TimeInterval = 2 * 60
    /// Away for this long counts as a rest, and both timers start again.
    public static let awayThreshold: TimeInterval = 5 * 60

    public var eyeInterval: TimeInterval
    public var standInterval: TimeInterval
    private var eyeElapsed: TimeInterval = 0
    private var standElapsed: TimeInterval = 0

    public init(eyeInterval: TimeInterval, standInterval: TimeInterval) {
        self.eyeInterval = eyeInterval
        self.standInterval = standInterval
    }

    public func interval(for kind: BreakKind) -> TimeInterval {
        kind == .eyes ? eyeInterval : standInterval
    }

    public func remaining(until kind: BreakKind) -> TimeInterval {
        max(0, interval(for: kind) - (kind == .eyes ? eyeElapsed : standElapsed))
    }

    public var due: BreakKind? {
        let stand = remaining(until: .stand)
        if stand <= 0 { return .stand }
        if remaining(until: .eyes) <= 0, stand > Self.mergeWindow { return .eyes }
        return nil
    }

    /// Time until the next break that will actually be shown.
    public var untilNextBreak: TimeInterval {
        let eyes = remaining(until: .eyes), stand = remaining(until: .stand)
        return stand - eyes <= Self.mergeWindow ? stand : eyes
    }

    /// Accounts for the time since the last update, given how long ago the last input was.
    public mutating func advance(by elapsed: TimeInterval, idle: TimeInterval) {
        if elapsed >= Self.awayThreshold || idle >= Self.awayThreshold {
            reset()
        } else if idle < Self.idleThreshold {
            eyeElapsed += max(0, elapsed)
            standElapsed += max(0, elapsed)
        }
    }

    /// A stand break rests the eyes as well, so it restarts both timers.
    public mutating func finish(_ kind: BreakKind) {
        eyeElapsed = 0
        if kind == .stand { standElapsed = 0 }
    }

    public mutating func snooze(_ kind: BreakKind, for delay: TimeInterval) {
        switch kind {
        case .eyes: eyeElapsed = eyeInterval - delay
        case .stand: standElapsed = standInterval - delay
        }
    }

    public mutating func reset() {
        eyeElapsed = 0
        standElapsed = 0
    }
}
