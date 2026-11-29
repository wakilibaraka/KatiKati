import Foundation

enum WebDAVBackupStatus: Equatable {
    case idle
    case checking
    case backingUp
    case restoring
    case success(String)
    case failure(String)

    var isWorking: Bool {
        self == .checking || self == .backingUp || self == .restoring
    }
}

/// Scheduled WebDAV backup and restore (Phase 67A–C). Passwords live only in
/// `WebDAVCredentialStore`; remote snapshots are ordinary `WebDAVSyncEnvelope` JSON files.
@MainActor
final class WebDAVBackupService: ObservableObject {
    static let shared = WebDAVBackupService()

    enum ServiceError: Error, LocalizedError, Equatable {
        case notConfigured
        case noPassword
        case noRemoteData
        case badPayload
        case missingSystemSettingsFile
        case rollbackFailed(URL)

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Enter the WebDAV server address first."
            case .noPassword: return "Enter the password for this WebDAV server."
            case .noRemoteData: return "No KatiKati sync files were found on the server."
            case .badPayload: return "A sync file on the server is damaged."
            case .missingSystemSettingsFile: return "A KatiKati backup inside the sync file is missing."
            case .rollbackFailed(let backup): return "Restore could not roll back every file. Safety backup: \(backup.path)"
            }
        }
    }

    @Published var settings: WebDAVSyncSettings {
        didSet { settings.save(defaults: defaults) }
    }
    @Published var serverURL: String {
        didSet { defaults.set(serverURL, forKey: WebDAVSyncKeys.serverURL) }
    }
    @Published var username: String {
        didSet { defaults.set(username, forKey: WebDAVSyncKeys.username) }
    }
    @Published private(set) var status: WebDAVBackupStatus = .idle
    @Published private(set) var lastRun: Date?

    let supportDirectory: URL
    private let defaults: UserDefaults
    private let session: URLSession
    private let passwordOverride: String?
    private var scheduler: Timer?
    private var isRunning = false

    init(
        defaults: UserDefaults = .standard,
        supportDirectory: URL? = nil,
        startScheduler: Bool = false,
        session: URLSession = .shared,
        passwordOverride: String? = nil
    ) {
        self.defaults = defaults
        self.session = session
        self.passwordOverride = passwordOverride
        let base = supportDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                .map { $0.appendingPathComponent("KatiKati", isDirectory: true) }
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.supportDirectory = base
        self.settings = .load(defaults: defaults)
        self.serverURL = defaults.string(forKey: WebDAVSyncKeys.serverURL) ?? ""
        self.username = defaults.string(forKey: WebDAVSyncKeys.username) ?? ""
        self.lastRun = defaults.object(forKey: WebDAVSyncKeys.lastRun) as? Date
        if startScheduler { self.startScheduler() }
    }

    // MARK: - Credentials

    func savePassword(_ password: String) throws {
        try WebDAVCredentialStore.save(password: password, server: serverURL)
    }

    func deletePassword() {
        WebDAVCredentialStore.delete(server: serverURL)
    }

    func storedPassword() -> String? {
        if let passwordOverride { return passwordOverride }
        return WebDAVCredentialStore.password(server: serverURL)
    }

    private func makeClient() throws -> WebDAVClient {
        let address = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { throw ServiceError.notConfigured }
        guard let password = storedPassword() else { throw ServiceError.noPassword }
        guard let client = WebDAVClient(
            serverURL: address,
            credentials: WebDAVCredentials(username: username, password: password),
            session: session
        ) else { throw ServiceError.notConfigured }
        return client
    }

    private var backupService: SettingsBackupService {
        SettingsBackupService(
            defaults: defaults,
            supportDirectory: supportDirectory,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        )
    }

    // MARK: - Operations

    func testConnection() async {
        guard !isRunning else { return }
        isRunning = true
        status = .checking
        defer { isRunning = false }
        do {
            try await makeClient().checkConnection()
            status = .success(String(localized: "Connected to the WebDAV server."))
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    func backupNow() async {
        guard !isRunning else { return }
        isRunning = true
        status = .backingUp
        defer { isRunning = false }
        do {
            let client = try makeClient()
            let plan = WebDAVSyncPlan.upload(settings)
            try await client.ensureDirectory(plan.remoteRoot)
            try await client.ensureDirectory(WebDAVSyncPlanner.join(plan.remoteRoot, plan.deviceSlug))
            var uploaded = 0
            for item in plan.items {
                let envelope = try makeEnvelope(for: item.domain)
                let data = try JSONEncoder().encode(envelope)
                try await client.put(data, to: item.remotePath)
                uploaded += 1
            }
            let manifest = WebDAVSyncManifest(
                schema: WebDAVSyncEnvelope.currentSchema,
                deviceName: settings.deviceName,
                homeDirectory: NSHomeDirectory(),
                savedAt: Date(),
                domains: plan.items.map(\.domain)
            )
            try await client.put(JSONEncoder().encode(manifest), to: plan.manifestPath)
            defaults.set(Date(), forKey: WebDAVSyncKeys.lastRun)
            lastRun = Date()
            status = .success(String(
                format: String(localized: "Backed up %lld parts to the WebDAV server."),
                uploaded
            ))
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    func restoreNow() async {
        guard !isRunning else { return }
        isRunning = true
        status = .restoring
        defer { isRunning = false }
        do {
            let client = try makeClient()
            let plan = WebDAVSyncPlan.restore(settings)
            // Download everything before touching local data, so a dropped connection changes nothing.
            var envelopes: [WebDAVSyncEnvelope] = []
            let mode = settings.restoreMode
            for item in plan.items {
                do {
                    let data = try await client.get(item.remotePath)
                    let envelope = try JSONDecoder().decode(WebDAVSyncEnvelope.self, from: data)
                    guard envelope.schema <= WebDAVSyncEnvelope.currentSchema, envelope.domain == item.domain else {
                        throw ServiceError.badPayload
                    }
                    envelopes.append(envelope)
                } catch WebDAVError.notFound {
                    continue
                } catch WebDAVError.status(404) {
                    continue
                }
            }
            guard !envelopes.isEmpty else { throw ServiceError.noRemoteData }
            try apply(envelopes, mode: mode)
            status = .success(String(localized: "Restored from the WebDAV server. Restart KatiKati to finish applying the settings."))
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    // MARK: - Scheduling

    func startScheduler() {
        scheduler?.invalidate()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.runIfDue() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        scheduler = timer
    }

    func stopScheduler() {
        scheduler?.invalidate()
        scheduler = nil
    }

    private func runIfDue() async {
        guard settings.schedule != .off, !isRunning,
              let interval = settings.schedule.interval,
              !serverURL.isEmpty,
              storedPassword() != nil
        else { return }
        if let lastRun, Date().timeIntervalSince(lastRun) < interval { return }
        await backupNow()
    }

    // MARK: - Envelopes

    func makeEnvelope(for domain: WebDAVSyncDomain) throws -> WebDAVSyncEnvelope {
        var envelope = WebDAVSyncEnvelope(domain: domain, deviceName: settings.deviceName)
        switch domain {
        case .desktopBoxesAndStyles:
            if let data = try? Data(contentsOf: supportDirectory.appendingPathComponent("desktop-boxes.json")) {
                envelope.files["desktop-boxes.json"] = data
            }
            envelope.defaults = desktopDefaults()
        case .todos:
            if let data = try? Data(contentsOf: supportDirectory.appendingPathComponent("tasks.json")) {
                envelope.files["tasks.json"] = data
            }
        case .quickCaptureAndNotes:
            if let data = try? Data(contentsOf: supportDirectory.appendingPathComponent("desktop-capture.json")) {
                envelope.files["desktop-capture.json"] = data
            }
            for note in noteFiles() {
                envelope.files["Notes/" + note.lastPathComponent] = try? Data(contentsOf: note)
            }
        case .settingsAndShortcuts:
            var backup = backupService.makeBackup(categories: [.settingsAndShortcuts, .barAndLauncher])
            // Desktop boxes/capture and desktop appearance are their own domains; keep them out of the
            // settings payload so disabling one of those toggles really leaves it untouched.
            backup.files = [:]
            backup.defaults = backup.defaults.filter { !$0.key.hasPrefix("com.katikati.desktop.") }
            envelope.files["settings.katikati"] = try backup.encoded()
            envelope.defaults = backup.defaults
        }
        return envelope
    }

    private func desktopDefaults() -> [String: BackupValue] {
        let domain = Bundle.main.bundleIdentifier ?? "com.katikati.app"
        let all = defaults.persistentDomain(forName: domain) ?? [:]
        var values: [String: BackupValue] = [:]
        for (key, value) in all where key.hasPrefix("com.katikati.desktop.") {
            guard !SettingsBackupKeys.isExcluded(key), let converted = BackupValue(propertyList: value) else { continue }
            values[key] = converted
        }
        return values
    }

    private func noteFiles() -> [URL] {
        let directory = supportDirectory.appendingPathComponent("Notes", isDirectory: true)
        guard AppRemovalPlanner.isWithinAllowedBoundary(directory, allowedRoots: [supportDirectory]),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: directory.path)) == nil,
              let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries.filter { url in
            guard Self.isNoteFile("Notes/" + url.lastPathComponent) else { return false }
            return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    // MARK: - Applying

    private func apply(_ envelopes: [WebDAVSyncEnvelope], mode: WebDAVRestoreMode) throws {
        var files: [(target: URL, original: Data?, replacement: Data)] = []
        var desktop: [String: BackupValue]?
        var settingsBackup: SettingsBackupFile?

        for envelope in envelopes {
            let file: String?
            switch envelope.domain {
            case .desktopBoxesAndStyles:
                file = "desktop-boxes.json"
                desktop = envelope.defaults
            case .todos:
                file = "tasks.json"
            case .quickCaptureAndNotes:
                file = "desktop-capture.json"
                for (name, data) in envelope.files.sorted(by: { $0.key < $1.key }) where Self.isNoteFile(name) {
                    let target = supportDirectory.appendingPathComponent(name)
                    // Foundation can leave parent symlinks unresolved when the leaf does not exist yet.
                    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: target.deletingLastPathComponent().path)) == nil else {
                        throw ServiceError.badPayload
                    }
                    let original = try readOriginal(target)
                    if mode == .merge, original != nil { continue }
                    files.append((target, original, data))
                }
            case .settingsAndShortcuts:
                guard let data = envelope.files["settings.katikati"] else { throw ServiceError.missingSystemSettingsFile }
                var backup = try SettingsBackupFile.decode(data)
                backup.files = [:]
                backup.defaults = backup.defaults.filter { !$0.key.hasPrefix("com.katikati.desktop.") }
                settingsBackup = backup
                file = nil
            }

            if let file, let raw = envelope.files[file] {
                let target = supportDirectory.appendingPathComponent(file)
                let original = try readOriginal(target)
                let remote = envelope.domain == .desktopBoxesAndStyles
                    ? WebDAVSyncPlanner.remapHomePaths(in: raw, from: envelope.homeDirectory, to: NSHomeDirectory()) ?? raw
                    : raw
                if let data = WebDAVSyncPlanner.mergedFileData(local: original, remote: remote, mode: mode) {
                    files.append((target, original, data))
                }
            }
        }

        let safety = try backupService.writeSafetyBackup(
            categories: [.settingsAndShortcuts, .barAndLauncher, .tasks], notesPassword: nil
        )
        var written = 0
        do {
            for file in files {
                try FileManager.default.createDirectory(at: file.target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.replacement.write(to: file.target, options: .atomic)
                written += 1
            }
            if var backup = settingsBackup {
                for (key, value) in desktopDefaults() { backup.defaults[key] = value }
                let categories: Set<BackupCategory> = [.settingsAndShortcuts, .barAndLauncher]
                switch mode {
                case .merge: try backupService.merge(backup, categories: categories)
                case .snapshotFaithful: try backupService.restore(backup, categories: categories)
                }
            }
            if let desktop { applyDefaults(desktop, prefixes: ["com.katikati.desktop."], mode: mode) }
        } catch {
            var rollbackFailed = false
            for file in files.prefix(written).reversed() {
                do {
                    if let original = file.original {
                        try original.write(to: file.target, options: .atomic)
                    } else {
                        try FileManager.default.removeItem(at: file.target)
                    }
                } catch {
                    rollbackFailed = true
                }
            }
            if rollbackFailed { throw ServiceError.rollbackFailed(safety) }
            throw error
        }
    }

    private static func isNoteFile(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.first == "Notes" && SettingsBackupFile.isSafeFileName(name)
            && (name as NSString).pathExtension == NotesStore.fileExtension
    }

    private func readOriginal(_ target: URL) throws -> Data? {
        guard AppRemovalPlanner.isWithinAllowedBoundary(target, allowedRoots: [supportDirectory]),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) == nil else {
            throw ServiceError.badPayload
        }
        do {
            return try Data(contentsOf: target)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func applyDefaults(_ incoming: [String: BackupValue], prefixes: [String], mode: WebDAVRestoreMode) {
        let domain = Bundle.main.bundleIdentifier ?? "com.katikati.app"
        let existing = defaults.persistentDomain(forName: domain) ?? [:]
        let remote = incoming.filter { key, _ in
            prefixes.contains(where: key.hasPrefix) && !SettingsBackupKeys.isExcluded(key)
        }
        if mode == .snapshotFaithful {
            for key in existing.keys where prefixes.contains(where: key.hasPrefix) && !SettingsBackupKeys.isExcluded(key) {
                if remote[key] == nil { defaults.removeObject(forKey: key) }
            }
        }
        for (key, value) in remote { defaults.set(value.propertyList, forKey: key) }
    }
}

extension WebDAVSyncDomain {
    /// User-facing name used by the WebDAV settings card.
    var displayName: String {
        switch self {
        case .desktopBoxesAndStyles: return String(localized: "Desktop Boxes & Styles")
        case .todos: return String(localized: "Todos")
        case .quickCaptureAndNotes: return String(localized: "Quick Capture & Notes")
        case .settingsAndShortcuts: return String(localized: "Settings & Shortcuts")
        }
    }
}
