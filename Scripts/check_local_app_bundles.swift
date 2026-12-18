import Darwin
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
let dryRun = arguments.first == "--dry-run"
if dryRun { arguments.removeFirst() }
guard !arguments.contains(where: { $0.hasPrefix("-") }) else {
    fputs("Usage: swift Scripts/check_local_app_bundles.swift [--dry-run] [folder ...]\n", stderr)
    exit(2)
}
let extraFolders = arguments
let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
let keepers = ["com.katikati.app": "KatiKati.app", "com.wijeti.Wijeti": "Wijeti.app"]
var needsAttention = false

func warn(_ message: String) {
    fputs("Local app check: \(message)\n", stderr)
    needsAttention = true
}

func appID(_ url: URL) -> String? {
    guard let bundle = Bundle(url: url),
          bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
          let id = bundle.bundleIdentifier, keepers[id] != nil else { return nil }
    return id
}

func run(_ executable: String, _ arguments: [String]) -> String? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    do { try process.run() } catch { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

func codesign(_ arguments: [String], at url: URL) -> String? {
    run("/usr/bin/codesign", arguments + [url.path])
}

func canonicalPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

func designatedRequirement(_ url: URL) -> String? {
    guard let output = codesign(["-d", "-r-"], at: url) else { return nil }
    for rawLine in output.split(separator: "\n") {
        let line = rawLine.hasPrefix("# ") ? rawLine.dropFirst(2) : rawLine
        if line.hasPrefix("designated => ") {
            return String(line.dropFirst("designated => ".count))
        }
    }
    return nil
}

func isCertificateSigned(_ url: URL) -> Bool {
    codesign(["--display", "--verbose=2"], at: url)?.contains("\nAuthority=") == true
}

// Verified keepers: bundle ID -> designated signing requirement.
var verifiedKeepers: [String: (path: String, requirement: String)] = [:]
for (id, name) in keepers.sorted(by: { $0.key < $1.key }) {
    let url = applications.appendingPathComponent(name)
    guard fm.fileExists(atPath: url.path) else {
        print("Local app check: \(url.path) is not installed.")
        continue
    }
    guard url.path == url.resolvingSymlinksInPath().path, appID(url) == id,
          codesign(["--verify", "--strict"], at: url) != nil,
          isCertificateSigned(url),
          let requirement = designatedRequirement(url) else {
        warn("\(url.path) is not a verified certificate-signed app. Its other copies will be kept.")
        continue
    }
    verifiedKeepers[id] = (url.path, requirement)
    print("Local app check: keeping \(url.path)")
}

// Do not search app data or Trash. Keep the scan to install locations and local build output.
let defaultRoots = [applications,
                    home.appendingPathComponent("Applications"),
                    home.appendingPathComponent("Downloads"),
                    project.appendingPathComponent("build"),
                    project.deletingLastPathComponent().appendingPathComponent("Wijeti/build"),
                    home.appendingPathComponent("Wijeti/build"),
                    home.appendingPathComponent("Library/Developer/Xcode/DerivedData")]
let extraRoots = extraFolders.map {
    URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
}
var roots: [URL] = []
for root in defaultRoots where fm.fileExists(atPath: root.path) {
    guard root.resolvingSymlinksInPath().path == root.path else {
        warn("Skipping linked search folder: \(root.path)")
        continue
    }
    roots.append(root)
}
for root in extraRoots {
    guard fm.fileExists(atPath: root.path) else {
        warn("Search folder not found: \(root.path)")
        continue
    }
    roots.append(root)
}

var candidates = Set<String>()
for root in roots {
    guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                      options: [.skipsPackageDescendants], errorHandler: { url, error in
        warn("Could not scan \(url.path): \(error.localizedDescription)")
        return true
    }) else {
        warn("Could not scan \(root.path)")
        continue
    }
    for case let url as URL in entries {
        guard url.pathExtension.lowercased() == "app" else { continue }
        entries.skipDescendants()
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink == false,
              appID(url) != nil else { continue }
        candidates.insert(url.path)
    }
}

guard let processList = run("/bin/ps", ["-axww", "-o", "comm="]) else {
    warn("Could not list running processes. No duplicates were moved.")
    exit(1)
}
let runningCommands = Set(processList.split(separator: "\n").map {
    $0.trimmingCharacters(in: .whitespaces)
}.filter { $0.hasPrefix("/") }.map(canonicalPath))

for path in candidates.sorted() {
    let url = URL(fileURLWithPath: path)
    guard let id = appID(url), let name = keepers[id] else { continue }
    let keeperPath = applications.appendingPathComponent(name).path
    guard path != keeperPath else { continue }
    guard let keeper = verifiedKeepers[id] else {
        warn("Leaving duplicate at \(path): \(keeperPath) is not a verified signed copy.")
        continue
    }
    // Keep a certificate-signed copy with a different identity: its permissions are its own.
    // Ad-hoc and unsigned duplicates are stale build output, so they can still be moved.
    if isCertificateSigned(url) {
        guard let requirement = designatedRequirement(url), requirement == keeper.requirement else {
            warn("Leaving duplicate at \(path): its signing certificate differs from \(keeper.path).")
            continue
        }
    }
    let canonical = canonicalPath(path)
    let prefix = canonical + "/"
    if runningCommands.contains(where: { $0 == canonical || $0.hasPrefix(prefix) }) {
        warn("Leaving running duplicate at \(path). Quit it and run this check again.")
        continue
    }
    if dryRun {
        print("Local app check: would move duplicate to Trash: \(path)")
        continue
    }
    do {
        try fm.trashItem(at: url, resultingItemURL: nil)
        print("Local app check: moved duplicate to Trash: \(path)")
    } catch {
        warn("Could not move duplicate to Trash: \(path): \(error.localizedDescription)")
    }
}
exit(needsAttention ? 1 : 0)
