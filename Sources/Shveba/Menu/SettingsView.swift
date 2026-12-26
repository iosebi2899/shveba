import ServiceManagement
import ShvebaCore
import SwiftUI

/// `@State` is a macro whose plugin ships only with Xcode. This names the property wrapper behind it,
/// which also builds with the Command Line Tools.
typealias ViewState = SwiftUI.State

struct SettingsView: View {
    @Bindable var preferences: Preferences
    let engine: BreakEngine
    @ViewState private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @ViewState private var loginError: String?

    var body: some View {
        Form {
            Section("Look Away") {
                Picker("Every", selection: $preferences.eyeMinutes) { options([10, 15, 20, 25, 30, 45, 60], preferences.eyeMinutes, minutes) }
                Picker("For", selection: $preferences.eyeSeconds) { options([10, 20, 30, 45, 60], preferences.eyeSeconds, seconds) }
            }
            Section("Stand Up") {
                Picker("Every", selection: $preferences.standMinutes) { options([30, 45, 60, 75, 90, 120], preferences.standMinutes, minutes) }
                Picker("For", selection: $preferences.standSeconds) { options([60, 90, 120, 180, 300, 600], preferences.standSeconds, seconds) }
            }
            Section("Break Screen") {
                Picker("Background", selection: $preferences.backdrop) { ForEach(Backdrop.allCases) { Text($0.title) } }
                Picker("Clock", selection: $preferences.clockFace) { ForEach(ClockFace.allCases) { Text($0.title) } }
                Toggle("Eye facts", isOn: $preferences.showsFacts)
                Toggle("Rain on the glass", isOn: $preferences.showsRain)
                Toggle("Water drop sounds", isOn: $preferences.playsSound)
                LabeledContent("Preview") {
                    ForEach(BreakKind.allCases, id: \.self) { kind in
                        Button(kind.name) { engine.startBreak(kind) }
                    }
                }
            }
            Section("Pause Automatically") {
                Toggle(isOn: $preferences.pausesForCalls) {
                    Text("During calls")
                    Text("FaceTime, phone, Slack, browser and any other call.")
                }
                Toggle(isOn: $preferences.pausesForSharing) {
                    Text("While the screen is shared or recorded")
                    Text("The timers carry on where they stopped.")
                }
            }
            Section("General") {
                Picker("Snooze for", selection: $preferences.snoozeMinutes) { options([2, 5, 10, 15], preferences.snoozeMinutes, minutes) }
                Toggle(isOn: $opensAtLogin) {
                    Text("Open at login")
                    if let loginError { Text(loginError).foregroundStyle(.red) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: [preferences.eyeMinutes, preferences.standMinutes]) { engine.update() }
        .onChange(of: [preferences.pausesForCalls, preferences.pausesForSharing]) { engine.update() }
        .onChange(of: opensAtLogin) { _, isOn in setLoginItem(isOn) }
    }

    private func options(_ values: [Int], _ current: Int, _ label: @escaping (Int) -> String) -> some View {
        ForEach(Set(values + [current]).sorted(), id: \.self) { Text(label($0)).tag($0) }
    }

    private func minutes(_ value: Int) -> String {
        Duration.seconds(value * 60).formatted(.units(allowed: [.minutes], width: .wide))
    }

    private func seconds(_ value: Int) -> String {
        Duration.seconds(value).formatted(.units(allowed: value < 120 ? Set([.seconds]) : Set([.minutes]), width: .wide))
    }

    private func setLoginItem(_ isOn: Bool) {
        guard isOn != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
