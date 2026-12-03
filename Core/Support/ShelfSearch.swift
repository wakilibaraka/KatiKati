import Foundation

/// Phase 9.2 — what the shelf search box matches against.
///
/// One document per shelf item: its file name, the tags the person gave it, and any OCR text the app has
/// already read from it. Matching is a pure decision so it is testable without a view or Vision: a query
/// is split on whitespace, every token must appear somewhere in the document, and folding ignores case
/// and diacritics. The shelf's order is preserved — searching narrows the tray, it never re-sorts it.
struct ShelfSearchDocument: Equatable, Sendable {
    var path: String
    var name: String
    var tagNames: [String] = []
    /// OCR text for images and the first pages of PDFs; nil until it has been read (or when it is not text).
    var text: String?

    init(path: String, name: String, tagNames: [String] = [], text: String? = nil) {
        self.path = path
        self.name = name
        self.tagNames = tagNames
        self.text = text
    }
}

enum ShelfSearch {
    /// Long OCR results are cut where the index cuts them, so search never carries a whole book in memory.
    static let maxTextCharacters = 20_000

    /// Whitespace-separated words, folded for comparison; an all-whitespace query has no tokens and means
    /// "everything", the same as an empty box.
    static func tokens(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    static func matches(_ document: ShelfSearchDocument, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }
        let haystack = ([document.name] + document.tagNames + [document.text ?? ""])
            .joined(separator: "\n")
        let folded = fold(haystack)
        return tokens.allSatisfy { folded.contains($0) }
    }

    /// Shelf order preserved. A query with no tokens returns every document unchanged.
    static func filter(_ documents: [ShelfSearchDocument], query: String) -> [ShelfSearchDocument] {
        let tokens = tokens(query)
        guard !tokens.isEmpty else { return documents }
        return documents.filter { matches($0, tokens: tokens) }
    }

    /// The text an index entry may store for a document (trimmed, capped, empty → nil).
    static func indexedText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxTextCharacters))
    }
}
