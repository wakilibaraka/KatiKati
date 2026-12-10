import Foundation

// TH-3b — the bridge to an installed Thaw app.
//
// Thaw registers `thaw://` and documents seven actions (docs/URI_SCHEMES.md in thaw-app/Thaw,
// GPL-3.0, see NOTICE). Its settings write surface (`thaw://set`, `toggle`, `get`) is allow-listed and
// checks the sender's signature, which KatiKati cannot satisfy, so this bridge does not offer it at
// all: the omission is the fail-closed rule, not a forgotten case. Nothing here polls — availability
// is asked for when a page is built or a button is pressed.

import AppKit

enum ThawAction: String, CaseIterable, Sendable {
    case toggleHidden = "toggle-hidden"
    case toggleAlwaysHidden = "toggle-always-hidden"
    case search
    case toggleThawBar = "toggle-thawbar"
    case toggleApplicationMenus = "toggle-application-menus"
    case openSettings = "open-settings"
    case authorize

    var url: URL { URL(string: "thaw://\(rawValue)")! }
}

enum ThawAvailability: Equatable, Sendable {
    case installed(URL)
    case notInstalled

    var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }
}

@MainActor
enum ThawBridge {
    static let bundleIdentifier = "com.stonerl.Thaw"
    static let downloadURL = URL(string: "https://www.getthaw.app")!
    /// The seven documented actions, in the order the docs list them.
    static var actions: [ThawAction] { ThawAction.allCases }

    static func availability(workspace: NSWorkspace = .shared) -> ThawAvailability {
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleIdentifier),
              FileManager.default.fileExists(atPath: url.path) else {
            return .notInstalled
        }
        return .installed(url)
    }

    /// Open an action in Thaw. Returns `false` when Thaw is missing or the URL did not open, so the
    /// caller can show the install state instead of pretending the toggle worked.
    @discardableResult
    static func perform(
        _ action: ThawAction,
        workspace: NSWorkspace = .shared,
        opener: ((URL) -> Bool)? = nil
    ) -> Bool {
        guard availability(workspace: workspace).isInstalled else { return false }
        if let opener { return opener(action.url) }
        // Missing handlers can trigger a system alert. A different handler must not receive Thaw actions.
        guard let handler = workspace.urlForApplication(toOpen: action.url),
              Bundle(url: handler)?.bundleIdentifier == bundleIdentifier else { return false }
        return workspace.open(action.url)
    }

    static func openDownloadPage(workspace: NSWorkspace = .shared) {
        workspace.open(downloadURL)
    }
}
