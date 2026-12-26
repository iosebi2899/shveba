import AppKit
import Observation
import ShvebaCore

/// Drives the schedule from real time and input activity, and starts breaks.
@Observable
final class BreakEngine {
    private(set) var schedule: BreakSchedule
    private(set) var pausedUntil: Date?
    private(set) var activeBreak: BreakKind?
    /// Set while a call or screen sharing keeps the timers paused.
    private(set) var busy: BusyReason?

    @ObservationIgnored let preferences: Preferences
    @ObservationIgnored let presenter: BreakPresenter
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastUpdate = Date.now
    #if SNAPSHOT
    @ObservationIgnored private(set) var updateCount = 0
    #endif

    init(preferences: Preferences) {
        self.preferences = preferences
        presenter = BreakPresenter(preferences: preferences)
        schedule = BreakSchedule(
            eyeInterval: TimeInterval(preferences.eyeMinutes * 60),
            standInterval: TimeInterval(preferences.standMinutes * 60))
        update()
    }

    var isPaused: Bool { pausedUntil != nil }

    func startBreak(_ kind: BreakKind) {
        guard activeBreak == nil else { return }
        activeBreak = kind
        presenter.present(kind) { [weak self] outcome in self?.finish(kind, outcome) }
        sleep(for: 1)
    }

    func pause(for duration: TimeInterval) {
        pausedUntil = .now + duration
        update()
    }

    func resume() {
        pausedUntil = nil
        update()
    }

    /// Brings the schedule up to date, then sleeps until the next moment that matters.
    func update() {
        #if SNAPSHOT
        updateCount += 1
        #endif
        let now = Date.now
        let elapsed = now.timeIntervalSince(lastUpdate)
        lastUpdate = now

        schedule.eyeInterval = TimeInterval(preferences.eyeMinutes * 60)
        schedule.standInterval = TimeInterval(preferences.standMinutes * 60)
        if let until = pausedUntil, now >= until { pausedUntil = nil }

        busy = preferences.isEnabled
            ? BusyDetector.reason(calls: preferences.pausesForCalls, sharing: preferences.pausesForSharing) : nil

        var wait = 15.0
        if activeBreak != nil {
            // Answering a call or starting to share takes the break off the screen at once.
            if busy != nil { presenter.cancel() }
            wait = 1
        } else if preferences.isEnabled, pausedUntil == nil, busy == nil {
            schedule.advance(by: elapsed, idle: Self.secondsSinceInput)
            if let kind = schedule.due {
                startBreak(kind)
                wait = 1
            } else {
                wait = min(wait, max(0.5, schedule.untilNextBreak))
                if schedule.untilNextBreak < 20 { WaterResources.preload() }
            }
        }
        sleep(for: wait)
    }

    private func finish(_ kind: BreakKind, _ outcome: BreakOutcome) {
        switch outcome {
        case .finished: schedule.finish(kind)
        case .snoozed: schedule.snooze(kind, for: TimeInterval(preferences.snoozeMinutes * 60))
        }
        activeBreak = nil
        lastUpdate = .now
        update()
    }

    private func sleep(for wait: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = wait * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static var secondsSinceInput: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
}
