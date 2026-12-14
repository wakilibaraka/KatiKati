import SwiftUI

// HC-3 — the notch's Home page.
//
// A miniature of the same plan the deck draws, three scenes, and the two controls worth reaching from
// the notch: the first lamp's brightness and the AC's target. Everything else is one click away in the
// deck, which is the point — the notch stays a glanceable card, not a second editor.
//
// It holds the store only while it is on screen, so collapsing the notch stops every read.

struct NotchSmartHomePage: View {
    @ObservedObject private var store = SmartHomeStore.shared

    private var primaryLight: SmartHomeDevice? {
        store.devices.first { $0.kind == .light && $0.state.isOn && $0.supportsBrightness }
            ?? store.devices.first { $0.kind == .light && $0.supportsBrightness }
    }

    private var primaryAC: SmartHomeDevice? {
        store.devices.first { $0.kind == .airConditioner }
    }

    var body: some View {
        HStack(spacing: 10) {
            plan
            VStack(alignment: .leading, spacing: 8) {
                scenes
                if let light = primaryLight { lightControl(light) }
                if let ac = primaryAC { acControl(ac) }
                if let banner = connectionBanner { banner }
                Spacer(minLength: 0)
                openDeck
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(NotchDesignSpec.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchCard()
        .onAppear {
            store.hold()
            SmartHomeOfflineNotifier.shared.start(store: store)
        }
        .onDisappear { store.release() }
    }

    private var plan: some View {
        FloorPlanMiniature(plan: store.plan, devices: store.devices)
            .frame(width: 190)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(alignment: .topLeading) {
                Text(verbatim: store.plan.name)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(6)
            }
    }

    private var scenes: some View {
        HStack(spacing: 6) {
            ForEach(store.plan.scenes) { scene in
                Button {
                    Task { await store.activate(sceneID: scene.id) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: scene.icon ?? "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                        Text(verbatim: scene.name)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(store.activeSceneID == scene.id ? 0.22 : 0.09)))
                    .foregroundStyle(.white.opacity(store.activeSceneID == scene.id ? 1 : 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NotchSmartHomeScene-" + scene.id)
            }
        }
    }

    private func lightControl(_ light: SmartHomeDevice) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await store.toggle(light) }
            } label: {
                Image(systemName: light.state.isOn ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(light.state.isOn ? Color.yellow : .white.opacity(0.55))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("NotchSmartHomeLightToggle")

            Slider(value: Binding(
                get: { light.state.brightness },
                set: { value in Task { await store.setBrightness(light, value: value) } }
            ), in: 0.02...1)
            .controlSize(.mini)
            .tint(.yellow)

            Text(verbatim: "\(Int((light.state.brightness * 100).rounded()))%")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 32, alignment: .trailing)
        }
    }

    private func acControl(_ ac: SmartHomeDevice) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await store.toggle(ac) }
            } label: {
                Image(systemName: ac.state.isOn ? "wind" : "wind.snow")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ac.state.isOn ? Color.cyan : .white.opacity(0.55))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("NotchSmartHomeACToggle")

            Text(verbatim: "\(Int(ac.state.targetTemperature.rounded()))°")
                .font(.system(size: 18, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)

            Stepper {
                EmptyView()
            } onIncrement: {
                Task { await store.setTargetTemperature(ac, celsius: ac.state.targetTemperature + 1) }
            } onDecrement: {
                Task { await store.setTargetTemperature(ac, celsius: ac.state.targetTemperature - 1) }
            }
            .labelsHidden()
            .controlSize(.mini)

            if let climate = ac.state.climateReadout {
                Text(verbatim: climate)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .accessibilityIdentifier("NotchSmartHomeACClimate")
            }

            Spacer(minLength: 0)
        }
    }

    private var connectionBanner: AnyView? {
        let failed = store.failedConnections
        guard !failed.isEmpty || store.lastError != nil else { return nil }
        let names = failed.map(\.id.title).joined(separator: ", ")
        let summary = failed.isEmpty ? (store.lastError ?? "") : names
        return AnyView(
            Button {
                AppDelegate.shared?.showSideDeck(.home)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange.opacity(0.9))
                    Text(verbatim: summary)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("NotchSmartHomeConnectionAlert")
        )
    }

    private var openDeck: some View {
        Button {
            AppDelegate.shared?.showSideDeck(.home)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .semibold))
                Text(String(localized: "Open in SideDeck"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.9))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("NotchSmartHomeOpenDeck")
    }
}
