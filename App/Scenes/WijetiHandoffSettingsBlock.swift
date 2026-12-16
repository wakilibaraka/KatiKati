import Combine
import SwiftUI

/// Settings › Advanced › Wijeti Companion: a slim status card. The surface switches are gone —
/// Wijeti owns wallpaper, lock screen and desktop feature widgets permanently.
struct WijetiCompanionCard: View {
    @State private var connection: BridgeConnectionState = .off

    private var statusText: String {
        switch connection {
        case .connected: return "Connected"
        case .degraded: return "Degraded — snapshot is stale"
        case .off: return "Off"
        }
    }

    var body: some View {
        SettingsCard(Text(verbatim: "Wijeti Companion")) {
            SettingsRow(Text(verbatim: "Wijeti")) {
                Text(verbatim: statusText)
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
        .task {
            while !Task.isCancelled {
                refreshConnection()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BridgeContract.wijetiChanged)) { _ in
            refreshConnection()
        }
    }

    @MainActor
    private func refreshConnection() {
        connection = WijetiBridgeService.shared.connectionState()
    }
}
