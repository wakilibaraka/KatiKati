import AppKit
import Vision

/// TR-4: on-demand screenshot OCR for translation. The interactive selector runs only when the
/// person asks (shortcut or Scan Screen button); there are no timers, background captures or
/// global monitors.
@MainActor
final class ScreenOCRService {
    enum Outcome: Equatable {
        case text(String)
        case cancelled
        case noText
        case permissionDenied
    }

    static let shared = ScreenOCRService()

    func capture() async -> Outcome {
        guard !InputSuspension.shared.isSuspended else { return .cancelled }
        let generation = InputSuspension.shared.generation
        guard await WindowThumbnailCapture.isAuthorized() else { return .permissionDenied }
        guard InputSuspension.shared.permits(generation), !Task.isCancelled else { return .cancelled }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("katikati-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        guard await CaptureController.captureInteractiveRegion(to: file) else { return .cancelled }
        let recognized = await Task.detached(priority: .userInitiated) {
            Self.recognizeText(at: file)
        }.value
        guard !Task.isCancelled else { return .cancelled }
        switch ScreenOCRText.outcome(cancelled: false, recognized: recognized) {
        case .text(let text): return .text(text)
        case .noText, .cancelled: return .noText
        }
    }

    /// Apple Vision OCR for one selector PNG. `.accurate` with automatic language detection handles
    /// mixed-language screen content without a user setting.
    nonisolated static func recognizeText(at file: URL) -> String? {
        guard let image = NSImage(contentsOf: file),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        } catch {
            return nil
        }
        let blocks = (request.results ?? []).compactMap { observation -> CaptureRules.Block? in
            observation.topCandidates(1).first.map {
                CaptureRules.Block(text: $0.string, box: observation.boundingBox)
            }
        }
        return ScreenOCRText.joined(blocks)
    }
}

/// Shared below-notch toast routing for Screenshot OCR Translate failures. `Esc` cancellation is
/// handled by the callers and never reaches here.
@MainActor
enum ScreenOCRToast {
    static func show(_ outcome: ScreenOCRService.Outcome) {
        switch outcome {
        case .noText:
            RestingToastPresenter.shared.show(
                RestingToastContent(symbol: "text.viewfinder", title: String(localized: "No text found")),
                duration: 2.0
            )
        case .permissionDenied:
            RestingToastPresenter.shared.show(
                RestingToastContent(
                    symbol: "exclamationmark.triangle.fill",
                    title: String(localized: "Screen Recording permission required"),
                    actionTitle: String(localized: "Open Settings")
                ),
                duration: 3.0,
                action: { AgendaPane.openPrivacy("Privacy_ScreenCapture") }
            )
        case .text, .cancelled:
            break
        }
    }
}
