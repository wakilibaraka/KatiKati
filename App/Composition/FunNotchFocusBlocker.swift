import AppKit
import Foundation

// FunNotch preset — focus sessions that block apps and sites, unprivileged.
//
// `FocusManager.swift` in `JoshuaT1105/FunNotch` (GPL-3.0; see NOTICE) never edits
// `/etc/hosts` and installs no network extension: it hides blocked apps with
// `NSWorkspace` and asks a browser for its tabs over AppleScript, sending a match
// to a locally generated page. That is the whole mechanism this file ports.
//
// Off by default. Turning site blocking on is the only thing that can raise a
// browser's Automation prompt, and nothing here runs unless a focus session is
// explicitly started.

@MainActor
final class FunNotchFocusBlocker {
    static let shared = FunNotchFocusBlocker()
    static let sitesEnabledKey = "com.katikati.funnotch.focus.blockSites"
    static let blocklistKey = "com.katikati.funnotch.focus.sites"
    static let blockedAppsKey = "com.katikati.funnotch.focus.apps"

    private var timer: Timer?
    private var blockedPageURL: URL?
    private(set) var isActive = false

    private init() {}

    /// Browsers FunNotch drives, and the AppleScript verb each one understands.
    private static let browsers: [(bundleID: String, app: String)] = [
        ("com.apple.Safari", "Safari"),
        ("com.google.Chrome", "Google Chrome"),
        ("com.microsoft.edgemac", "Microsoft Edge"),
        ("com.brave.Browser", "Brave Browser"),
        ("company.thebrowser.Browser", "Arc"),
    ]

    /// Idempotent: a second start while a session runs does nothing.
    func start() {
        guard !isActive else { return }
        isActive = true
        enforce()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.enforce() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        isActive = false
        timer?.invalidate()
        timer = nil
    }

    private var blocklist: [String] {
        FunNotchSiteBlocklist.normalize(UserDefaults.standard.string(forKey: Self.blocklistKey) ?? "")
    }

    private var blockedApps: Set<String> {
        Set((UserDefaults.standard.string(forKey: Self.blockedAppsKey) ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
    }

    private func enforce() {
        guard isActive else { return }
        hideBlockedApps()
        guard UserDefaults.standard.bool(forKey: Self.sitesEnabledKey) else { return }
        redirectBlockedTabs()
    }

    private func hideBlockedApps() {
        let blocked = blockedApps
        guard !blocked.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications {
            guard let identifier = app.bundleIdentifier, blocked.contains(identifier) else { continue }
            app.hide()
        }
    }

    // MARK: - Sites

    /// Writes the page a blocked tab lands on. Plain HTML in Application Support,
    /// so nothing is installed and nothing needs a network.
    private func blockedPage() -> URL? {
        if let blockedPageURL, FileManager.default.fileExists(atPath: blockedPageURL.path) {
            return blockedPageURL
        }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = support.appendingPathComponent("KatiKati/FunNotch", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("blocked.html")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><title>Focus</title>
        <style>body{background:#000;color:#fff;font:14px/1.5 -apple-system,sans-serif;display:flex;
        align-items:center;justify-content:center;height:100vh;margin:0;text-align:center}
        p{opacity:.6;font-size:12px}</style></head>
        <body><div><h1>Focus session</h1><p>This site is blocked until the session ends.</p></div></body></html>
        """
        guard (try? html.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        blockedPageURL = file
        return file
    }

    private func redirectBlockedTabs() {
        let hosts = blocklist
        guard !hosts.isEmpty, let target = blockedPage()?.absoluteString else { return }
        for browser in Self.browsers where NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) != nil {
            guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == browser.bundleID }) else { continue }
            run(Self.redirectScript(app: browser.app, hosts: hosts, target: target))
        }
    }

    /// One script per browser: walk every window's tabs and send a blocked host to
    /// the local page. Matching is the normalized-host containment FunNotch used.
    static func redirectScript(app: String, hosts: [String], target: String) -> String {
        let list = hosts.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"" }.joined(separator: ", ")
        return """
        set blockedHosts to {\(list)}
        set destination to "\(target)"
        tell application "\(app)"
            repeat with w in windows
                repeat with t in tabs of w
                    set currentURL to URL of t
                    repeat with blockedHost in blockedHosts
                        if currentURL contains blockedHost then
                            set URL of t to destination
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        """
    }

    private func run(_ source: String) {
        guard let script = NSAppleScript(source: source) else { return }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
    }
}
