import ShvebaCore
import SwiftUI

struct MenuPanel: View {
    @Bindable var preferences: Preferences
    let engine: BreakEngine
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @ViewState private var isOnScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Shveba").font(.headline)
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Reminders", isOn: $preferences.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(BreakKind.allCases, id: \.self) { kind in
                        BreakTile(kind: kind, remaining: engine.schedule.remaining(until: kind), interval: engine.schedule.interval(for: kind)) {
                            dismiss()
                            engine.startBreak(kind)
                        }
                    }
                }
            }
            .opacity(isRunning ? 1 : 0.5)

            HStack(spacing: 8) {
                if engine.isPaused {
                    Button("Resume", systemImage: "play.fill") { engine.resume() }
                } else {
                    Menu("Pause", systemImage: "pause.fill") {
                        Button("For 30 Minutes") { engine.pause(for: 30 * 60) }
                        Button("For 1 Hour") { engine.pause(for: 60 * 60) }
                        Button("Until Tomorrow") { engine.pause(for: Self.untilTomorrow) }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(!preferences.isEnabled)
                }
                Spacer()
                Button("Settings", systemImage: "gearshape") {
                    dismiss()
                    NSApp.activate()
                    openSettings()
                }
                .labelStyle(.iconOnly)
                .help("Settings")
                Button("Quit Shveba", systemImage: "power") { NSApp.terminate(nil) }
                    .labelStyle(.iconOnly)
                    .help("Quit Shveba")
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(16)
        .frame(width: 304)
        .onChange(of: preferences.isEnabled) { engine.update() }
        .background(VisibilityReader(isVisible: $isOnScreen))
        .task(id: isOnScreen) {
            // SwiftUI can keep a closed panel alive, so the countdown refreshes only while it can be seen.
            while isOnScreen, !Task.isCancelled {
                engine.update()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var isRunning: Bool { preferences.isEnabled && !engine.isPaused && engine.busy == nil }

    private var status: String {
        if !preferences.isEnabled { return "Reminders are off" }
        if let until = engine.pausedUntil { return "Paused until \(until.formatted(date: .omitted, time: .shortened))" }
        switch engine.busy {
        case .call: return "Paused during your call"
        case .screenSharing: return "Paused while your screen is shared"
        case nil: break
        }
        return "Take it easy on your eyes"
    }

    private static var untilTomorrow: TimeInterval {
        let calendar = Calendar.current
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: .now)!).timeIntervalSinceNow
    }
}

/// Reports whether the window around it is on screen.
private struct VisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Reader { Reader { isVisible = $0 } }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        private let report: (Bool) -> Void

        init(report: @escaping (Bool) -> Void) {
            self.report = report
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used from a nib") }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let newWindow else { return }
            center.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }

        override func viewDidMoveToWindow() { DispatchQueue.main.async { self.visibilityChanged() } }

        @objc private func visibilityChanged() { report(window?.occlusionState.contains(.visible) ?? false) }
    }
}

private struct BreakTile: View {
    let kind: BreakKind
    let remaining: TimeInterval
    let interval: TimeInterval
    let start: () -> Void

    var body: some View {
        Button(action: start) {
            VStack(spacing: 9) {
                ZStack {
                    Circle().stroke(.primary.opacity(0.10), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: remaining / interval)
                        .stroke(tint.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: kind.symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(tint)
                }
                .frame(width: 58, height: 58)
                VStack(spacing: 1) {
                    Text(kind.name).font(.subheadline.weight(.semibold))
                    Text(label).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.smooth, value: label)
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        .help("Start now")
        .accessibilityLabel("\(kind.name), in \(label)")
        .accessibilityHint("Starts this break now")
    }

    private var tint: Color { kind == .eyes ? .cyan : .mint }

    private var label: String {
        let seconds = Int(remaining.rounded(.up))
        return seconds < 60 ? "\(seconds) sec" : "\((seconds + 59) / 60) min"
    }
}
