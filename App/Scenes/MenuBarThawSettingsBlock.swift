import AppKit
import SwiftUI

/// TH-4 — the Menu Bar & Thaw page.
///
/// The page shows only what works today: the notch-safe lanes (TH-2), which place KatiKati's own
/// status items, plus the bridge to an installed Thaw app (TH-3b). Reveal triggers, rehide policy and
/// Zen mode live in `MenuBarThawPlan` as a tested model, but nothing reads them yet, so they are not
/// drawn: a switch that changes nothing is worse than a missing one.
///
/// It follows `Docs/SETTINGS.md`: cards only, one row type, no page-made insets. Nothing here polls:
/// availability and the lane readout are read when the page appears, when a control changes and when a
/// display changes.
struct MenuBarThawSettingsBlock: View {
    @State private var plan = MenuBarThawStore().load()
    @State private var availability: ThawAvailability = .notInstalled
    @State private var laneSummary = "—"

    private var store: MenuBarThawStore { MenuBarThawStore() }

    var body: some View {
        SettingsCard(Text("Notch clearance")) {
            SettingsToggleRow(
                Text("Keep items clear of the notch"),
                isOn: Binding(get: { plan.keepItemsClearOfNotch }, set: { plan.keepItemsClearOfNotch = $0; persist() })
            )
            SettingsDivider()
            SettingsSliderRow(
                Text("Clearance"),
                value: plan.notchClearance,
                range: 8...48,
                step: 1,
                valueText: "\(Int(plan.notchClearance)) pt"
            ) { value in
                plan.notchClearance = value
                persist()
            }
            SettingsDivider()
            // The two lanes this display leaves free, in points. A number row rather than a paragraph:
            // the value is the proof, and it changes when the notch, the island or the app menus change.
            SettingsRow(Text("Notch")) {
                Text(laneSummary)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }

        SettingsCard(Text("Groups & Profiles")) {
            // Groups, profile bindings and bar styling are Thaw's own editors; this page links to them
            // instead of growing a second copy that could disagree (Docs/SETTINGS.md rule 6).
            SettingsButtonRow(Text("Open Thaw Settings")) {
                ThawBridge.perform(.openSettings)
            }
        }

        SettingsCard(Text("Thaw app")) {
            SettingsButtonRow(Text("Show hidden items")) {
                ThawBridge.perform(.toggleHidden)
            }
            SettingsDivider()
            SettingsButtonRow(availability.isInstalled ? Text("Open Settings") : Text("Install")) {
                if availability.isInstalled {
                    ThawBridge.perform(.openSettings)
                } else {
                    ThawBridge.openDownloadPage()
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshLane()
        }
    }

    private func persist() {
        store.save(plan)
        refreshLane()
    }

    private func refresh() {
        availability = ThawBridge.availability()
        refreshLane()
    }

    /// Reads the live lanes once. No timer: the readout is refreshed on appear, on a control change and
    /// on a display change, which are the only moments the numbers can move.
    private func refreshLane() {
        guard let screen = NSScreen.main else {
            laneSummary = "—"
            return
        }
        let clearance = plan.keepItemsClearOfNotch ? plan.notchClearance : 0
        let zone = MenuBarLaneProbe.zone(on: screen, clearance: clearance)
        let left = zone.leftLane.map { Int($0.width.rounded()) }
        let right = zone.rightLane.map { Int($0.width.rounded()) }
        laneSummary = "\(left.map(String.init) ?? "—") pt  ·  \(right.map(String.init) ?? "—") pt"
    }
}
