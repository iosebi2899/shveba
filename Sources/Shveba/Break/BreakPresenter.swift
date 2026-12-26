import AppKit
import MetalKit
import Observation
import ShvebaCore
import SwiftUI

enum BreakOutcome { case finished, snoozed }

/// What the break screens show, shared by every display.
@Observable
final class BreakSession {
    let kind: BreakKind
    let duration: TimeInterval
    let snoozeMinutes: Int
    fileprivate(set) var remaining: TimeInterval
    fileprivate(set) var showsControls = false
    fileprivate(set) var fact: String?
    @ObservationIgnored fileprivate var end: (BreakOutcome) -> Void = { _ in }

    init(kind: BreakKind, duration: TimeInterval, snoozeMinutes: Int) {
        self.kind = kind
        self.duration = duration
        self.snoozeMinutes = snoozeMinutes
        remaining = duration
    }

    var progress: Double { 1 - remaining / duration }
    func skip() { end(.finished) }
    func snooze() { end(.snoozed) }
}

/// Covers every display with water for one break, then puts everything back.
final class BreakPresenter {
    private let preferences: Preferences
    private(set) var windows: [BreakWindow] = []
    private var renderers: [WaterRenderer] = []
    private var session: BreakSession?
    private var aerial: AerialVideo?
    private var interrupt: (() -> Void)?
    private var countdown: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(preferences: Preferences) { self.preferences = preferences }

    func present(_ kind: BreakKind, completion: @escaping @MainActor (BreakOutcome) -> Void) {
        let session = BreakSession(kind: kind, duration: preferences.duration(of: kind), snoozeMinutes: preferences.snoozeMinutes)
        if preferences.showsFacts { session.fact = EyeFacts.next() }
        self.session = session
        session.end = { [weak self] outcome in self?.leave(outcome, animated: true, completion) }
        interrupt = { [weak self] in self?.leave(.finished, animated: false, completion) }

        countdown = Task {
            // Without a GPU the break still happens, on a plain backdrop.
            let resources = try? await WaterResources.load()
            if let resources { await loadAerial(resources.device) }
            guard !Task.isCancelled else { return }
            openWindows(session, resources)
            observeInterruptions()
            if preferences.playsSound { DropSound.playStart() }
            await run(session)
            guard !Task.isCancelled else { return }
            if preferences.playsSound { DropSound.playEnd() }
            leave(.finished, animated: true, completion)
        }
    }

    /// Ends the break now, without the closing wave, and counts it as taken.
    func cancel() { interrupt?() }

    private func run(_ session: BreakSession) async {
        showClock(session)
        do {
            try await Task.sleep(for: .seconds(1.3))
            withAnimation(.smooth(duration: 0.9)) { session.showsControls = true }
            try await Task.sleep(for: .seconds(0.7))
            let clock = ContinuousClock(), start = clock.now
            for second in stride(from: 1, through: session.duration, by: 1) {
                try await clock.sleep(until: start + .seconds(second), tolerance: .milliseconds(20))
                session.remaining = session.duration - second
                // A long break has time for more than one.
                if session.fact != nil, second.truncatingRemainder(dividingBy: 20) == 0, session.remaining >= 10 {
                    withAnimation(.smooth(duration: 0.8)) { session.fact = EyeFacts.next() }
                }
                showClock(session)
            }
        } catch {}
    }

    private func showClock(_ session: BreakSession) {
        let text: String
        switch preferences.clockFace {
        case .countdown:
            let left = Int(session.remaining.rounded())
            text = String(format: "%d:%02d", left / 60, left % 60)
        case .time:
            text = Date.now.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()).filter { $0.isNumber || $0 == ":" }
        }
        for renderer in renderers { renderer.show(text) }
    }

    private func loadAerial(_ device: MTLDevice) async {
        guard preferences.backdrop == .wallpaper, let url = NSScreen.screens.lazy.compactMap(BackdropImage.aerial).first else { return }
        let video = await AerialVideo(url: url, device: device)
        if Task.isCancelled { video?.stop() } else { aerial = video }
    }

    private func openWindows(_ session: BreakSession, _ resources: WaterResources?) {
        let isStill = reducesMotion()
        for screen in NSScreen.screens {
            let size = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
            let renderer = resources.flatMap { resources in
                let video = aerial.flatMap { BackdropImage.aerial(for: screen) == nil ? nil : $0 }
                return (video?.poster ?? BackdropImage.make(preferences.backdrop, for: screen)).flatMap {
                    WaterRenderer(resources: resources, image: $0, video: video, pixels: size, isStill: isStill, isRaining: preferences.showsRain)
                }
            }
            if let renderer { renderers.append(renderer) }
            let window = BreakWindow(screen: screen, session: session, renderer: renderer, device: resources?.device, pixels: size)
            window.orderFrontRegardless()
            windows.append(window)
        }
        if !isStill, !ProcessInfo.processInfo.isLowPowerModeEnabled { aerial?.play() }
        let main = windows.first { $0.frame == NSScreen.main?.frame } ?? windows.first
        main?.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private func leave(_ outcome: BreakOutcome, animated: Bool, _ completion: @escaping @MainActor (BreakOutcome) -> Void) {
        guard let session else { return }
        self.session = nil
        interrupt = nil
        countdown?.cancel()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        withAnimation(.smooth(duration: 0.35)) { session.showsControls = false }
        for renderer in renderers { renderer.leave() }
        for window in windows { window.ignoresMouseEvents = true }

        Task {
            if animated { try? await Task.sleep(for: .seconds(Double(WaterRenderer.departure))) }
            for window in windows { window.tearDown() }
            windows = []
            renderers = []
            aerial?.stop()
            aerial = nil
            WaterResources.release()
            completion(outcome)
        }
    }

    /// Locking, sleeping or changing displays ends the break at once.
    private func observeInterruptions() {
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (.default, NSApplication.didChangeScreenParametersNotification),
        ]
        observers = events.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        }
    }
}

/// A panel above everything that takes the keyboard without making Shveba the active app,
/// so the app you were in has focus again the moment the break ends.
final class BreakWindow: NSPanel {
    private let session: BreakSession
    private let openedAt = Date.now
    private var water: MTKView?

    init(screen: NSScreen, session: BreakSession, renderer: WaterRenderer?, device: MTLDevice?, pixels: CGSize) {
        self.session = session
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = renderer == nil ? .black : .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)

        let content = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        if let renderer {
            let view = MTKView(frame: content.bounds, device: device)
            view.colorPixelFormat = .bgra8Unorm
            view.colorspace = renderer.colorSpace
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            view.layer?.isOpaque = false
            // Frames take a few milliseconds, so two buffers do, and at 5K each one is 59 MB.
            (view.layer as? CAMetalLayer)?.maximumDrawableCount = 2
            view.autoResizeDrawable = false
            view.drawableSize = pixels
            view.preferredFramesPerSecond = 60
            view.delegate = renderer
            content.addSubview(view)
            water = view
        }
        let overlay = NSHostingView(rootView: BreakView(session: session, showsCountdown: renderer == nil))
        overlay.frame = content.bounds
        content.addSubview(overlay)
        contentView = content
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Keys typed as the break arrives were meant for another app, so Esc works only after a moment.
        if event.keyCode == 53, Date.now.timeIntervalSince(openedAt) > 1.5 { session.skip() }
    }

    func tearDown() {
        water?.isPaused = true
        water?.delegate = nil
        orderOut(nil)
        contentView = nil
    }
}
