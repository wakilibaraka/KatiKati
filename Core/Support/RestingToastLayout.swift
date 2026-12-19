import CoreGraphics
import Foundation

// NR-4 — pure measured layout for the unified below-notch toast (dual-compiled; no AppKit, no timers).
// Clamps width to the active screen, wraps title/detail into at most 3 lines, and anchors the toast
// below the resting notch. `RestingToastTimer` is the hover-pause countdown state.
struct RestingToastContent: Equatable, Sendable {
    var symbol: String
    var title: String
    var detail: String?
    var level: Double?
    var showsPercentage: Bool
    var actionTitle: String?

    init(symbol: String, title: String, detail: String? = nil, level: Double? = nil,
         showsPercentage: Bool = true, actionTitle: String? = nil) {
        self.symbol = symbol; self.title = title; self.detail = detail
        self.level = level.map { $0.isFinite ? min(1, max(0, $0)) : 0 }
        self.showsPercentage = showsPercentage; self.actionTitle = actionTitle
    }
}

struct RestingToastGeometry: Equatable, Sendable {
    let width: CGFloat
    let textWidth: CGFloat
    let titleLines: Int
    let detailLines: Int
    let isTruncated: Bool
    let estimatedHeight: CGFloat
    var showsDetail: Bool { detailLines > 0 }
    var totalLines: Int { titleLines + detailLines }
}

enum RestingToastLayout {
    static let maxWidth: CGFloat = 420, screenMargin: CGFloat = 16, minimumWidth: CGFloat = 132
    static let maxLines: Int = 3, anchorGap: CGFloat = 4
    static let cornerRadius: CGFloat = NotchDesignSpec.closedCornerRadii.bottomSquircle
    static let horizontalPadding: CGFloat = 14, verticalPadding: CGFloat = 9
    static let iconWidth: CGFloat = 20, iconSpacing: CGFloat = 9
    static let actionWidth: CGFloat = 76, actionSpacing: CGFloat = 8
    static let titleFontSize: CGFloat = 13, detailFontSize: CGFloat = 11
    static let titleLineHeight: CGFloat = 17, detailLineHeight: CGFloat = 15
    static let lineGap: CGFloat = 1, characterWidthFactor: CGFloat = 0.56

    /// Clamp the plate width to the screen safe area. Degenerate input returns 0 so nothing is drawn.
    static func clampedWidth(screenWidth: CGFloat, preferred: CGFloat? = nil) -> CGFloat {
        let screen = screenWidth.isFinite ? max(0, screenWidth) : 0
        let cap = min(maxWidth, max(0, screen - screenMargin * 2))
        guard cap > 0 else { return 0 }
        let floor = min(minimumWidth, cap)
        let wanted = preferred.flatMap { $0.isFinite ? $0 : nil } ?? cap
        return min(max(wanted, floor), cap)
    }

    /// Greedy word wrap using the resting wings' pure width estimate. Long tokens split across chunks.
    static func wrap(text: String, width: CGFloat, fontSize: CGFloat, maxLines: Int = RestingToastLayout.maxLines)
        -> (lines: Int, truncated: Bool) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (0, false) }
        guard maxLines > 0 else { return (1, true) }
        guard width.isFinite, width > 0, fontSize.isFinite, fontSize > 0 else { return (1, true) }
        let capacity = max(1, Int(floor(width / (fontSize * characterWidthFactor))))
        var total = 0, truncated = false
        for paragraph in text.components(separatedBy: .newlines) {
            if total >= maxLines { truncated = true; break }
            let words = paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if words.isEmpty { total += 1; continue }
            var linesUsed = 1, lineChars = 0
            for word in words {
                let chars = word.count
                if chars <= capacity {
                    if lineChars == 0 { lineChars = chars }
                    else if lineChars + 1 + chars <= capacity { lineChars += 1 + chars }
                    else { linesUsed += 1; lineChars = chars }
                } else {
                    if lineChars > 0 { linesUsed += 1; lineChars = 0 }
                    let breaks = (chars - 1) / capacity
                    linesUsed += breaks
                    lineChars = chars - breaks * capacity
                }
            }
            total += linesUsed
        }
        if total > maxLines { total = maxLines; truncated = true }
        return (total, truncated)
    }

    /// Measure the toast. Title gets up to 3 lines; detail takes only the lines left over, so the
    /// total never exceeds 3 lines and overflow ends in a tail ellipsis.
    static func layout(title: String, detail: String?, screenWidth: CGFloat,
                       hasIcon: Bool = true, hasAction: Bool = false,
                       preferredWidth: CGFloat? = nil) -> RestingToastGeometry {
        var chrome = horizontalPadding * 2
        if hasIcon { chrome += iconWidth + iconSpacing }
        if hasAction { chrome += actionWidth + actionSpacing }
        let desired: CGFloat
        if let preferredWidth, preferredWidth.isFinite {
            desired = preferredWidth
        } else {
            let longest = max(title.count, detail?.count ?? 0, 16)
            desired = CGFloat(longest) * titleFontSize * characterWidthFactor + chrome
        }
        let width = clampedWidth(screenWidth: screenWidth, preferred: desired)
        guard width > 0 else {
            return RestingToastGeometry(width: 0, textWidth: 0, titleLines: 0, detailLines: 0,
                                        isTruncated: false, estimatedHeight: 0)
        }
        let textWidth = max(1, width - chrome)
        let titleResult = wrap(text: title, width: textWidth, fontSize: titleFontSize)
        let titleLines = titleResult.lines
        var detailLines = 0, detailTruncated = false
        let detailText = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !detailText.isEmpty, titleLines < maxLines {
            let result = wrap(text: detailText, width: textWidth, fontSize: detailFontSize,
                              maxLines: maxLines - titleLines)
            detailLines = result.lines; detailTruncated = result.truncated
        } else if !detailText.isEmpty {
            detailTruncated = true
        }
        let height = verticalPadding * 2 + CGFloat(titleLines) * titleLineHeight
            + CGFloat(detailLines) * detailLineHeight + (detailLines > 0 ? lineGap : 0)
        return RestingToastGeometry(width: width, textWidth: textWidth, titleLines: titleLines,
                                    detailLines: detailLines,
                                    isTruncated: titleResult.truncated || detailTruncated,
                                    estimatedHeight: height)
    }

    /// AppKit bottom-left origin: centered on the resting notch, `anchorGap` below it, clamped inside
    /// the screen's horizontal safe area.
    static func anchorOrigin(toastSize: CGSize, notchFrame: CGRect, screenFrame: CGRect,
                             margin: CGFloat = RestingToastLayout.screenMargin) -> CGPoint {
        let width = toastSize.width.isFinite ? max(0, toastSize.width) : 0
        let height = toastSize.height.isFinite ? max(0, toastSize.height) : 0
        let screenWidth = screenFrame.width.isFinite ? max(0, screenFrame.width) : 0
        let safeMinX = screenFrame.minX + margin
        let maxX = max(safeMinX, screenFrame.minX + screenWidth - margin - width)
        let x = min(max(notchFrame.midX - width / 2, safeMinX), maxX)
        return CGPoint(x: x, y: max(notchFrame.minY - anchorGap - height, screenFrame.minY + margin))
    }
}

/// Pure hover-pause countdown for one toast. Hover freezes the remainder and clears `deadline` so
/// the scheduled dismiss work cancels; leaving resumes only the time that was left.
struct RestingToastTimer: Equatable, Sendable {
    let duration: TimeInterval
    private(set) var deadline: TimeInterval?
    private(set) var remaining: TimeInterval
    private(set) var isPaused: Bool

    init(duration: TimeInterval) {
        let safe = duration.isFinite ? max(0, duration) : 0
        self.duration = safe; self.remaining = safe; self.deadline = nil; self.isPaused = false
    }
    var isRunning: Bool { deadline != nil }

    mutating func start(now: TimeInterval) { remaining = duration; isPaused = false; deadline = now + duration }

    /// Freeze the countdown. `true` only on the running-to-paused transition.
    @discardableResult
    mutating func pause(now: TimeInterval) -> Bool {
        guard !isPaused, let current = deadline else { return false }
        remaining = max(0, current - now); deadline = nil; isPaused = true
        return true
    }

    /// Resume with the frozen remainder. `true` only when actually resuming.
    @discardableResult
    mutating func resume(now: TimeInterval) -> Bool {
        guard isPaused else { return false }
        isPaused = false; deadline = now + remaining
        return true
    }

    /// `true` once the deadline has passed (or the remainder is zero). Clears the deadline.
    mutating func hasExpired(now: TimeInterval) -> Bool {
        guard let current = deadline, now + 0.000_001 >= current else { return false }
        deadline = nil; remaining = 0
        return true
    }

    mutating func stop() { deadline = nil; remaining = 0; isPaused = false }
}
