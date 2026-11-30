import SwiftUI

/// Settings › Dock Layout › Wijeti presets: the catalog, one row per preset.
///
/// The row and the `wijeti://add-widget` URL both go through `WijetiWidgetInstaller`, so what a row
/// adds is by construction what the URL adds.
struct WijetiPresetSettingsBlock: View {
    @ObservedObject private var manager = DesktopCanvasManager.shared
    @State private var refused = false

    var body: some View {
        SettingsCard(Text("Wijeti presets")) {
            ForEach(Array(WijetiWidgetPresetCatalog.all.enumerated()), id: \.element.id) { index, preset in
                if index > 0 { SettingsDivider() }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(preset.title) · \(preset.styleName)")
                            .font(.system(size: 12, weight: .medium))
                        Text(verbatim: preset.id)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button(String(localized: "Add")) {
                        refused = !WijetiWidgetInstaller.install(preset)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if refused {
                SettingsDivider()
                Text("Desktop widgets belong to Wijeti right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
