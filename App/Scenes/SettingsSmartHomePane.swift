import AppKit
import SwiftUI

/// HC-3: Settings › Smart Home — the one page where the notch's smart home surface is configured.
///
/// The notch draws it (the open `NotchSmartHomePage`, and the closed ear's `SmartHomeStatusPill`) and the
/// Side Deck opens the same plan, `SideDeckSmartHomeView`. Until this page existed the pages' only stored
/// switch, `SmartHomePillPreferences.enabledKey`, had no control anywhere: it defaulted off and only a
/// defaults write could turn it on. This pane writes that key, and it reads nothing else — no scan starts,
/// no provider connects and no light is touched from here.
struct SettingsSmartHomePane: View {
    /// The deck is `AppDelegate`'s, and this pane also compiles into the test target, so the one call that
    /// needs the app layer is injected by `SettingsWindowView` instead of named here.
    let onOpenDeck: () -> Void
    @AppStorage(SmartHomePillPreferences.enabledKey) private var showsClosedPill = false
    @AppStorage(SmartHomePillPreferences.actionKey) private var pillActionRaw = SmartHomeClosedPillAction.togglePrimaryLight.rawValue
    @AppStorage(SmartHomeOfflineAlertPreferences.enabledKey) private var offlineAlerts = false

    var body: some View {
        SettingsCard(Text("Smart Home")) {
            SettingsToggleRow(Text("Closed-Notch Pill"), isOn: $showsClosedPill)
            if showsClosedPill {
                SettingsDivider()
                SettingsPickerRow(Text("Pill Tap Action"), selection: $pillActionRaw) {
                    Text(String(localized: "Toggle Primary Light")).tag(SmartHomeClosedPillAction.togglePrimaryLight.rawValue)
                    Text(String(localized: "Run Cozy Scene")).tag(SmartHomeClosedPillAction.runCozyScene.rawValue)
                    Text(String(localized: "All Off")).tag(SmartHomeClosedPillAction.allOff.rawValue)
                    Text(String(localized: "Open Home Page")).tag(SmartHomeClosedPillAction.openHomePage.rawValue)
                }
            }
            SettingsDivider()
            // A banner is opt-in. The notifier is started by the home surfaces, which are also the
            // only time the store polls, so this switch alone never opens a socket.
            SettingsToggleRow(Text("Notifications"), isOn: $offlineAlerts)
            SettingsDivider()
            // The plan editor is the deck's: this page never draws a second one.
            SettingsButtonRow(Text("Edit"), action: onOpenDeck)
        }
    }
}
