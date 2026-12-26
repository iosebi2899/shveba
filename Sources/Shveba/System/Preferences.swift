import Foundation
import Observation
import ShvebaCore

enum Backdrop: String, CaseIterable, Identifiable {
    case wallpaper, lagoon, dusk
    var id: Self { self }
    var title: String {
        switch self {
        case .wallpaper: "My Wallpaper"
        case .lagoon: "Lagoon"
        case .dusk: "Dusk"
        }
    }
}

enum ClockFace: String, CaseIterable, Identifiable {
    case countdown, time
    var id: Self { self }
    var title: String { self == .countdown ? "Countdown" : "Time of Day" }
}

@Observable
final class Preferences {
    @ObservationIgnored private let defaults = UserDefaults.standard

    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: "isEnabled") } }
    var eyeMinutes: Int { didSet { defaults.set(eyeMinutes, forKey: "eyeMinutes") } }
    var eyeSeconds: Int { didSet { defaults.set(eyeSeconds, forKey: "eyeSeconds") } }
    var standMinutes: Int { didSet { defaults.set(standMinutes, forKey: "standMinutes") } }
    var standSeconds: Int { didSet { defaults.set(standSeconds, forKey: "standSeconds") } }
    var snoozeMinutes: Int { didSet { defaults.set(snoozeMinutes, forKey: "snoozeMinutes") } }
    var pausesForCalls: Bool { didSet { defaults.set(pausesForCalls, forKey: "pausesForCalls") } }
    var pausesForSharing: Bool { didSet { defaults.set(pausesForSharing, forKey: "pausesForSharing") } }
    var showsFacts: Bool { didSet { defaults.set(showsFacts, forKey: "showsFacts") } }
    var showsRain: Bool { didSet { defaults.set(showsRain, forKey: "showsRain") } }
    var playsSound: Bool { didSet { defaults.set(playsSound, forKey: "playsSound") } }
    var backdrop: Backdrop { didSet { defaults.set(backdrop.rawValue, forKey: "backdrop") } }
    var clockFace: ClockFace { didSet { defaults.set(clockFace.rawValue, forKey: "clockFace") } }

    init() {
        defaults.register(defaults: [
            "isEnabled": true, "eyeMinutes": 20, "eyeSeconds": 20, "standMinutes": 90, "standSeconds": 120,
            "snoozeMinutes": 5, "pausesForCalls": true, "pausesForSharing": true, "playsSound": true,
            "showsFacts": true, "showsRain": false,
        ])
        isEnabled = defaults.bool(forKey: "isEnabled")
        eyeMinutes = max(1, defaults.integer(forKey: "eyeMinutes"))
        eyeSeconds = max(5, defaults.integer(forKey: "eyeSeconds"))
        standMinutes = max(1, defaults.integer(forKey: "standMinutes"))
        standSeconds = max(5, defaults.integer(forKey: "standSeconds"))
        snoozeMinutes = max(1, defaults.integer(forKey: "snoozeMinutes"))
        pausesForCalls = defaults.bool(forKey: "pausesForCalls")
        pausesForSharing = defaults.bool(forKey: "pausesForSharing")
        showsFacts = defaults.bool(forKey: "showsFacts")
        showsRain = defaults.bool(forKey: "showsRain")
        playsSound = defaults.bool(forKey: "playsSound")
        backdrop = Backdrop(rawValue: defaults.string(forKey: "backdrop") ?? "") ?? .wallpaper
        clockFace = ClockFace(rawValue: defaults.string(forKey: "clockFace") ?? "") ?? .countdown
    }

    func duration(of kind: BreakKind) -> TimeInterval {
        TimeInterval(kind == .eyes ? eyeSeconds : standSeconds)
    }
}
