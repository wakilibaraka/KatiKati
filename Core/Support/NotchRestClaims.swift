import Foundation

// NR-3a — turn the live activities (Zoom/call, AI, Music, Smart Home, Downloads, Timer) into wing
// claims for `NotchRestArbitrator`. Pure: the app layer reads the services into plain facts, so the
// priority/coexistence mapping is unit-tested with no timers or AppKit.

struct NotchRestActivityFacts: Equatable, Sendable {
    var callPlatform: MeetingCallPlatform?
    var aiActiveName: String?
    var aiSymbol: String?
    var approvalPending: Bool = false
    var musicTitle: String?
    var musicArtist: String?
    var smartHomeOnCount: Int = 0
    var smartHomeSummary: String?
    var smartHomeUsesWind: Bool = false
    var downloadName: String?
    var downloadProgress: Double?
    var timerRemainingSeconds: Int?
    var focusRemainingSeconds: Int?
}

enum NotchRestClaimBuilder {
    static func timerText(seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// One claim per active activity. Storage and Battery anchors are added by the caller.
    static func claims(from facts: NotchRestActivityFacts) -> [NotchWingClaim] {
        var out: [NotchWingClaim] = []

        if let platform = facts.callPlatform {
            out.append(NotchWingClaim(slot: .call, symbol: platform.sfSymbol,
                                      text: platform.displayName))
        }

        if facts.approvalPending {
            out.append(NotchWingClaim(slot: .ai, symbol: "brain.head.profile", text: "AI", compactText: "AI"))
        } else if let name = facts.aiActiveName, !name.isEmpty {
            out.append(NotchWingClaim(slot: .ai, symbol: facts.aiSymbol ?? "sparkles", text: name))
        }

        if let title = facts.musicTitle, !title.isEmpty {
            let short = facts.musicArtist.flatMap { $0.isEmpty ? nil : $0 }
            out.append(NotchWingClaim(slot: .music, symbol: "music.note", text: title, compactText: short))
        }

        if let name = facts.downloadName, !name.isEmpty {
            let compact = facts.downloadProgress.map { Int((min(1, max(0, $0)) * 100).rounded()) }.map { "\($0)%" }
            out.append(NotchWingClaim(slot: .downloads, symbol: "arrow.down.circle.fill",
                                      text: name, compactText: compact))
        }

        if facts.smartHomeOnCount > 0 {
            let symbol = facts.smartHomeUsesWind ? "wind" : "lightbulb.fill"
            let summary = facts.smartHomeSummary.flatMap { $0.isEmpty ? nil : $0 } ?? "\(facts.smartHomeOnCount)"
            out.append(NotchWingClaim(slot: .smartHome, symbol: symbol, text: summary,
                                      compactText: "\(facts.smartHomeOnCount)"))
        }

        if let seconds = facts.focusRemainingSeconds {
            out.append(NotchWingClaim(slot: .timer, symbol: "timer", text: timerText(seconds: seconds)))
        } else if let seconds = facts.timerRemainingSeconds {
            out.append(NotchWingClaim(slot: .timer, symbol: "timer", text: timerText(seconds: seconds)))
        }

        return out
    }
}
