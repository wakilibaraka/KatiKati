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
/// It follows `Docs/SETTINGS.md`: cards only, one row type, no page-made insets. Thaw availability
/// is asked when the page appears, when macOS launches or quits Thaw, and when the app becomes
/// active. Nothing polls.
struct MenuBarThawSettingsBlock: View {
    @State private var plan = MenuBarThawStore().load()
    @State private var availability: ThawAvailability = .notInstalled
    @State private var leftLane = "—"
    @State private var rightLane = "—"
    @State private var hasLaneRoom = true
    /// A `thaw://` action that came back refused. Without this the row did nothing at all: the
    /// bridge fails closed and returns `false`, and the page threw that answer away.
    @State private var failedAction: ThawAction?
    /// A `thaw://` action that macOS accepted. Acceptance is not proof that the menu bar changed:
    /// Thaw can be installed but lack permissions, so the row then says where to look.
    @State private var acceptedAction: ThawAction?
    /// Whether Wijeti owns any surface, so the card can say who keeps the menu bar.
    @State private var wijetiOwnsASurface = false
    /// Thaw's own version, read with its availability. Shown beside the settings link so a user on an
    /// older Thaw, or a support report, says which app the rows act on.
    @State private var thawVersion: String?

    private var store: MenuBarThawStore { MenuBarThawStore() }

    var body: some View {
        // Attach observers to one stable card, not to a Group that repeats them for each child.
        notchCard
            .onAppear {
                refreshWijeti()
                refreshLane()
                refreshThaw()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { thawEvent($0) }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { thawEvent($0) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshThaw()
            }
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
            // A note about one press must not outlive it: "Sent to Thaw" clears itself, so the row
            // never claims that a press from minutes ago is still the current state.
            .task(id: acceptedAction) {
                guard acceptedAction != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                acceptedAction = nil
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
                note: Text("Thaw needs Accessibility, and Menu Bar Layout Access on macOS 27.")
            ) {
                perform(.openSettings)
            }
            if failedAction == .openSettings {
                SettingsNote(Text("Thaw did not answer. Open Thaw once, then try again."))
            }
            if let thawVersion {
                // `Text(verbatim:)`: the number is already formatted, so the search index must not
                // take "Version %@" for a row of its own.
                SettingsNote(Text(verbatim: String(format: String(localized: "Version %@"), thawVersion)))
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
            // The toggle below needs Thaw's permissions before it can change anything, so the
            // request sits above it: the note that tells the user to check permissions now has a
            // row that asks for them.
            SettingsButtonRow(
                Text("Grant Thaw permissions"),
                note: Text("Sends Thaw's permission request. Thaw needs Accessibility, and Menu Bar Layout Access on macOS 27.")
            ) {
                perform(.authorize)
            }
            if failedAction == .authorize {
                SettingsNote(Text("Thaw did not answer. Open Thaw once, then try again."))
            }
            SettingsDivider()
            SettingsButtonRow(
                Text("Toggle hidden items"),
                note: Text("Shows or hides the items Thaw keeps hidden.")
            ) {
                perform(.toggleHidden)
            }
            if failedAction == .toggleHidden {
                SettingsNote(Text("Thaw did not answer. Open Thaw once, then try again."))
            } else if acceptedAction == .toggleHidden {
                SettingsNote(Text("Sent to Thaw. If the menu bar does not change, check Thaw's permissions."))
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
        let sent = ThawBridge.perform(action)
        failedAction = sent ? nil : action
        acceptedAction = sent && action == .toggleHidden ? action : nil
        if !sent { availability = ThawBridge.availability() }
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

    /// Install and removal do not require the page to reopen: watch the app notifications and the
    /// page's own appearance instead of polling the bundle on a timer.
    private func thawEvent(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == ThawBridge.bundleIdentifier { refreshThaw() }
    }

    private func refreshThaw() {
        let current = ThawBridge.availability()
        if current != availability {
            availability = current
            failedAction = nil
            acceptedAction = nil
        }
        thawVersion = current.isInstalled ? ThawBridge.version() : nil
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
