import Foundation

/// TR-4: pure text cleanup for Screenshot OCR Translate. Keeps line order from Vision, collapses
/// whitespace inside each line, drops blank lines, and maps an interactive capture result to the
/// action the translate UI should take.
enum ScreenOCRText {
    enum Outcome: Equatable, Sendable {
        case text(String)
        case noText
        case cancelled
    }

    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Vision blocks in reading order, cleaned line by line.
    static func joined(_ blocks: [CaptureRules.Block]) -> String {
        normalized(CaptureRules.readingOrder(blocks))
    }

    /// Esc in the selector cancels silently; a capture with no usable text reports noText.
    static func outcome(cancelled: Bool, recognized: String?) -> Outcome {
        if cancelled { return .cancelled }
        guard let recognized else { return .noText }
        let cleaned = normalized(recognized)
        return cleaned.isEmpty ? .noText : .text(cleaned)
    }
}
