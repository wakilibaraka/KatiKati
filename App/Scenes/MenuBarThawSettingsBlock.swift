import AppKit
import Combine
import SwiftUI

/// TH-4 / TH-6 — the menu bar page.
///
/// The page shows only what works today: the notch-safe lanes (TH-2), which place KatiKati's own
/// status items, and the native hidden-items card (TH-6), which hides and reveals other apps' menu
/// bar items from inside KatiKati. No Thaw app is needed.
///
/// Every row here tells the truth about the state behind it. When the display leaves no lane the
/// toggle says so on its own row, and the readings stay reachable in Settings instead of disappearing
/// with the status items. Without Accessibility the hidden-items card offers the grant row and
/// moves nothing.
///
/// It follows `Docs/SETTINGS.md`: cards only, one row type, no page-made insets. The engine is
/// event-driven; this view only refreshes its readout on appear, app activation and display change.
struct MenuBarThawSettingsBlock: View {
    @State private var plan = MenuBarThawStore().load()
    @State private var leftLane = "—"
    @State private var rightLane = "—"
    @State private var hasLaneRoom = true
    /// Whether Wijeti owns any surface, so the card can say who keeps the menu bar.
    @State private var wijetiOwnsASurface = false
    @State private var hiddenItems: [MenuBarHiddenLiveItem] = []
    @State private var hiddenSet: Set<MenuBarHiddenItem> = []
    @State private var isRevealed = false
    @State private var isTrusted = true
    @State private var hiddenCount = 0

    private var store: MenuBarThawStore { MenuBarThawStore() }

    var body: some View {
        // Attach observers to one stable card, not to a Group that repeats them for each child.
        notchCard
            .onAppear {
                refreshWijeti()
                refreshLane()
                refreshHidden()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshHidden() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshHidden() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshHidden()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                refreshLane()
                refreshHidden()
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
        hiddenItemsCard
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

    private var hiddenItemsCard: some View {
        SettingsCard(
            Text("Hidden items"),
            note: wijetiOwnsASurface
                ? Text("The menu bar stays with KatiKati while Wijeti owns the desktop.")
                : nil
        ) {
            SettingsToggleRow(
                Text("Reveal hidden items"),
                isOn: Binding(get: { isRevealed }, set: { _ in toggleHidden() }),
                note: Text("KatiKati hides the items you choose below. They stay hidden until you reveal them.")
            )
            SettingsDivider()
            SettingsRow(Text("Hidden now")) { laneText("\(hiddenCount)") }
            if !isTrusted {
                SettingsDivider()
                SettingsButtonRow(
                    Text("Open Accessibility Settings…"),
                    note: Text("KatiKati needs Accessibility to hide menu bar items.")
                ) {
                    MenuBarItemEngine.shared.openAccessibilitySettings()
                }
            }
            SettingsDivider()
            if hiddenItems.isEmpty {
                SettingsNote(Text("No menu bar items from other apps were found."))
            } else {
                ForEach(Array(hiddenItems.enumerated()), id: \.element.identity) { index, item in
                    if index > 0 { SettingsDivider() }
                    SettingsToggleRow(
                        Text(item.displayName),
                        isOn: Binding(
                            get: { hiddenSet.contains(item.identity) },
                            set: { setHidden(item.identity, $0) }
                        )
                    )
                }
            }
        }
    }

    private func toggleHidden() {
        _ = MenuBarItemEngine.shared.toggle()
        refreshHidden()
    }

    private func setHidden(_ item: MenuBarHiddenItem, _ hidden: Bool) {
        MenuBarItemEngine.shared.setHidden(item, hidden)
        refreshHidden()
    }

    private func refreshHidden() {
        let snapshot = MenuBarItemEngine.shared.snapshot()
        hiddenItems = snapshot.items
        hiddenSet = snapshot.hidden
        isRevealed = snapshot.isRevealed
        isTrusted = snapshot.isTrusted
        hiddenCount = snapshot.hiddenCount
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
