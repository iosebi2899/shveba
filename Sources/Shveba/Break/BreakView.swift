import ShvebaCore
import SwiftUI

extension BreakKind {
    var symbol: String { self == .eyes ? "eye" : "figure.walk" }
    var name: String { self == .eyes ? "Look Away" : "Stand Up" }

    var headline: String { self == .eyes ? "Look into the distance" : "Stand up and walk" }

    var detail: String {
        switch self {
        case .eyes:
            let distance = Locale.current.measurementSystem == .us ? "20 feet" : "6 meters"
            return "Rest your eyes on something \(distance) away"
        case .stand:
            return "Stretch, get some water, take a few steps"
        }
    }
}

private struct FactCard: View {
    let fact: String

    var body: some View {
        VStack(spacing: 8) {
            Text("Did you know?")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text(fact)
                .font(.system(size: 19, weight: .medium))
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .id(fact)
                .transition(.blurReplace)
        }
        .foregroundStyle(.white)
        .frame(width: 420)
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .accessibilityElement(children: .combine)
    }
}

/// The lock screen's layout: date on top, the clock below it (drawn in water), actions at the foot.
struct BreakView: View {
    let session: BreakSession
    /// Set only when Metal is unavailable and nothing else draws the clock.
    let showsCountdown: Bool

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack {
                if session.showsControls {
                    TimelineView(.everyMinute) { context in
                        Text("\(context.date, format: .dateTime.weekday(.wide).month(.wide).day())  \(context.date, format: .dateTime.hour().minute())")
                            .font(.system(size: height * 0.0225, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 1)
                    }
                    .position(x: proxy.size.width / 2, y: height * 0.118)
                    .transition(.blurReplace)

                    if showsCountdown {
                        Text(Duration.seconds(session.remaining), format: .time(pattern: .minuteSecond))
                            .font(.system(size: height * 0.2, weight: .semibold, design: .rounded))
                            .position(x: proxy.size.width / 2, y: height * 0.245)
                    }

                    if let fact = session.fact {
                        FactCard(fact: fact)
                            .position(x: proxy.size.width / 2, y: height * 0.53)
                            .transition(.blurReplace)
                    }

                    footer
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, height * 0.075)
                        .transition(.blurReplace.combined(with: .offset(y: 18)))
                }
            }
            .frame(width: proxy.size.width, height: height)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        // Only one display can have the keyboard, but the buttons work on all of them.
        .environment(\.appearsActive, true)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Image(systemName: session.kind.symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .glassEffect(.clear, in: .circle)
                .overlay {
                    Circle()
                        .trim(from: 0, to: 1 - session.progress)
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(-5)
                        .animation(.linear(duration: 1), value: session.progress)
                }
                .padding(.bottom, 22)
                .accessibilityHidden(true)

            Text(session.kind.headline)
                .font(.system(size: 24, weight: .semibold))
            Text(session.kind.detail)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .padding(.top, 5)

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button { session.snooze() } label: {
                        Text("Snooze \(session.snoozeMinutes) min").frame(minWidth: 96)
                    }
                    Button { session.skip() } label: {
                        Text("Skip").frame(minWidth: 96)
                    }
                    .help("Esc")
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
            }
            .padding(.top, 26)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.22), radius: 10, y: 1)
    }
}
