import AppKit
import Combine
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
/// It follows `Docs/SETTINGS.md`: cards only, one row type, no page-made insets. Only Thaw
/// availability is checked on an interval, because installation can change without an app launch.
struct MenuBarThawSettingsBlock: View {
    @State private var plan = MenuBarThawStore().load()
    @State private var availability: ThawAvailability = .notInstalled
    @State private var leftLane = "—"
    @State private var rightLane = "—"
    @State private var hasLaneRoom = true
    /// A `thaw://` action that came back refused. Without this the row did nothing at all: the
    /// bridge fails closed and returns `false`, and the page threw that answer away.
    @State private var failedAction: ThawAction?
    /// Whether Wijeti owns any surface, so the card can say who keeps the menu bar.
    @State private var wijetiOwnsASurface = false

    private var store: MenuBarThawStore { MenuBarThawStore() }

    var body: some View {
        // Attach observers to one stable card, not to a Group that repeats them for each child.
        notchCard
            .onAppear {
                refreshWijeti()
                refreshLane()
            }
            .task { await watchThawAvailability() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                refreshLane()
            }
            .onReceive(LiveActivityFeed.shared.$isNotchExpanded.removeDuplicates()) { _ in
                refreshLane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .surfaceDelegationChanged)) { _ in
                refreshWijeti()
            }
            .onReceive(DistributedNotificationCenter.default().publisher(for: BridgeContract.wijetiChanged)) { _ in
                refreshWijeti()
            }
        if availability.isInstalled {
            installedCards
        } else {
            installCard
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
            SettingsButtonRow(
                Text("Open Thaw Settings"),
                note: failedAction == .openSettings
                    ? Text("Thaw did not answer. Open Thaw once, then try again.")
                    : nil
            ) {
                perform(.openSettings)
            }
        }

        SettingsCard(
            Text("External apps"),
            // Two apps meet on this page: Thaw owns hidden menu bar items, Wijeti takes the desktop.
            // The menu bar is not a Wijeti surface, and the card says so where the hand-off happens.
            note: wijetiOwnsASurface
                ? Text("The menu bar stays with KatiKati while Wijeti owns the desktop.")
                : nil
        ) {
            SettingsButtonRow(
                Text("Toggle hidden items"),
                note: failedAction == .toggleHidden
                    ? Text("Thaw did not answer. Open Thaw once, then try again.")
                    : Text("Shows or hides the items Thaw keeps hidden.")
            ) {
                perform(.toggleHidden)
            }
        }
    }

    private var installCard: some View {
        // One row for the missing app, not two that each pretend to work. Nothing here calls a
        // `thaw://` URL, because there is nothing to open it, and the row says what is missing.
        SettingsCard(
            Text("External apps"),
            note: wijetiOwnsASurface
                ? Text("The menu bar stays with KatiKati while Wijeti owns the desktop.")
                : nil
        ) {
            SettingsButtonRow(
                Text("Install Thaw"),
                note: Text("Hiding and revealing items needs the Thaw app.")
            ) {
                ThawBridge.openDownloadPage()
            }
        }
    }

    /// Sends one documented `thaw://` action and keeps its answer.
    ///
    /// A refused URL (Thaw not installed any more, its URI switch off, or the app died as the URL
    /// arrived) now leaves a note on the row instead of a button that appears to do nothing.
    private func perform(_ action: ThawAction) {
        failedAction = ThawBridge.perform(action) ? nil : action
        if failedAction != nil { availability = ThawBridge.availability() }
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

    /// Install and removal do not require a process to start or quit. Check just this bundle
    /// while the page is mounted; SwiftUI cancels the task when the card leaves the view.
    @MainActor
    private func watchThawAvailability() async {
        while !Task.isCancelled {
            let current = ThawBridge.availability()
            if current != availability {
                availability = current
                failedAction = nil
            }
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    /// Any surface handed to Wijeti means the desktop is not ours; the menu bar still is.
    private func refreshWijeti() {
        wijetiOwnsASurface = !SurfaceDelegation.delegatedSurfaces().isEmpty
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
        // The island's live state, not a resting guess: an open panel covers more of the bar, and
        // the readout must print the lanes the gate actually uses.
        let zone = MenuBarLaneProbe.zone(
            on: screen,
            clearance: clearance,
            islandExpanded: LiveActivityFeed.shared.isNotchExpanded)
        leftLane = zone.leftLane.map { "\(Int($0.width.rounded())) pt" } ?? "—"
        rightLane = zone.rightLane.map { "\(Int($0.width.rounded())) pt" } ?? "—"
        hasLaneRoom = zone.lane(fitting: MenuBarLaneProbe.minimumOwnItemWidth) != nil
    }
}
