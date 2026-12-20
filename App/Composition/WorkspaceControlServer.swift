import AppKit
import Darwin
import Foundation
import OSLog

/// The outcome of parsing one request line (W-10).
enum WorkspaceControlParse {
    case command(WorkspaceControlCommand)
    case error(String)
}

/// One parsed control-socket command (W-10).
enum WorkspaceControlCommand: Equatable, Sendable {
    case status
    /// Follow-up: one line per display with the tiling diagnosis a script or a bug report needs.
    case diagnose
    case switchTo(WorkspaceID)
    case moveTo(WorkspaceID)
    case layout(TilingLayoutPreset)
    case pause
    case resume
    case retile
    /// AT-7: opens snApp from a script, the same entry the menu-bar Hub row uses.
    case showSnapPicker
    /// Phase 5: run any shortcut action by name, through the same dispatch the hot keys use.
    case run(ShortcutAction)
    case listWindows
    case listScreens
}

/// What the socket talks to (W-10).
///
/// The server deliberately never reaches into `TilingEngine` itself: it parses a line, hands the
/// command over, and writes the reply. That seam is what lets a test drive the real socket with a
/// stub and prove the protocol without a running window manager.
@MainActor
protocol WorkspaceControlTarget: AnyObject {
    func perform(_ command: WorkspaceControlCommand) -> String
}

/// W-10: a user-only control socket for workspaces and tiling, so scripts can drive what the
/// shortcuts drive.
///
/// Shape follows the rest of this app's private state: one UNIX socket under Application Support,
/// mode `0600`, plus an exclusive lock file so a second agent cannot serve the same path. Requests
/// are newline-delimited and capped at 4 KiB; replies are one line. Nothing here accepts a path or a
/// window id from the client — only a workspace token or a preset name, both validated against the
/// app's own types.
final class WorkspaceControlServer: @unchecked Sendable {
    static let shared = WorkspaceControlServer()

    /// A request longer than this is rejected instead of being half-parsed.
    static let maxRequestBytes = 4096

    private let queue = DispatchQueue(label: "com.katikati.workspace.control", qos: .utility)
    private let log = Logger(subsystem: "com.katikati.app", category: "workspace-control")
    private let explicitSocketURL: URL?
    private let explicitTarget: WorkspaceControlTarget?
    private let clientReadTimeout: TimeInterval

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var lockFD: Int32 = -1

    /// - Parameters:
    ///   - socketURL: overrides the Application Support path (tests use a temp directory).
    ///   - target: overrides `TilingEngine.shared` (tests use a spy).
    ///   - clientReadTimeout: seconds before an idle client socket read/write times out.
    init(socketURL: URL? = nil, target: WorkspaceControlTarget? = nil, clientReadTimeout: TimeInterval = 2) {
        self.explicitSocketURL = socketURL
        self.explicitTarget = target
        self.clientReadTimeout = max(0.05, clientReadTimeout)
    }

    /// True while this instance owns a listening socket.
    var isListening: Bool { listenFD >= 0 }

    var socketURL: URL? {
        explicitSocketURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("KatiKati", isDirectory: true)
            .appendingPathComponent("control.sock")
    }

    /// Idempotent: a second call while the socket is already listening does nothing.
    func start() {
        guard listenFD < 0, let url = socketURL else { return }
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // One listener per path. `flock` locks the open file description, so a second instance in
        // the same process is rejected too — which is exactly what the end-to-end test asserts.
        let lockPath = directory.appendingPathComponent("control.lock").path
        lockFD = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0 else { return }
        if flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
            // Another agent owns the socket; stay out of its way rather than unlinking its path.
            close(lockFD)
            lockFD = -1
            return
        }

        unlink(url.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            releaseLock()
            return
        }
        var listenNoSignal: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &listenNoSignal, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(url.path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            releaseLock()
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addressPointer in
                bind(fd, addressPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            // `sun_path` is 104 bytes on macOS: an over-long path is the usual cause, and silently
            // leaving the CLI with no socket is worse than a log line.
            log.error("control socket bind failed for \(url.path, privacy: .public)")
            close(fd)
            releaseLock()
            return
        }
        chmod(url.path, 0o600)

        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPending(on: fd)
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            if listenFD >= 0 {
                close(listenFD)
                listenFD = -1
            }
            if let url = socketURL { unlink(url.path) }
            releaseLock()
        }
    }

    private func releaseLock() {
        guard lockFD >= 0 else { return }
        flock(lockFD, LOCK_UN)
        close(lockFD)
        lockFD = -1
    }

    private func acceptPending(on fd: Int32) {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }

        let wholeSeconds = Int(clientReadTimeout)
        let micros = Int32(((clientReadTimeout - Double(wholeSeconds)) * 1_000_000).rounded())
        var timeout = timeval(tv_sec: wholeSeconds, tv_usec: micros)
        var noSignal: Int32 = 1
        guard setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(client)
            return
        }

        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: Self.maxRequestBytes)
        while buffer.count < Self.maxRequestBytes {
            let count = recv(client, &chunk, min(chunk.count, Self.maxRequestBytes - buffer.count), 0)
            guard count > 0 else { break }
            buffer.append(contentsOf: chunk.prefix(count))
            if buffer.contains(UInt8(ascii: "\n")) { break }
        }
        guard !buffer.isEmpty else {
            close(client)
            return
        }

        // A full buffer with no newline means the request ran past the cap. Reject it whole rather
        // than acting on a truncated command.
        let hasTerminator = buffer.contains(UInt8(ascii: "\n"))
        let tooLarge = buffer.count >= Self.maxRequestBytes && !hasTerminator
        guard hasTerminator || tooLarge else {
            close(client)
            return
        }
        let request = String(decoding: buffer, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        Task { @MainActor in
            let reply: String
            if tooLarge {
                reply = "error request too large"
            } else {
                let target: WorkspaceControlTarget = self.explicitTarget ?? TilingEngine.shared
                switch WorkspaceControlServer.parse(request) {
                case .command(let command): reply = target.perform(command)
                case .error(let message): reply = message
                }
            }
            let bytes = Array((reply + "\n").utf8)
            DispatchQueue.global(qos: .utility).async {
                bytes.withUnsafeBufferPointer { pointer in
                    guard let base = pointer.baseAddress else { return }
                    var offset = 0
                    while offset < pointer.count {
                        let written = send(client, base.advanced(by: offset), pointer.count - offset, 0)
                        guard written > 0 else { break }
                        offset += written
                    }
                }
                close(client)
            }
        }
    }

    /// Pure parser: one line in, one command or one error line out. No socket, no engine.
    static func parse(_ request: String) -> WorkspaceControlParse {
        let parts = request.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let command = parts.first?.lowercased() else { return .error("error empty request") }

        switch command {
        case "status":
            return .command(.status)

        case "diagnose":
            return .command(.diagnose)

        case "switch", "move":
            guard parts.count > 1, let workspace = WorkspaceID(token: parts[1]) else {
                return .error("error expected a workspace 1-10 or A-Z")
            }
            return .command(command == "switch" ? .switchTo(workspace) : .moveTo(workspace))

        case "layout":
            guard parts.count > 1, let preset = TilingLayoutPreset(rawValue: parts[1]) else {
                return .error("error expected a preset: " + TilingLayoutPreset.allCases.map(\.rawValue).joined(separator: ","))
            }
            return .command(.layout(preset))

        case "pause":
            return .command(.pause)

        case "resume":
            return .command(.resume)

        case "retile":
            return .command(.retile)

        case "snap":
            return .command(.showSnapPicker)

        case "run":
            guard parts.count > 1 else { return .error("error expected an action name") }
            guard let action = AutomationCommand.action(named: parts[1]) else {
                return .error("error unknown action \(parts[1])")
            }
            return .command(.run(action))

        case "list":
            switch parts.count > 1 ? parts[1].lowercased() : "" {
            case "windows": return .command(.listWindows)
            case "screens": return .command(.listScreens)
            default: return .error("error expected list windows or list screens")
            }

        default:
            return .error("error unknown command (status, diagnose, switch, move, layout, pause, resume, retile, snap, run, list)")
        }
    }
}

/// The production target: the app's own tiling engine.
extension TilingEngine: WorkspaceControlTarget {
    func perform(_ command: WorkspaceControlCommand) -> String {
        switch command {
        case .status:
            // Report the display the shortcuts act on, not the primary. With the focused window and the
            // pointer on a second screen, `NSScreen.screens.first` named the wrong tree: `status` said
            // `workspace=1 windows=0` while the 4K had just switched to 2, disagreeing with the very
            // switch it was meant to describe (found live 2026-11-27).
            let displayKey = (activeScreen() ?? NSScreen.screens.first).map { screenKey(for: $0) } ?? "main"
            let workspace = activeWorkspace(on: displayKey)
            let enabled = workspacesEnabled ? "on" : "off"
            let tiling = isEnabled ? "on" : "off"
            let count = workspaceTree(for: workspace, on: displayKey).count
            var reply = "ok workspaces=\(enabled) tiling=\(tiling) display=\(displayKey) workspace=\(workspace.token) windows=\(count)"
            // AT-5: names and caps are part of the state a script needs, not only a UI readout.
            let label = workspaceLabels(on: displayKey)[workspace] ?? workspace.token
            reply += " name=\(label.replacingOccurrences(of: " ", with: "_"))"
            if let screen = NSScreen.screens.first(where: { screenKey(for: $0) == displayKey }),
               let cap = maxWindowsPerSpace(on: screen) {
                reply += " cap=\(cap)"
            }
            if multiDisplayEnabled { reply += " profile=on" }
            return reply

        case .diagnose:
            let screens = NSScreen.screens
            guard !screens.isEmpty else { return "ok no displays" }
            let parts = screens.map { screen -> String in
                let key = screenKey(for: screen)
                let name = screen.localizedName.replacingOccurrences(of: " ", with: "_")
                let role = displayRole(for: screen).rawValue
                var text = "display=\(key) role=\(role) name=\(name) preset=\(preset(for: screen).rawValue)"
                if let profile = profile(for: screen) {
                    let cap = profile.maxWindowsPerSpace.map(String.init) ?? "none"
                    text += " profile=on gaps=\(Int(profile.gaps.inner))/\(Int(profile.gaps.outer))"
                    text += " ratio=\(String(format: "%.2f", profile.mainRatio)) cap=\(cap)"
                    text += " overflow=\(profile.overflow.rawValue)"
                } else {
                    text += " profile=off gaps=\(Int(gaps.inner))/\(Int(gaps.outer))"
                    text += " ratio=\(String(format: "%.2f", options.mainRatio))"
                }
                let tiled = trees[key]?.allWindowIDs.count ?? 0
                let spilled = spilledWindows[key]?.count ?? 0
                return text + " tiled=\(tiled) spilled=\(spilled)"
            }
            return "ok " + parts.joined(separator: " | ")

        case .switchTo(let workspace):
            guard workspacesEnabled else { return "error workspaces are off" }
            switchWorkspace(workspace)
            return "ok switch \(workspace.token)"

        case .moveTo(let workspace):
            guard workspacesEnabled else { return "error workspaces are off" }
            moveFocusedToWorkspace(workspace)
            return "ok move \(workspace.token)"

        case .layout(let preset):
            setPreset(preset)
            return "ok layout \(preset.rawValue)"

        case .pause:
            setEnabled(false)
            return "ok paused"

        case .resume:
            setEnabled(true)
            return "ok resumed"

        case .retile:
            retileAll()
            return "ok retiled"

        case .showSnapPicker:
            guard !SnapPickerController.shared.isVisible else { return "ok snap already open" }
            SnapPickerController.shared.present()
            return "ok snap"

        case .run(let action):
            guard let perform = ShortcutDispatcher.perform else { return "error app not ready" }
            perform(action)
            return "ok run \(action.rawValue)"

        case .listWindows:
            return WindowAutomationListing.windows()

        case .listScreens:
            return WindowAutomationListing.screens()
        }
    }
}
