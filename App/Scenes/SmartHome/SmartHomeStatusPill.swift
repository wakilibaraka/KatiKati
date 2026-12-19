import SwiftUI

// HC-2b / NR-3b — the quiet pill the closed notch wears when the home is doing something.
//
// It renders the fitted `smartHome` wing presentation (already sized by `NotchRestArbitrator`),
// so it never overflows a wing. The FunNotch closed view wraps it in a native SwiftUI Button to run
// the configured `SmartHomeClosedPillAction` (SH-4). It starts no timer: the store is only held
// while a smart home surface is on screen, or while the resting FunNotch strip shows the wing.

struct SmartHomeStatusPill: View {
    let devices: [SmartHomeDevice]
    let presentation: NotchWingPresentation?
    var tint: Color = .white
    var actionHint: String? = nil

    private var active: [SmartHomeDevice] {
        devices.filter { $0.state.isOn }
    }

    var body: some View {
        if active.isEmpty || presentation == nil {
            EmptyView()
        } else if let presentation {
            HStack(spacing: NotchWingMetrics.iconSpacing) {
                Image(systemName: presentation.symbol)
                    .font(.system(size: 11, weight: .semibold))
                if let text = presentation.text {
                    Text(verbatim: text)
                        .font(.system(size: NotchWingMetrics.fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                }
            }
            .foregroundStyle(tint)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(active.count)"))
            .accessibilityHint(Text(verbatim: actionHint ?? ""))
        }
    }
}

