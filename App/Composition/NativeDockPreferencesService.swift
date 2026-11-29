import AppKit
import Foundation
import Security

typealias ShellRunner = @MainActor (_ executable: String, _ arguments: [String]) throws -> Void
typealias URLOpener = @MainActor (URL) -> Bool

/// 系统 Dock 自动隐藏的实际状态快照。delay 为 nil = autohide-delay 键不存在（系统默认值）。
struct NativeDockAutohideState: Equatable {
    var enabled: Bool
    var delay: Double?
}

/// The native Dock's autohide settings as they were before KatiKati first changed them. `delay == nil`
/// means the `autohide-delay` key was absent (system default). Persisted so a quit (or the next launch
/// after a crash) can put the Dock back exactly as the user had it.
struct NativeDockOriginal: Codable, Equatable {
    var autohide: Bool
    var delay: Double?

    init(_ state: NativeDockAutohideState) {
        autohide = state.enabled
        delay = state.delay
    }

    /// `defaults` writes (delete for an absent key) followed by one `killall Dock`.
    func restoreCommands() -> [(executable: String, arguments: [String])] {
        var commands: [(executable: String, arguments: [String])] = [
            ("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", autohide ? "true" : "false"]),
        ]
        if let delay {
            commands.append(("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-delay", "-float", String(format: "%.1f", delay)]))
        } else {
            commands.append(("/usr/bin/defaults", ["delete", "com.apple.dock", "autohide-delay"]))
        }
        return commands + [("/usr/bin/killall", ["Dock"])]
    }
}

/// The four native-Dock keys the piggyback layering mode sets (Apple's Dock kept visible at the
/// bottom under KatiKati, so macOS subtracts it from `visibleFrame`). A nil field is a key that is
/// absent, i.e. the system default, which a restore puts back by deleting the key.
struct NativeDockPiggybackKeys: Codable, Equatable {
    var orientation: String?
    var autohide: Bool?
    var tilesize: Int?
    var magnification: Bool?

    /// What the mode writes for a bar `height` points tall.
    static func target(height: Int) -> NativeDockPiggybackKeys {
        NativeDockPiggybackKeys(orientation: "bottom", autohide: false,
                                tilesize: max(16, min(128, height - 8)), magnification: false)
    }

    /// Whether the Dock already shows what `target` asks for. An absent key reads as the system
    /// default: bottom, no autohide, no magnification (tile size has no default worth trusting).
    func satisfies(_ target: NativeDockPiggybackKeys) -> Bool {
        (orientation ?? "bottom") == (target.orientation ?? "bottom")
            && (autohide ?? false) == (target.autohide ?? false)
            && tilesize == target.tilesize
            && (magnification ?? false) == (target.magnification ?? false)
    }

    /// `defaults write` for every set key and `defaults delete` for every absent one, then one
    /// `killall Dock`. Used both to apply the target and to restore the user's original. A delete
    /// exits non-zero when the key is already gone, so callers treat a failed delete as done.
    func commands() -> [(executable: String, arguments: [String])] {
        func write(_ key: String, _ type: String, _ value: String?) -> (executable: String, arguments: [String]) {
            guard let value else { return ("/usr/bin/defaults", ["delete", "com.apple.dock", key]) }
            return ("/usr/bin/defaults", ["write", "com.apple.dock", key, type, value])
        }
        return [
            write("orientation", "-string", orientation),
            write("autohide", "-bool", autohide.map { $0 ? "true" : "false" }),
            write("tilesize", "-int", tilesize.map(String.init)),
            write("magnification", "-bool", magnification.map { $0 ? "true" : "false" }),
            ("/usr/bin/killall", ["Dock"]),
        ]
    }

    /// Lenient decode of the raw `com.apple.dock` values: a value of the wrong type counts as absent.
    static func decode(orientation: Any?, autohide: Any?, tilesize: Any?, magnification: Any?) -> NativeDockPiggybackKeys {
        NativeDockPiggybackKeys(
            orientation: orientation as? String,
            autohide: DefaultsValueParsing.strictBooleanValue(autohide),
            tilesize: DefaultsValueParsing.finiteNumericValue(tilesize).map { Int($0.rounded()) },
            magnification: DefaultsValueParsing.strictBooleanValue(magnification)
        )
    }
}

/// 写系统 Dock 只剩 `apply(delay:)` 一条路径（owner 2026-08-01 定）：菜单里的显隐命令已删掉，
/// 整组由滑块 + 确认行表达——滑块能表达全部状态（常驻 / 秒数 / 不唤醒），命令是冗余的，
/// 而它只切 `autohide` 不碰 `autohide-delay`，字面承诺的「隐藏」大于实际效果，反而误导。
/// 一键显隐交还给系统自己的 ⌥⌘D（macOS 持有，恒生效，且沿用这里写下的延迟档）。
@MainActor
protocol NativeDockPreferencesServicing {
    var isAvailable: Bool { get }
    func apply(delay: Double) throws
    /// 首次引导那一屏的一次性写入：三项各自可选，**整批只重启一次 Dock**（屏幕只闪一次）。
    func apply(recommendations: NativeDockRecommendations) throws
    /// 系统 Dock 当前的自动隐藏状态。nil = 读不到（沙箱等），调用方回退本地存值推导。
    /// 必须读系统实际值：用户随时可用 ⌥⌘D / 系统设置改它，本地存值会过期。
    func currentAutohideState() async -> NativeDockAutohideState?
    /// 只打开系统设置里的 Dock 页面，不修改偏好，也不受写入路径的沙箱门控。
    func openSystemSettings() -> Bool
}

struct SandboxEnvironment {
    var isSandboxed: Bool

    static var current: SandboxEnvironment {
        let key = "com.apple.security.app-sandbox" as CFString
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, key, nil) else {
            return SandboxEnvironment(isSandboxed: false)
        }
        return SandboxEnvironment(isSandboxed: (value as? Bool) == true)
    }
}

@MainActor
final class NativeDockPreferencesService: NativeDockPreferencesServicing {
    /// 系统 Dock 的「不唤醒」落值。刻意用 999 而不是极端浮点，Dock 偏好对后者解析不稳定。
    static let noWakeDelay = 999.0

    private let sandbox: SandboxEnvironment
    private let runner: ShellRunner
    private let autohideReader: @Sendable () -> NativeDockAutohideState?
    private let spaceOrderReader: @Sendable () -> Bool?
    private let urlOpener: URLOpener
    private let defaults: UserDefaults
    private let piggybackReader: @Sendable () -> NativeDockPiggybackKeys?
    static let originalKey = "com.katikati.nativeDock.original"
    /// The user's own orientation / autohide / tile size / magnification before the piggyback layering
    /// mode first changed them; leaving the mode writes them back (kept until then, so a crash or quit
    /// in between loses nothing).
    private static let piggybackTargetKey = "com.katikati.nativeDock.piggybackTarget"
    static let piggybackOriginalKey = "com.katikati.nativeDock.piggybackOriginal"
    /// 54d — the user's own `mru-spaces` before the fixed-order switch was turned on, so turning it off
    /// puts their setting back instead of guessing.
    static let spaceOrderOriginalKey = "com.katikati.nativeDock.mruSpacesOriginal"
    /// The slider delay KatiKati last applied; re-applied on the next launch (the Dock is given back on quit).
    static let desiredDelayKey = "com.katikati.nativeDock.desiredDelay"
    private var startupWrite: Task<Void, Never>?
    private let readerQueue = DispatchQueue(label: "com.katikati.app.native-dock-reader", qos: .userInitiated)

    init(sandbox: SandboxEnvironment = .current,
         runner: @escaping ShellRunner = NativeDockPreferencesService.runProcess,
         autohideReader: @escaping @Sendable () -> NativeDockAutohideState? = { NativeDockPreferencesService.readAutohideStateFromSystem() },
         spaceOrderReader: @escaping @Sendable () -> Bool? = { NativeDockPreferencesService.readMruSpacesFromSystem() },
         urlOpener: @escaping URLOpener = NativeDockPreferencesService.openURL,
         defaults: UserDefaults = .standard,
         piggybackReader: @escaping @Sendable () -> NativeDockPiggybackKeys? = { NativeDockPreferencesService.readPiggybackKeysFromSystem() }) {
        self.defaults = defaults
        self.piggybackReader = piggybackReader
        self.sandbox = sandbox
        self.runner = runner
        self.autohideReader = autohideReader
        self.spaceOrderReader = spaceOrderReader
        self.urlOpener = urlOpener
    }

    var isAvailable: Bool { !sandbox.isSandboxed }

    func currentAutohideState() async -> NativeDockAutohideState? {
        guard isAvailable else { return nil }
        let autohideReader = autohideReader
        let readerQueue = readerQueue
        return await withCheckedContinuation { continuation in
            readerQueue.async {
                continuation.resume(returning: autohideReader())
            }
        }
    }

    /// Monterey 使用「程序坞与菜单栏」，Ventura 及以上映射到「桌面与程序坞」。
    /// 深链失败时交给系统打开 Dock.prefPane；两条路径都不启动子进程。
    func openSystemSettings() -> Bool {
        if let primary = URL(string: "x-apple.systempreferences:com.apple.preference.dock"),
           urlOpener(primary) {
            return true
        }
        return urlOpener(URL(fileURLWithPath: "/System/Library/PreferencePanes/Dock.prefPane"))
    }

    private static func openURL(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    nonisolated static func readAutohideStateFromSystem() -> NativeDockAutohideState? {
        let domain = "com.apple.dock" as CFString
        // 外部修改（⌥⌘D / 系统设置 / killall Dock）不会自动进入本进程的 CFPreferences 缓存，
        // 每次读取前必须先同步，否则可能一直拿到旧值。
        return readAutohideState(
            synchronize: { CFPreferencesAppSynchronize(domain) },
            valueForKey: { key in
                CFPreferencesCopyAppValue(key as CFString, domain)
            }
        )
    }

    /// 注入同步与取值动作，既隔离 CFPreferences I/O，也让同步失败等分支可直接单测。
    nonisolated static func readAutohideState(
        synchronize: () -> Bool,
        valueForKey: (String) -> Any?
    ) -> NativeDockAutohideState? {
        guard synchronize() else { return nil }
        return decodeAutohideState(
            autohideValue: valueForKey("autohide"),
            delayValue: valueForKey("autohide-delay")
        )
    }

    /// 纯解码规则：autohide 缺键代表关闭；存在却不是布尔值代表整份快照不可读。
    /// 开启时，delay 缺键代表系统默认，坏类型代表不可读；关闭时 delay 不影响开关真值。
    nonisolated static func decodeAutohideState(
        autohideValue: Any?,
        delayValue: Any?
    ) -> NativeDockAutohideState? {
        let enabled: Bool
        if let autohideValue {
            guard let decoded = strictBooleanValue(autohideValue) else { return nil }
            enabled = decoded
        } else {
            enabled = false
        }

        if !enabled {
            let delay = delayValue.flatMap { finiteNumericValue($0) }
            return NativeDockAutohideState(enabled: false, delay: delay)
        }

        let delay: Double?
        if let delayValue {
            guard let decoded = finiteNumericValue(delayValue) else { return nil }
            delay = decoded
        } else {
            delay = nil
        }
        return NativeDockAutohideState(enabled: enabled, delay: delay)
    }

    /// 滑块：整档写入。常驻档只关 `autohide`，不写延迟——延迟此时无意义，写了反而覆盖用户原值。
    func apply(delay: Double) throws {
        guard startupWrite == nil else { throw NativeDockPreferencesError.operationInProgress }
        guard isAvailable else { throw NativeDockPreferencesError.sandboxed }
        if delay > AppSettingsStore.neverHideDelay, !hasCapturedOriginal, autohideReader() == nil { return }
        recordBeforeWrite(delay: delay)
        for command in Self.commands(for: delay) {
            try runner(command.executable, command.arguments)
        }
    }

    func apply(recommendations: NativeDockRecommendations) throws {
        guard startupWrite == nil else { throw NativeDockPreferencesError.operationInProgress }
        guard isAvailable else { throw NativeDockPreferencesError.sandboxed }
        if let delay = recommendations.autoHideDelay { recordBeforeWrite(delay: delay) }
        for command in Self.commands(for: recommendations) {
            try runner(command.executable, command.arguments)
        }
    }

    // MARK: restore on quit

    var hasCapturedOriginal: Bool { loadOriginal() != nil }

    private func loadOriginal() -> NativeDockOriginal? {
        defaults.data(forKey: Self.originalKey).flatMap { try? JSONDecoder().decode(NativeDockOriginal.self, from: $0) }
    }

    /// Before KatiKati hides the Dock: remember the user's own setting once (never overwritten by a later
    /// write) and the delay to re-apply next launch. Choosing "always visible" is the user's explicit
    /// state, so it drops both — nothing is left to restore.
    private func recordBeforeWrite(delay: Double) {
        if delay <= AppSettingsStore.neverHideDelay {
            defaults.removeObject(forKey: Self.originalKey)
            defaults.removeObject(forKey: Self.desiredDelayKey)
            return
        }
        if loadOriginal() == nil, let state = autohideReader(),
           let data = try? JSONEncoder().encode(NativeDockOriginal(state)) {
            defaults.set(data, forKey: Self.originalKey)
        }
        defaults.set(delay, forKey: Self.desiredDelayKey)
    }

    /// Quit / "Restore Dock": put the Dock back as it was before KatiKati changed it. Synchronous (it runs
    /// from `applicationWillTerminate`). Keeps `desiredDelay` so the next launch hides it again.
    /// - Parameter forget: also drop the re-apply on next launch (the explicit button).
    @discardableResult
    func restoreOriginal(forget: Bool = false) -> Bool {
        guard isAvailable, startupWrite == nil else { return false }
        if forget, !hasCapturedOriginal { defaults.removeObject(forKey: Self.desiredDelayKey) }
        guard let original = loadOriginal(), let current = autohideReader() else { return false }
        let before = NativeDockAutohideState(enabled: original.autohide, delay: original.delay)
        guard let requested = defaults.object(forKey: Self.desiredDelayKey) as? Double else { return false }
        let appliedDelay = requested >= AppSettingsStore.neverWakeDelay
            ? Self.noWakeDelay
            : AppSettingsStore.snapDelay(requested, fallbackForNonFinite: AppSettingsStore.defaultNativeDockAutoHideDelay)
        if current != before {
            // A partial restore has only original and applied values. Other values belong to macOS or the user.
            guard (current.enabled || current.enabled == before.enabled),
                  current.delay == appliedDelay || current.delay == before.delay else { return false }
            for command in original.restoreCommands() {
                if command.arguments.first == "delete", current.delay == nil { continue }
                do { try runner(command.executable, command.arguments) } catch { return false }
            }
        }
        defaults.removeObject(forKey: Self.originalKey)
        if forget { defaults.removeObject(forKey: Self.desiredDelayKey) }
        return true
    }

    /// Launch: if KatiKati hid the Dock last time and gave it back on quit, hide it again. A leftover
    /// captured original means the last run died uncleanly and the Dock is still hidden — leave it.
    func reapplyDesiredIfNeeded() {
        guard isAvailable, !hasCapturedOriginal,
              let delay = defaults.object(forKey: Self.desiredDelayKey) as? Double else { return }
        try? apply(delay: delay)
    }

    /// Keep startup I/O off main. Explicit writes and quit restoration wait for or defer to this batch.
    func scheduleReapplyDesiredIfNeeded() {
        guard isAvailable, startupWrite == nil, !hasCapturedOriginal,
              let delay = defaults.object(forKey: Self.desiredDelayKey) as? Double else { return }
        let generation = InputSuspension.shared.generation
        let reader = autohideReader
        startupWrite = Task { [weak self] in
            guard let self else { return }
            defer { self.startupWrite = nil }
            guard let before = await Task.detached(priority: .utility, operation: reader).value,
                  InputSuspension.shared.permits(generation),
                  let original = try? JSONEncoder().encode(NativeDockOriginal(before)) else { return }
            self.defaults.set(original, forKey: Self.originalKey)
            let commands = Self.commands(for: delay)
            await Task.detached(priority: .utility) {
                guard InputSuspension.shared.permits(generation) else { return }
                for command in commands {
                    do { try Self.runProcess(executable: command.executable, arguments: command.arguments) }
                    catch {
                        PermissionBootstrap.log.error("Native Dock startup write failed; retaining original")
                        return
                    }
                }
            }.value
        }
    }

    func awaitPendingStartupWrite() async {
        await startupWrite?.value
    }

    static let restartDockCommand: (executable: String, arguments: [String]) = ("/usr/bin/killall", ["Dock"])

    // MARK: - Piggyback layering mode (confirmed by the user in Settings before it is selected)

    /// Sets the Dock up for the piggyback mode. Records the user's own values once, the first time,
    /// and writes (restarting the Dock) only when the Dock does not already match, so re-selecting
    /// the mode or relaunching with it on does not flash the Dock.
    /// - Returns: whether anything was written.
    @discardableResult
    func applyPiggyback(height: Int) throws -> Bool {
        guard startupWrite == nil else { throw NativeDockPreferencesError.operationInProgress }
        guard isAvailable else { throw NativeDockPreferencesError.sandboxed }
        let target = NativeDockPiggybackKeys.target(height: height)
        let current = piggybackReader()
        if let current, current.satisfies(target) { return false }
        if defaults.data(forKey: Self.piggybackOriginalKey) == nil {
            // Never change what could not be put back.
            guard let current, let data = try? JSONEncoder().encode(current) else { return false }
            defaults.set(data, forKey: Self.piggybackOriginalKey)
        }
        if let data = try? JSONEncoder().encode(target) { defaults.set(data, forKey: Self.piggybackTargetKey) }
        for command in target.commands() {
            try runner(command.executable, command.arguments)
        }
        return true
    }

    /// Leaving the piggyback mode: put back what `applyPiggyback` recorded, then forget it.
    /// - Returns: whether there was anything to restore.
    @discardableResult
    func restorePiggyback() -> Bool {
        guard isAvailable, startupWrite == nil,
              let data = defaults.data(forKey: Self.piggybackOriginalKey),
              let original = try? JSONDecoder().decode(NativeDockPiggybackKeys.self, from: data),
              let targetData = defaults.data(forKey: Self.piggybackTargetKey),
              let target = try? JSONDecoder().decode(NativeDockPiggybackKeys.self, from: targetData),
              let current = piggybackReader() else { return false }
        guard current.orientation == original.orientation || current.orientation == target.orientation,
              current.autohide == original.autohide || current.autohide == target.autohide,
              current.tilesize == original.tilesize || current.tilesize == target.tilesize,
              current.magnification == original.magnification || current.magnification == target.magnification
        else { return false }
        for command in original.commands() where current != original {
            if command.arguments.first == "delete" {
                try? runner(command.executable, command.arguments)
            } else {
                do { try runner(command.executable, command.arguments) } catch { return false }
            }
        }
        defaults.removeObject(forKey: Self.piggybackOriginalKey)
        defaults.removeObject(forKey: Self.piggybackTargetKey)
        return true
    }

    nonisolated static func readPiggybackKeysFromSystem() -> NativeDockPiggybackKeys? {
        let domain = "com.apple.dock" as CFString
        guard CFPreferencesAppSynchronize(domain) else { return nil }
        func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, domain) }
        return NativeDockPiggybackKeys.decode(orientation: value("orientation"), autohide: value("autohide"),
                                              tilesize: value("tilesize"), magnification: value("magnification"))
    }

    // MARK: - 54d fixed Space order

    /// Whether Spaces currently keep a fixed order (`mru-spaces false`). nil = unreadable.
    func fixedSpaceOrderState() async -> Bool? {
        guard isAvailable else { return nil }
        let reader = spaceOrderReader
        let queue = readerQueue
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: reader().map { !$0 }) }
        }
    }

    /// Fixed order on: remember the user's `mru-spaces` once, then write ours. Off: write that value
    /// back and forget it. With nothing remembered there is nothing to put back, so nothing runs.
    func setFixedSpaceOrder(_ fixed: Bool) throws {
        guard startupWrite == nil else { throw NativeDockPreferencesError.operationInProgress }
        guard isAvailable else { throw NativeDockPreferencesError.sandboxed }
        let remembered = defaults.object(forKey: Self.spaceOrderOriginalKey) as? Bool
        guard let current = spaceOrderReader() else { return }
        if fixed {
            if remembered == nil { defaults.set(current, forKey: Self.spaceOrderOriginalKey) }
            guard current else { return }
        } else {
            guard let remembered else { return }
            if current == remembered {
                defaults.removeObject(forKey: Self.spaceOrderOriginalKey)
                return
            }
            guard !current else { return }
        }
        for command in Self.spaceOrderCommands(fixed: fixed, original: remembered) {
            try runner(command.executable, command.arguments)
        }
        if !fixed { defaults.removeObject(forKey: Self.spaceOrderOriginalKey) }
    }

    /// Pure: one `defaults write` plus exactly one Dock restart. `original` is what the user had before;
    /// turning the switch off with nothing remembered produces no command at all.
    nonisolated static func spaceOrderCommands(fixed: Bool, original: Bool?) -> [(executable: String, arguments: [String])] {
        let mruSpaces: Bool
        if fixed {
            mruSpaces = false
        } else if let original {
            mruSpaces = original
        } else {
            return []
        }
        return [
            ("/usr/bin/defaults", ["write", "com.apple.dock", "mru-spaces", "-bool", mruSpaces ? "true" : "false"]),
            restartDockCommand,
        ]
    }

    nonisolated static func readMruSpacesFromSystem() -> Bool? {
        let domain = "com.apple.dock" as CFString
        return readMruSpaces(
            synchronize: { CFPreferencesAppSynchronize(domain) },
            valueForKey: { CFPreferencesCopyAppValue($0 as CFString, domain) }
        )
    }

    /// Pure decode: an absent key is the system default (automatic), anything that is not a boolean is
    /// unreadable — never a silent "off".
    nonisolated static func readMruSpaces(synchronize: () -> Bool, valueForKey: (String) -> Any?) -> Bool? {
        guard synchronize() else { return nil }
        guard let value = valueForKey("mru-spaces") else { return true }
        return strictBooleanValue(value)
    }

    static func commands(for delay: Double) -> [(executable: String, arguments: [String])] {
        autohideWriteCommands(for: delay) + [restartDockCommand]
    }

    /// 引导那一屏：三项各自可选，命令按 autohide → mineffect → minimize-to-application 排，
    /// **末尾只追加一条 `killall Dock`**。每写一项就重启一次的话，用户会看到屏幕连闪三下。
    /// 一项都没勾就返回空数组——不写、不重启、不闪。
    static func commands(for recommendations: NativeDockRecommendations) -> [(executable: String, arguments: [String])] {
        guard !recommendations.isEmpty else { return [] }

        var commands: [(executable: String, arguments: [String])] = []
        if let delay = recommendations.autoHideDelay {
            commands += autohideWriteCommands(for: delay)
        }
        if recommendations.minimizeEffectScale {
            commands.append(("/usr/bin/defaults", ["write", "com.apple.dock", "mineffect", "-string", "scale"]))
        }
        if recommendations.minimizeIntoAppIcon {
            commands.append(("/usr/bin/defaults", ["write", "com.apple.dock", "minimize-to-application", "-bool", "true"]))
        }
        return commands + [restartDockCommand]
    }

    /// 只有写入部分，不含 `killall`——好让多组写入合并成一次重启。
    private static func autohideWriteCommands(enabled: Bool) -> [(executable: String, arguments: [String])] {
        [("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", enabled ? "true" : "false"])]
    }

    private static func autohideWriteCommands(for delay: Double) -> [(executable: String, arguments: [String])] {
        if delay <= AppSettingsStore.neverHideDelay {
            return autohideWriteCommands(enabled: false)
        }

        let effectiveDelay = delay >= AppSettingsStore.neverWakeDelay
            ? noWakeDelay
            : AppSettingsStore.snapDelay(delay, fallbackForNonFinite: AppSettingsStore.defaultNativeDockAutoHideDelay)
        return [
            ("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", "true"]),
            ("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-delay", "-float", String(format: "%.1f", effectiveDelay)]),
        ]
    }

    nonisolated private static func runProcess(executable: String, arguments: [String]) throws {
        guard BoundedSystemCommand.run(executable, arguments, timeout: 1.5) != nil else {
            throw NativeDockPreferencesError.commandFailed(executable: executable, status: -1)
        }
    }

    nonisolated private static func strictBooleanValue(_ value: Any) -> Bool? {
        DefaultsValueParsing.strictBooleanValue(value)
    }

    nonisolated private static func finiteNumericValue(_ value: Any) -> Double? {
        DefaultsValueParsing.finiteNumericValue(value)
    }
}

/// 冻结键：`d08e8d6` 的「彻底隐藏」曾用这三个键记录隐藏前的精确 delay。滑块回归后这套快照
/// 不再需要，但**不读、不写、也不删**——已有用户机器上可能存着精确旧值（如 0.75，滑块 0.1 步进
/// 本来就表达不了），删掉既丢值又破坏 `git revert d08e8d6` 的数据边界。留作孤儿键，无害。
/// 要做有损迁移必须先问 owner。这里只保留名字，防止将来撞键。
///
/// - `com.katikati.nativeDock.restoreDelay.captured`
/// - `com.katikati.nativeDock.restoreDelay.present`
/// - `com.katikati.nativeDock.restoreDelay.value`

/// 系统 Dock 里钉住的应用（`com.apple.dock` → `persistent-apps`），**Dock 顺序**。
///
/// 任务条把它们当成自家的「保留」启动器显示（同一种卡、同一个 `app-\(bid)` id），所以没运行的
/// 应用也留着图标——就是 Dock 上那一排（owner 2026-10-15：*"use the mac dock spacing and look for
/// the icons in dock"*）。
///
/// 不是我们的设置，也不落盘：记录在系统 Dock 里，用户取消钉住就没了。读不到（沙箱 / 键不存在）
/// 返回空数组，任务条照旧只有自己的保留列表。
///
/// 和 `readAutohideStateFromSystem()` 同一套口径：先 `CFPreferencesAppSynchronize` 再取值——外部
/// 改动（系统设置 / 拖进 Dock）不会自动进本进程的缓存。
enum NativeDockPinnedApps {
    private static let domain = "com.apple.dock" as CFString
    private static let key = "persistent-apps"

    static func read(
        synchronize: () -> Bool = { CFPreferencesAppSynchronize(domain) },
        value: () -> Any? = { CFPreferencesCopyAppValue(key as CFString, domain) },
        bundleIDForURL: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    ) -> [String] {
        guard synchronize() else { return [] }
        return decode(value(), bundleIDForURL: bundleIDForURL)
    }

    /// 纯解码：`tile-data.file-data._CFURLString` → bundle id，保持 Dock 顺序，去重；不是 app 的
    /// 磁贴（文件夹、网页链接、`Bundle(url:)` 认不出的）直接跳过。
    static func decode(
        _ value: Any?,
        bundleIDForURL: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    ) -> [String] {
        guard let tiles = value as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for tile in tiles {
            // 值里的路径是百分号编码的（`Google%20Chrome.app`），`URL(string:)` 解码后再交给 Bundle。
            guard let raw = (tile["tile-data"] as? [String: Any])
                .flatMap({ $0["file-data"] as? [String: Any] })
                .flatMap({ $0["_CFURLString"] as? String }),
                let url = URL(string: raw),
                let bundleID = bundleIDForURL(url) else { continue }
            let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }
}

enum NativeDockPreferencesError: LocalizedError {
    case operationInProgress
    case sandboxed
    case commandFailed(executable: String, status: Int32)

    var errorDescription: String? {
        switch self {
        case .operationInProgress: return String(localized: "The Dock is applying a previous change. Try again after it finishes.")
        case .sandboxed:
            return String(localized: "Dock settings can’t be changed directly from a sandboxed environment.")
        case .commandFailed(let executable, let status):
            return String(format: String(localized: "%@ failed (status code %d)."), executable, status)
        }
    }
}
