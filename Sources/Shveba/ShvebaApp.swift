import SwiftUI

@main
struct ShvebaApp: App {
    private let preferences: Preferences
    private let engine: BreakEngine

    init() {
        #if SNAPSHOT
        Snapshot.runIfRequested()
        #endif
        preferences = Preferences()
        engine = BreakEngine(preferences: preferences)
        #if SNAPSHOT
        Snapshot.clickMenuBarItemIfRequested(engine)
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(preferences: preferences, engine: engine)
        } label: {
            Image(systemName: preferences.isEnabled && !engine.isPaused && engine.busy == nil ? "drop.fill" : "drop")
                .accessibilityLabel("Shveba")
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView(preferences: preferences, engine: engine) }
    }
}
