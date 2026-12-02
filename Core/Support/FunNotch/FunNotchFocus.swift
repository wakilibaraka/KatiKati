import Foundation

// FunNotch preset — focus sessions, the week chart's arithmetic, and the
// unprivileged site blocklist (`Sources/Managers/FocusManager.swift`,
// `JoshuaT1105/FunNotch`, GPL-3.0; see NOTICE).
//
// FunNotch blocks sites without root: it never touches `/etc/hosts` and needs no
// network extension. It asks a browser for its open tabs over AppleScript and
// sends a match to a locally generated page. Only the decision is here — the
// AppleScript and the app hiding live in the App layer, behind an opt-in switch.

enum FunNotchFocusPhase: String, CaseIterable, Codable, Sendable, Identifiable {
    case focus, shortBreak, longBreak

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focus: return String(localized: "Focus")
        case .shortBreak: return String(localized: "Short Break")
        case .longBreak: return String(localized: "Long Break")
        }
    }

    var isBreak: Bool { self != .focus }
}

struct FunNotchFocusPlan: Equatable, Sendable {
    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    /// A long break replaces the short one every this many focus sessions.
    var cycleLength = 4

    static let standard = FunNotchFocusPlan()

    func duration(for phase: FunNotchFocusPhase) -> Int {
        switch phase {
        case .focus: return max(1, focusMinutes) * 60
        case .shortBreak: return max(1, shortBreakMinutes) * 60
        case .longBreak: return max(1, longBreakMinutes) * 60
        }
    }

    /// The phase that follows `phase`, given how many focus sessions are done in
    /// this cycle. Breaks always return to focus.
    func next(after phase: FunNotchFocusPhase, completedInCycle: Int) -> FunNotchFocusPhase {
        guard phase == .focus else { return .focus }
        let cycle = max(1, cycleLength)
        return completedInCycle % cycle == cycle - 1 ? .longBreak : .shortBreak
    }

    /// The five-second skip `FocusManager.skipBreak()` performs: a break hands
    /// straight back to focus.
    func skipped(from phase: FunNotchFocusPhase, completedInCycle: Int) -> FunNotchFocusPhase {
        phase.isBreak ? .focus : next(after: phase, completedInCycle: completedInCycle)
    }
}

/// Per-day focus totals, so the week chart and the streak are arithmetic rather
/// than a stored running counter that drifts.
enum FunNotchFocusLog {
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Seconds focused on each of the last seven days, oldest first.
    static func week(_ log: [String: Int], asOf date: Date = Date(), calendar: Calendar = .current) -> [Int] {
        (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else { return nil }
            return log[dayKey(day, calendar: calendar)] ?? 0
        }
    }

    /// Consecutive days with any focus time, counting back from today. A blank
    /// today does not break the streak until tomorrow — the streak is not shown
    /// as broken first thing in the morning.
    static func streak(_ log: [String: Int], asOf date: Date = Date(), calendar: Calendar = .current) -> Int {
        var streak = 0
        var cursor = date
        if (log[dayKey(cursor, calendar: calendar)] ?? 0) == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        while (log[dayKey(cursor, calendar: calendar)] ?? 0) > 0 {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// Older than a year is pruned: plenty for any streak, and still a tiny file.
    static func trimmed(_ log: [String: Int], asOf date: Date = Date(), calendar: Calendar = .current) -> [String: Int] {
        guard let cutoff = calendar.date(byAdding: .day, value: -366, to: date) else { return log }
        let key = dayKey(cutoff, calendar: calendar)
        return log.filter { $0.key >= key }
    }
}

/// The site side of FunNotch's blocker, unprivileged.
enum FunNotchSiteBlocklist {
    /// Comparing hosts ignores case, a leading `www.`, a trailing dot and the port.
    static func host(of urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var candidate = trimmed
        if let range = candidate.range(of: "://") {
            candidate = String(candidate[range.upperBound...])
        }
        // Drop userinfo, then the path and everything after it.
        if let at = candidate.firstIndex(of: "@") {
            candidate = String(candidate[candidate.index(after: at)...])
        }
        if let slash = candidate.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            candidate = String(candidate[..<slash])
        }
        if let colon = candidate.firstIndex(of: ":") {
            candidate = String(candidate[..<colon])
        }
        candidate = candidate.lowercased()
        while candidate.hasSuffix(".") { candidate.removeLast() }
        if candidate.hasPrefix("www.") { candidate.removeFirst(4) }
        return candidate.isEmpty ? nil : candidate
    }

    /// A blocklist entry may be written as a bare host, or with a scheme and path.
    static func normalize(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == " " })
            .compactMap { host(of: String($0)) }
    }

    /// `youtube.com` blocks the host and its subdomains; `music.youtube.com` only
    /// blocks that subdomain.
    static func isBlocked(host: String, by blocklist: [String]) -> Bool {
        let target = host.lowercased()
        return blocklist.contains { entry in
            let blocked = entry.lowercased()
            guard !blocked.isEmpty else { return false }
            return target == blocked || target.hasSuffix("." + blocked)
        }
    }

    /// The decision the browser step acts on: nil when the tab may stay.
    static func blockedHost(in urlString: String, blocklist: [String]) -> String? {
        guard let host = host(of: urlString), isBlocked(host: host, by: blocklist) else { return nil }
        return host
    }
}
