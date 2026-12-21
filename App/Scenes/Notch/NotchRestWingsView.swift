import SwiftUI

// NR-2b — the resting notch capsule, drawn as two width-budgeted wings either side of the camera
// cut-out: Storage on the left, Battery on the right. Content is chosen by `NotchRestArbitrator` from
// the measured wing budget, so nothing here can overflow the capsule. Hover (300 ms dwell + highlight)
// is driven by `NotchPanelController`; click deep-links through `model.openRestZone`.

struct NotchRestWingsView: View {
    @ObservedObject var model: NotchModel
    let metrics: NotchMetrics
    /// NR-3a2: shells that draw their own silhouette (Liquid, Island) pass the drawn capsule size.
    var capsuleOverride: CGSize? = nil
    @ObservedObject private var feed = NotchRestFeed.shared
    // NR-3a: observe the activity sources so exclusivity/priority claims refresh on their events.
    @ObservedObject private var live = LiveActivityFeed.shared
    @ObservedObject private var agents = AgentUsageService.shared
    @ObservedObject private var approvals = ClaudeApprovalService.shared
    @ObservedObject private var downloads = DownloadManagerService.shared
    @ObservedObject private var smartHome = SmartHomeStore.shared
    @ObservedObject private var timer = ProductivityServices.shared.timer
    @ObservedObject private var focus = ProductivityServices.shared.focus
    @AppStorage(NotchWingPreferences.leftAnchorKey) private var leftAnchorRaw = NotchRestSlot.storage.rawValue
    @AppStorage(NotchWingPreferences.rightAnchorKey) private var rightAnchorRaw = NotchRestSlot.battery.rawValue
    @AppStorage(NotchWingPreferences.coexistenceKey) private var coexistence = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var capsuleWidth: CGFloat { capsuleOverride?.width ?? max(model.closedSize.width, metrics.closedSize.width) }
    private var capsuleHeight: CGFloat { capsuleOverride?.height ?? model.closedSize.height }

    private var geometry: NotchWingGeometry {
        NotchWingGeometry.capsule(width: capsuleWidth, metrics: metrics)
    }

    private var preferences: NotchWingPreferences {
        NotchWingPreferences(
            leftAnchor: NotchRestSlot(rawValue: leftAnchorRaw) ?? .storage,
            rightAnchor: NotchRestSlot(rawValue: rightAnchorRaw) ?? .battery,
            allowsCoexistence: coexistence
        )
    }

    private var plan: NotchRestPlan {
        NotchRestArbitrator.resolve(claims: feed.anchorClaims + NotchRestClaims.current(), geometry: geometry, preferences: preferences)
    }

    var body: some View {
        let plan = plan
        let padding = NotchWingMetrics.horizontalPadding
        let centerGap = max(0, capsuleWidth - padding * 2 - plan.wingBudget * 2)
        HStack(spacing: 0) {
            wingView(plan.left, wing: .left)
                .frame(width: plan.wingBudget, height: capsuleHeight, alignment: .leading)
            Color.clear
                .frame(width: centerGap, height: capsuleHeight)
                .contentShape(Rectangle())
                .onTapGesture { model.openRestZone(.center) }
            wingView(plan.right, wing: .right)
                .frame(width: plan.wingBudget, height: capsuleHeight, alignment: .trailing)
        }
        .padding(.horizontal, padding)
        .frame(width: capsuleWidth, height: capsuleHeight)
        .onAppear {
            feed.retain()
            feed.refreshStorage()
        }
        .onDisappear {
            // Notch opened (or hidden): refresh the one stat, then release the observers.
            feed.refreshStorage()
            feed.release()
        }
    }

    @ViewBuilder
    private func wingView(_ wingPlan: NotchWingPlan, wing: NotchWing) -> some View {
        let highlighted = model.restHighlightedWing == wing
        let tint = tint(for: wingPlan)
        let isVisible = wingPlan.presentation != nil || wingPlan.shownOverflowBadge > 0
        HStack(spacing: NotchWingMetrics.iconSpacing) {
            if let presentation = wingPlan.presentation {
                Image(systemName: presentation.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                if let text = presentation.text {
                    Text(verbatim: text)
                        .font(.system(size: NotchWingMetrics.fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            if wingPlan.shownOverflowBadge > 0 {
                Text(verbatim: "+\(wingPlan.shownOverflowBadge)")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
        }
        .frame(maxHeight: .infinity)
        .background(Capsule().fill(Color.white.opacity(highlighted ? 0.14 : 0)))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: highlighted)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isVisible else { return }
            model.openRestZone(wing == .left ? .left : .right)
        }
        .accessibilityElement(children: .combine)
    }

    private func tint(for wingPlan: NotchWingPlan) -> Color {
        switch wingPlan.slot {
        case .storage:
            guard let free = feed.freeBytes else { return .white }
            switch NotchRestAnchors.storageLevel(freeBytes: free, totalBytes: feed.totalBytes) {
            case .critical: return .red
            case .warning: return .orange
            case .normal: return .white
            }
        case .battery:
            if feed.battery.isCharging { return .green }
            if let level = feed.battery.level, level <= NotchBehavior.lowBatteryThreshold() { return .red }
            return .white
        default:
            return .white
        }
    }
}
