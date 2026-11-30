import SwiftUI

/// Experimental settings consolidated into one dedicated tab: undocumented / private macOS surfaces
/// (`Mission Control` overview overlay, `Lock Screen Card`, and `Album Art Wallpaper`) plus safety controls.
struct ExperimentalSettingsBlock: View {
    @ObservedObject var tabState: SettingsTabState

    @AppStorage(MusicSurfaceConfig.wallpaperEnabledKey) private var wallpaperEnabled = false
    @AppStorage(MusicSurfaceConfig.wallpaperClassicKey) private var wallpaperClassic = true
    @AppStorage(MusicSurfaceConfig.wallpaperAnimatedKey) private var wallpaperAnimated = false

    var body: some View {
        SettingsCard(
            Text("Album Art Wallpaper")
        ) {
            SettingsToggleRow(
                Text("Album Art Wallpaper"),
                isOn: Binding(
                    get: { wallpaperEnabled },
                    set: { on in
                        wallpaperEnabled = on
                        if on {
                            MusicWallpaperController.shared.start(service: DesktopWidgetServices.nowPlaying)
                        } else {
                            MusicWallpaperController.shared.stop()
                        }
                        MusicSurfaceConfig.notifyChange()
                    }
                ),
                note: Text("Draws full-screen album art on the desktop wallpaper layer.")
            )
            if wallpaperEnabled {
                SettingsDivider()
                SettingsToggleRow(
                    Text("Classic Static Backdrop"),
                    isOn: Binding(
                        get: { wallpaperClassic },
                        set: { on in
                            wallpaperClassic = on
                            MusicSurfaceConfig.notifyChange()
                        }
                    ),
                    note: Text("One cached frame per track, no timers — no idle CPU.")
                )
                SettingsDivider()
                SettingsToggleRow(
                    Text("Animated Album Art"),
                    isOn: Binding(
                        get: { wallpaperAnimated },
                        set: { on in
                            wallpaperAnimated = on
                            MusicSurfaceConfig.notifyChange()
                        }
                    ),
                    note: Text("Slides and zooms the art on a slow loop while playing.")
                )
            }
            SettingsDivider()
            SettingsRow(Text("Desktop & Music Styles")) {
                Button("Open Music") { tabState.selected = .music }
                    .buttonStyle(SettingsGelButtonStyle())
            }
        }

    }
}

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
        MusicSurfaceConfig.resetExperimentalPreferences()
        MusicWallpaperController.shared.stop()
        LockScreenMusicCardController.shared.refresh()
        MusicSurfaceConfig.notifyChange()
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
