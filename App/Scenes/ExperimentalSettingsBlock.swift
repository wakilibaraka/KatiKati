import SwiftUI

struct ExperimentalResetCard: View {
    @ObservedObject var store: AppSettingsStore
    @State private var asksToReset = false

    var body: some View {
        SettingsCard {
            Label("Mac updates can interrupt these features.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
            SettingsButtonRow(Text("Reset Experimental Defaults")) { asksToReset = true }
        }
        .confirmationDialog(Text("Reset Experimental Defaults"), isPresented: $asksToReset) {
            Button("Reset", role: .destructive, action: reset)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func reset() {
        MissionControlSettings.setEnabled(false)
        MissionControlSettings.save(MissionControlConfiguration())
        NotificationCenter.default.post(name: MissionControlSettings.changedNotification, object: nil)
        store.setDockLayeringMode(.alwaysOnTop)
        store.setDockSkyLightReinforcement(true)
        store.setDockAppleScriptFallback(false)
        store.setDockWingTelemetryIOHIDEnabled(false)
        store.setLauncherPinch(false)
        NotificationMoveService.shared.resetPlacementSettings()
        GestureDispatcher.shared.resetSettings()
    }
}

struct ExperimentalLabsSettingsBlock: View {
    @ObservedObject var store: AppSettingsStore

    var body: some View {
        SettingsCard {
            SettingsToggleRow(Text("Apple Silicon Thermal Sensors (IOHID)"), isOn: Binding(
                get: { store.dockWingTelemetryIOHIDEnabled },
                set: store.setDockWingTelemetryIOHIDEnabled
            ))
        }
    }
}
