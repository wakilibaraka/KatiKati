import Foundation

/// Lid-closed mode: macOS has no public switch, so this runs `pmset -a disablesleep` through a narrow
/// passwordless sudoers rule that the owner approves once with an admin prompt. A watchdog restores sleep if
/// KatiKati dies while the guard is on, and a leftover guard is reverted on the next launch.
enum LidSleepGuard {
    private static let pmset = "/usr/bin/pmset"
    nonisolated(unsafe) private static var watchdog: Process?

    /// True once the sudoers rule exists and allows the command without a password.
    static func isInstalled() -> Bool {
        BoundedSystemCommand.run("/usr/bin/sudo", ["-n", "-l", pmset, "-a", "disablesleep", "1"]) != nil
    }

    /// One admin-password prompt; the rule is validated with `visudo -c` before it is installed.
    static func install() -> Bool {
        guard let rule = LidSleepSudoers.rule(user: NSUserName()) else { return false }
        let script = "tmp=$(/usr/bin/mktemp) && printf '%s\\n' '\(rule)' > \"$tmp\" && /usr/sbin/visudo -cf \"$tmp\" "
            + "&& /usr/bin/install -m 0440 -o root -g wheel \"$tmp\" \(LidSleepSudoers.path); rc=$?; /bin/rm -f \"$tmp\"; exit $rc"
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let apple = "do shell script \"\(escaped)\" with administrator privileges"
        return run("/usr/bin/osascript", ["-e", apple]) == 0 && isInstalled()
    }

    private static let ownershipKey = "com.katikati.lidSleep.ownedOverride"

    /// A true baseline belongs to somebody else. Record ownership before changing a false baseline.
    @discardableResult
    static func set(_ on: Bool) -> Bool {
        let defaults = UserDefaults.standard
        guard let engaged = readState() else { return false }
        if on {
            guard !engaged, defaults.string(forKey: ownershipKey) == nil else { return false }
            let token = UUID().uuidString
            defaults.set(token, forKey: ownershipKey)
            guard startWatchdog(token: token) else {
                defaults.removeObject(forKey: ownershipKey)
                return false
            }
            return write(true)
        }
        guard defaults.string(forKey: ownershipKey) != nil else { return true }
        guard !engaged || write(false) else { return false }
        stopWatchdog()
        defaults.removeObject(forKey: ownershipKey)
        return true
    }

    /// Only a journal entry from this feature is evidence that an interrupted write belongs to us.
    static func revertLeftover() {
        guard UserDefaults.standard.string(forKey: ownershipKey) != nil else { return }
        _ = set(false)
    }

    private static func write(_ on: Bool) -> Bool {
        BoundedSystemCommand.run("/usr/bin/sudo", ["-n", pmset, "-a", "disablesleep", on ? "1" : "0"]) != nil
    }

    private static func readState() -> Bool? {
        guard let data = BoundedSystemCommand.run(pmset, ["-g"]), !data.isEmpty else { return nil }
        let output = String(decoding: data, as: UTF8.self)
        guard let line = output.split(whereSeparator: \.isNewline).first(where: { $0.contains("SleepDisabled") })
        else { return false }
        switch line.split(whereSeparator: \.isWhitespace).last {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    // The old watchdog must never undo a newer session's override.
    private static func startWatchdog(token: String) -> Bool {
        stopWatchdog()
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 3; done
            [ "$(/usr/bin/defaults read "$2" "$3" 2>/dev/null)" = "$4" ] || exit 0
            /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 || exit 1
            [ "$(/usr/bin/defaults read "$2" "$3" 2>/dev/null)" = "$4" ] &&
              /usr/bin/defaults delete "$2" "$3"
            """, "katikati-lid-watchdog", String(getpid()), bundleID, ownershipKey, token]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        watchdog = process
        return true
    }

    private static func stopWatchdog() {
        watchdog?.terminate()
        watchdog = nil
    }

    private static func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }
}
