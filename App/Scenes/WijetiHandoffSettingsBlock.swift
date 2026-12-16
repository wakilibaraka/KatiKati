import SwiftUI

/// Settings › Advanced › Wijeti Companion: a slim status card. The surface switches are gone —
/// Wijeti owns wallpaper, lock screen and desktop feature widgets permanently.
struct WijetiCompanionCard: View {
    @State private var bridgeRunning = false

    var body: some View {
        SettingsCard(Text(verbatim: "Wijeti Companion")) {
            SettingsRow(Text(verbatim: "Wijeti")) {
                Text(verbatim: bridgeRunning ? "Connected" : "Not connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SettingsDivider()
            Text(verbatim: "Wijeti paints the wallpaper, lock screen and desktop widgets. KatiKati keeps Dock II, SideDeck, Edge Bar, Notch and folder boxes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsDivider()
            SettingsRow(Text(verbatim: "Companion App")) {
                Button {
                    if let url = URL(string: "wijeti://library") { NSWorkspace.shared.open(url) }
                } label: {
                    Text(verbatim: "Open Wijeti")
                }
                .buttonStyle(SettingsGelButtonStyle())
            }
        }
        .onAppear { bridgeRunning = WijetiBridgeService.shared.wijetiStatus() == .running }
    }
}
