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

    /// Open an action in Thaw. Returns `false` when Thaw is missing, another app owns the scheme, or
    /// the URL did not open, so the caller can show the install state instead of pretending the
    /// toggle worked.
    ///
    /// `resolveHandler` and `opener` exist so tests can pin the refusal paths without opening a URL
    /// or touching the live menu bar.
    @discardableResult
    static func perform(
        _ action: ThawAction,
        workspace: NSWorkspace = .shared,
        resolveHandler: ((URL) -> URL?)? = nil,
        opener: ((URL) -> Bool)? = nil
    ) -> Bool {
        guard availability(workspace: workspace).isInstalled else { return false }
        // Missing handlers can trigger a system alert. A different handler must not receive Thaw actions.
        let resolve = resolveHandler ?? { workspace.urlForApplication(toOpen: $0) }
        guard let handler = resolve(action.url),
              Bundle(url: handler)?.bundleIdentifier == bundleIdentifier else { return false }
        return (opener ?? { workspace.open($0) })(action.url)
    }

    /// Thaw's own version, read from the installed bundle's `Info.plist`, or `nil` when the bundle
    /// cannot be read.
    ///
    /// The page promises behaviour that belongs to Thaw 3, so it names the version it found: a user
    /// on an older Thaw, or a support report, then says which app the row was pressed against.
    static func version(workspace: NSWorkspace = .shared) -> String? {
        guard case .installed(let url) = availability(workspace: workspace) else { return nil }
        return version(at: url)
    }

    /// The same read for any bundle path, so a test can pin the parsing without a real install.
    static func version(at bundleURL: URL) -> String? {
        guard let value = Bundle(url: bundleURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    static func openDownloadPage(workspace: NSWorkspace = .shared) {
        workspace.open(downloadURL)
    }
}
