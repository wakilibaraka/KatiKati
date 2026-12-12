import SwiftUI

// HC-2b — the quiet pill the closed notch wears when the home is doing something.
//
// It is empty unless the home has a lamp or an AC on, and it says one thing: how many are running and
// what the first one is set to. No timer of its own — it reads the store, and the store is only held
// while a smart home surface is on screen.

struct SmartHomeStatusPill: View {
    let devices: [SmartHomeDevice]
    var tint: Color = .white
    var compact = true
    var actionHint: String? = nil
    var onTap: (() -> Void)? = nil

    private var active: [SmartHomeDevice] {
        devices.filter { $0.state.isOn }
    }

    var body: some View {
        if active.isEmpty {
            EmptyView()
        } else if let onTap {
            Button(action: onTap) {
                pillContent
            }
            .buttonStyle(.plain)
            .contentShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: "\(active.count)"))
            .accessibilityHint(Text(verbatim: actionHint ?? ""))
        } else {
            pillContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(active.count)"))
        }
    }

    private var pillContent: some View {
        HStack(spacing: 4) {
            Image(systemName: active.contains { $0.kind == .airConditioner } ? "wind" : "lightbulb.fill")
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            if !compact {
                Text(verbatim: "\(active.count)")
                    .font(.system(size: 10, weight: .semibold))
            }
            if let summary = active.first?.state.summary(kind: active.first?.kind ?? .light) {
                Text(verbatim: summary)
                    .font(.system(size: compact ? 9 : 10, weight: .medium))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(tint.opacity(0.92))
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, compact ? 2 : 3)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

