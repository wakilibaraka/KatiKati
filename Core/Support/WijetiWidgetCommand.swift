import Foundation

/// A `wijeti://` URL that asks KatiKati to do something with a widget.
enum WijetiWidgetCommand: Equatable, Sendable {
    case addWidget(WijetiWidgetPreset)
}

/// Why a URL was refused. Every case is reachable from the outside, so the app can log the reason
/// instead of pretending an unknown preset is a network hiccup.
enum WijetiWidgetCommandFailure: Error, Equatable, Sendable {
    /// Another scheme entirely (`katikati://…`, `https://…`).
    case notAWijetiURL
    /// A real Wijeti action, but not one KatiKati performs (`library`, `wallpaper`).
    case notAddWidget
    /// `add-widget` with no usable `id`.
    case missingPresetID
    /// `id` names something the catalog does not have.
    case unknownPreset(String)
}

enum WijetiWidgetCommandRouter {
    /// URL → command. Parsing is deliberately stricter than `WijetiURLRouter.action(from:)`:
    /// that router returns nil for `add-widget` without an id, and KatiKati wants to tell the two
    /// apart so a malformed link is reported as malformed, not as "not a widget link".
    static func command(from url: URL) -> Result<WijetiWidgetCommand, WijetiWidgetCommandFailure> {
        guard url.scheme?.lowercased() == WijetiURLRouter.scheme else {
            return .failure(.notAWijetiURL)
        }
        let host = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            .lowercased()
        guard host == "add-widget" else { return .failure(.notAddWidget) }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let raw = components?.queryItems?.first { $0.name == "id" }?.value
        let id = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return .failure(.missingPresetID) }
        guard let preset = WijetiWidgetPresetCatalog.preset(id: id) else {
            return .failure(.unknownPreset(id))
        }
        return .success(.addWidget(preset))
    }
}
