import AppKit
import Darwin
import Foundation

/// Phase 28e: lists running processes for the `!` process-killer route. Reads `ps` once at summon; the
/// per-keystroke filtering is pure (`CommandBarResults`).
/// Phase 48d: also owns the one confirm-then-end flow — the Command Bar and the Top Apps tile share it
/// rather than each writing their own alert.
enum ProcessLister {
    static func list() -> [ProcessEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,comm="]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.split(whereSeparator: \.isNewline).compactMap(parse)
    }

    private static func parse(_ line: Substring) -> ProcessEntry? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        guard let pid = Int32(trimmed[..<space]) else { return nil }
        let path = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        return ProcessEntry(pid: pid, name: name, path: path)
    }
}

/// The one confirm-then-end flow: `NSAlert` with the name and `PID <n>`, Kill (SIGTERM) /
/// Force Quit (SIGKILL) / Cancel. A refused signal (another user's process: `EPERM`) is reported
/// with the system's own reason string rather than pretending the process is gone — the caller
/// re-reads the list, so a surviving pid redraws itself.
enum ProcessKillConfirm {
    private struct Identity: Equatable {
        let seconds: UInt64
        let microseconds: UInt64
        let path: String

        init?(pid: Int32) {
            guard pid > 1, pid != getpid() else { return nil }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_uid == getuid() else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            let path = String(cString: buffer)
            guard !path.hasPrefix("/System/"), !path.hasPrefix("/usr/libexec/"),
                  !path.hasPrefix("/sbin/") else { return nil }
            self.path = path
            seconds = info.pbi_start_tvsec
            microseconds = info.pbi_start_tvusec
        }
    }

    static func confirm(name: String, pid: Int32, expectedPath: String? = nil) {
        guard let original = Identity(pid: pid), expectedPath.map({ $0 == original.path }) ?? true else {
            showFailure(name, String(localized: "This process is protected or has already changed."))
            return
        }
        let alert = NSAlert()
        alert.messageText = name
        alert.informativeText = "PID \(pid)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Kill"))
        alert.addButton(withTitle: String(localized: "Force Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let signal: Int32
        switch alert.runModal() {
        case .alertFirstButtonReturn: signal = SIGTERM
        case .alertSecondButtonReturn: signal = SIGKILL
        default: return
        }
        guard Identity(pid: pid) == original else {
            showFailure(name, String(localized: "The process changed while the dialog was open."))
            return
        }
        guard kill(pid, signal) != 0 else { return }
        showFailure(name, String(cString: strerror(errno)))
    }

    private static func showFailure(_ name: String, _ reason: String) {
        let failed = NSAlert()
        failed.messageText = name
        failed.informativeText = reason
        failed.alertStyle = .warning
        failed.addButton(withTitle: String(localized: "Cancel"))
        failed.runModal()
    }
}
