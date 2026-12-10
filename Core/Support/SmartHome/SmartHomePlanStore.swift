import Foundation

// HC-1a — where the plan lives.
//
// One JSON file under Application Support, written atomically, plus import and export. The store owns
// the plan in memory; this type owns only the bytes, so a broken file can never take the app down: an
// unreadable plan is reported and the demo home stands in.
// Dual-compiled (App + Tests).

enum SmartHomePlanStoreError: LocalizedError, Equatable, Sendable {
    case unreadable

    var errorDescription: String? {
        switch self {
        case .unreadable: return String(localized: "That file is not a smart home plan.")
        }
    }
}

final class SmartHomePlanStore: @unchecked Sendable {
    /// `~/Library/Application Support/KatiKati/SmartHome/plan.json`
    let fileURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? Self.defaultDirectory()
        fileURL = base.appendingPathComponent("plan.json", isDirectory: false)
    }

    static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("KatiKati/SmartHome", isDirectory: true)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Reads the saved plan, or the demo home when there is no file yet. A file that exists but does
    /// not decode throws, so the caller can say so instead of quietly replacing the owner's home.
    func load() throws -> SmartHomePlan {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .demo }
        return try decode(Data(contentsOf: fileURL))
    }

    func save(_ plan: SmartHomePlan) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try Self.encoder.encode(plan)
        try data.write(to: fileURL, options: [.atomic])
    }

    func decode(_ data: Data) throws -> SmartHomePlan {
        do {
            let plan = try JSONDecoder().decode(SmartHomePlan.self, from: data)
            guard !plan.rooms.isEmpty else { throw SmartHomePlanStoreError.unreadable }
            return plan
        } catch let error as SmartHomePlanStoreError {
            throw error
        } catch {
            throw SmartHomePlanStoreError.unreadable
        }
    }

    func encode(_ plan: SmartHomePlan) throws -> Data {
        try Self.encoder.encode(plan)
    }

    /// Removing the file is how "Reset Demo Home" starts from nothing; a missing file already loads
    /// the demo home, so this leaves no half-state behind.
    func deleteFileIfPresent() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
