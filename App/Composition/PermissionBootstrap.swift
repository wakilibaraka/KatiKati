import CoreGraphics
import Darwin
import Foundation
import os

/// The welcome guide's Permissions step is the one place this app raises TCC prompts. Once that pass
/// has run, feature code must never prompt on its own: a panel that appears, a camera page that
/// opens or a hover that wants thumbnails reports the current grant instead, and the Settings rows
/// carry the Grant button for anything the owner wants to change.
///
/// Before the pass completes the flag is false, so a first-run feature can still ask — which is what
/// keeps the app usable for someone who skipped onboarding and went straight to a panel.
enum PermissionBootstrap {
    static let privacySettingsWillOpen = Notification.Name("KatiKatiPrivacySettingsWillOpen")
    static let privacySettingsOpenFailed = Notification.Name("KatiKatiPrivacySettingsOpenFailed")
    static let completedKey = "com.katikati.permissions.initialRequestCompleted"
    /// The first-run pass's own log: one line per capability, in the order the prompts were raised.
    /// `Scripts/live_check_permissions.py` reads it back to prove the pass reached each one once.
    static let log = Logger(subsystem: "com.katikati", category: "permissions")

    static func trace(_ step: String) {
        log.notice("permission-pass \(step, privacy: .public)")
    }

    /// True once `WelcomeGuideView.requestEveryPermissionOnce()` has raised every prompt it can.
    static var hasCompletedInitialRequest: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: completedKey)
    }

    /// Whether a feature may raise a system prompt right now.
    static var mayPromptFromFeature: Bool { !hasCompletedInitialRequest }
}

// The callback gate is independent of the main run loop and changes before any teardown work.
final class InputSuspension: @unchecked Sendable {
    static let shared = InputSuspension()

    enum Reason: Hashable { case privacySettings, sessionInactive, accessibilityRecovery, shutdown }
    private let lock = NSLock()
    private var reasons: Set<Reason> = []
    private var revision: UInt64 = 0

    var isSuspended: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !reasons.isEmpty
    }

    var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    @discardableResult
    func set(_ reason: Reason, active: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let changed = active ? reasons.insert(reason).inserted : reasons.remove(reason) != nil
        if changed { revision &+= 1 }
        return changed
    }

    func permits(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return reasons.isEmpty && revision == generation
    }
}

/// A Stop that arrives during tap creation invalidates that worker's registration.
final class InputTapLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var registration: (CFMachPort, CFRunLoop)?

    func start() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        return generation
    }

    func register(_ port: CFMachPort, on loop: CFRunLoop, generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard self.generation == generation else { return false }
        registration = (port, loop)
        return true
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.generation == generation
    }

    func stop() {
        lock.lock()
        generation &+= 1
        let active = registration
        registration = nil
        lock.unlock()
        guard let (port, loop) = active else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
            CFMachPortInvalidate(port)
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
    }

    func disable() {
        lock.lock()
        let port = registration.flatMap { $0.1 === CFRunLoopGetCurrent() ? $0.0 : nil }
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
    }
}

enum InputRecoveryChord {
    static func isForceQuit(keyCode: Int64, flags: CGEventFlags) -> Bool {
        let modifiers = flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
        return keyCode == 53 && modifiers == [.maskCommand, .maskAlternate]
    }
}

// Blocking OS commands run on their caller's worker queue. A regular file avoids a pipe deadlock.
enum BoundedSystemCommand {
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 2) -> Data? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: file.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600]) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let output = try? FileHandle(forWritingTo: file) else { return nil }
        defer { try? output.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return try? Data(contentsOf: file)
    }
}
