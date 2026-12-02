import SwiftUI

// FunNotch preset — the settings the preset needs, as KatiKati settings rows.
// FunNotch's own `SettingsPages`/`HomeLayoutEditor` (50 KB + 29 KB) are not
// ported: the grid is edited from the notch itself.

struct FunNotchSettingsRows: View {
    @AppStorage(FunNotchLayoutStore.contextEnabledKey) private var contextSwitching = false
    @AppStorage(FunNotchLayoutStore.contextKey) private var contextRaw = ""
    @AppStorage(FunNotchEarPreferences.peekKey) private var trackPeek = true
    @AppStorage(FunNotchScreenshotCatcher.enabledKey) private var catchScreenshots = false
    @AppStorage(FunNotchFocusBlocker.sitesEnabledKey) private var blockSites = false
    @AppStorage(FunNotchLayoutStore.gridKey) private var gridRaw = ""

    var body: some View {
        SettingsCard(
            Text("FunNotch"),
            note: Text("A composed grid that swaps for media, a meeting, a focus session or charging. Every tile reads a KatiKati service; nothing here starts a second one."),
            appearance: .quiet
        ) {
            SettingsToggleRow(Text("Context screens"), isOn: $contextSwitching)
                .help(Text("Shows a different grid while media plays, before a meeting, during a focus session, or while charging."))
            SettingsDivider()
            SettingsToggleRow(Text("Track sneak peek"), isOn: $trackPeek)
                .help(Text("Announces a track change in the closed notch, then gets out of the way."))
            SettingsDivider()
            SettingsToggleRow(Text("Catch screenshots on the shelf"), isOn: $catchScreenshots)
                .help(Text("While the FunNotch notch is open, a new screenshot lands on the shelf. Off by default; nothing is watched while the notch is closed."))
            SettingsDivider()
            SettingsToggleRow(Text("Block sites during focus"), isOn: $blockSites)
                .help(Text("Asks each running browser for its tabs over AppleScript and sends blocked hosts to a local page. No root, no hosts file, no extension."))
            SettingsDivider()
            SettingsRow(Text("Home grid")) {
                Button {
                    gridRaw = FunNotchGrid.default.encoded
                    contextRaw = ""
                } label: {
                    Text("Reset")
                }
            }
            SettingsRow(Text("Ear widgets")) {
                Text(verbatim: "\(FunNotchEarWidget.allCases.count)")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
