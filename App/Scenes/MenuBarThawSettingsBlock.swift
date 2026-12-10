import AppKit
import SwiftUI

/// TH-4 — the Menu Bar & Thaw page.
///
/// The page shows only what works today: the notch-safe lanes (TH-2), which place KatiKati's own
/// status items, plus the bridge to an installed Thaw app (TH-3b). Reveal triggers, rehide policy and
/// Zen mode live in `MenuBarThawPlan` as a tested model, but nothing reads them yet, so they are not
/// drawn: a switch that changes nothing is worse than a missing one.
///
/// Every row here tells the truth about the state behind it. When the display leaves no lane the
/// toggle says so on its own row, and the readings stay reachable in Settings instead of disappearing
/// with the status items. When Thaw is missing the page offers the install, and no row pretends to
/// have done something (`ThawBridge.perform` fails closed and returns `false`).
///
/// It follows `Docs/SETTINGS.md`: cards only, one row type, no page-made insets. Nothing here polls:
/// availability and the lane readout are read when the page appears, when a control changes and when a
/// display changes.
struct MenuBarThawSettingsBlock: View {
    @State private var plan = MenuBarThawStore().load()
    @State private var availability: ThawAvailability = .notInstalled
    @State private var leftLane = "—"
    @State private var rightLane = "—"
    @State private var hasLaneRoom = true

    private var store: MenuBarThawStore { MenuBarThawStore() }

    var body: some View {
        // A `Group` so the page's own `onAppear` and display observer can attach to one result; the
        // cards still render straight into the page's stack (rule 2).
        Group {
            notchCard
            if availability.isInstalled {
                installedCards
            } else {
                installCard
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshLane()
        }
    }

    private var notchCard: some View {
        SettingsCard(Text("Notch clearance")) {
            SettingsToggleRow(
                Text("Keep items clear of the notch"),
                isOn: Binding(get: { plan.keepItemsClearOfNotch }, set: { plan.keepItemsClearOfNotch = $0; persist() }),
                // Rule 7: when the bar has no room for an item, the switch says so where it is set.
                note: hasLaneRoom ? nil : Text("No room for a menu bar item beside the notch on this display.")
            )
            SettingsDivider()
            SettingsSliderRow(
                Text("Clearance"),
                value: plan.resolvedClearance,
                range: MenuBarThawSettings.clearanceRange,
                step: 1,
                valueText: "\(Int(plan.resolvedClearance)) pt"
            ) { value in
                plan.setNotchClearance(value)
                persist()
            }
            SettingsDivider()
            // Two labelled numbers rather than one unlabelled pair: the value is the proof, and the
            // label says which side of the notch it belongs to.
            SettingsRow(Text("Left lane")) { laneText(leftLane) }
            SettingsDivider()
            SettingsRow(Text("Right lane")) { laneText(rightLane) }
            if !hasLaneRoom {
                SettingsDivider()
                // The status items are gone on this display, but the readings are not lost: the same
                // numbers are listed in Settings. Without this row the feature would leave with its
                // only entry point.
                SettingsButtonRow(Text("Readings in Settings")) {
                    AppDelegate.shared?.openSettings(selecting: .statusAudioDrives)
                }
            }
        }
    }

    @ViewBuilder
    private var installedCards: some View {
        SettingsCard(Text("Groups & Profiles")) {
            // Groups, profile bindings and bar styling are Thaw's own editors; this page links to
            // them instead of growing a second copy that could disagree (Docs/SETTINGS.md rule 6).
            SettingsButtonRow(Text("Open Thaw Settings")) {
                ThawBridge.perform(.openSettings)
            }
        }

        SettingsCard(Text("Thaw app")) {
            SettingsButtonRow(Text("Show hidden items")) {
                ThawBridge.perform(.toggleHidden)
            }
        }
    }

    private var installCard: some View {
        // One row for the missing app, not two that each pretend to work. Nothing here calls a
        // `thaw://` URL, because there is nothing to open it, and the row says what is missing.
        SettingsCard(Text("Thaw app")) {
            SettingsButtonRow(
                Text("Install Thaw"),
                note: Text("Hiding and revealing items needs the Thaw app.")
            ) {
                ThawBridge.openDownloadPage()
            }
        }
    }

    private func laneText(_ width: String) -> some View {
        Text(width)
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(.secondary)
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
            leftLane = "—"
            rightLane = "—"
            hasLaneRoom = false
            return
        }
        let clearance = plan.keepItemsClearOfNotch ? plan.resolvedClearance : 0
        let zone = MenuBarLaneProbe.zone(on: screen, clearance: clearance)
        leftLane = zone.leftLane.map { "\(Int($0.width.rounded())) pt" } ?? "—"
        rightLane = zone.rightLane.map { "\(Int($0.width.rounded())) pt" } ?? "—"
        hasLaneRoom = zone.lane(fitting: MenuBarLaneProbe.minimumOwnItemWidth) != nil
    }
}
