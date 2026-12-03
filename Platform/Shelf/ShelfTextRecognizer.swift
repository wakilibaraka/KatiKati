import AppKit
import PDFKit
import Vision

/// Phase 9.2 — OCR for the shelf search index.
///
/// Reads text from an image (any format `NSImage` opens) and from the first few pages of a PDF, using the
/// same Vision text request the screenshot capture already uses (accurate level, language correction,
/// preferred languages plus English). Runs off the main thread; returns nil when there is nothing to read
/// or the file cannot be opened, which the caller treats as "no text", not as an error.
enum ShelfTextRecognizer {
    /// A long PDF would make the shelf wait on OCR it will never search; the first pages hold the title,
    /// summary and first body text, which is what a search query is likely to match.
    static let maxPDFPages = 3
    static let pdfRenderSide: CGFloat = 1_400

    static func recognisedText(at url: URL) -> String? {
        let text: [String]
        if url.pathExtension.lowercased() == "pdf" {
            text = recognisedLines(inPDF: url)
        } else if let image = NSImage(contentsOf: url),
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            text = recognisedLines(in: cgImage)
        } else {
            return nil
        }
        return ShelfSearch.indexedText(text.joined(separator: "\n"))
    }

    private static func recognisedLines(inPDF url: URL) -> [String] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return [] }
        var lines: [String] = []
        for index in 0..<min(maxPDFPages, document.pageCount) {
            guard let page = document.page(at: index) else { continue }
            let thumbnail = page.thumbnail(of: NSSize(width: pdfRenderSide, height: pdfRenderSide), for: .mediaBox)
            guard let cgImage = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            lines.append(contentsOf: recognisedLines(in: cgImage))
        }
        return lines
    }

    private static func recognisedLines(in image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let wanted = Locale.preferredLanguages.compactMap { tag in
            supported.first { $0.hasPrefix(String(tag.prefix(2))) }
        }
        request.recognitionLanguages = Array(NSOrderedSet(array: wanted + ["en-US"])) as? [String] ?? ["en-US"]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        // Vision returns reading order on recent systems; sorting by the box keeps the cached text stable
        // (top to bottom, then left to right) when it does not.
        let observations = (request.results ?? []).sorted {
            if abs($0.boundingBox.maxY - $1.boundingBox.maxY) > 0.02 { return $0.boundingBox.maxY > $1.boundingBox.maxY }
            return $0.boundingBox.minX < $1.boundingBox.minX
        }
        return observations.compactMap { $0.topCandidates(1).first?.string }
    }
}
