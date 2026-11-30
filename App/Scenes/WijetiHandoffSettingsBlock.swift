import SwiftUI

/// Settings › Advanced › Wijeti: one row per surface Wijeti can own.
///
/// The rows write the same preference keys the runtime reads (`SurfaceDelegation`), so flipping a
/// row changes who renders the surface immediately and survives a relaunch — there is no second
/// copy of the state that could drift from what the engine actually checks.
struct WijetiHandoffSettingsBlock: View {
    @State private var delegated: [DelegatedSurface: Bool] = [:]

    var body: some View {
        SettingsCard(Text(verbatim: "Wijeti")) {
            ForEach(DelegatedSurface.allCases, id: \.self) { surface in
                SettingsToggleRow(
                    Text(surface.title),
                    isOn: Binding(
                        get: { delegated[surface] ?? SurfaceDelegation.isDelegated(surface) },
                        set: { setDelegated(surface, $0) }
                    )
                )
            }
            SettingsDivider()
            Text("Wijeti can take over these surfaces. Turning one off gives it back to KatiKati.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .surfaceDelegationChanged)) { _ in
            reload()
        }
    }

    private func reload() {
        delegated = Dictionary(uniqueKeysWithValues: DelegatedSurface.allCases.map {
            ($0, SurfaceDelegation.isDelegated($0))
        })
    }

    private func setDelegated(_ surface: DelegatedSurface, _ isOn: Bool) {
        delegated[surface] = isOn
        SurfaceDelegation.setDelegated(surface, isOn)
    }
}
