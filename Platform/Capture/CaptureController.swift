import AppKit
import Vision

/// Capture Area (Phase 7A-P5): the user drags a screen region with the system's own selector, then text and QR
/// codes in it are recognised on-device with Vision. Nothing is kept: the screenshot is a temp file deleted
/// right after recognition.
@MainActor
final class CaptureController: ObservableObject {
    enum State: Equatable {
        case idle
        case working
        case done(text: String, codes: [String])
        case cancelled
    }

    @Published private(set) var state: State = .idle
    private static var interactiveProcess: Process?
    private var generation: UInt64 = 0

    /// Runs the selector; `completion` fires on the main actor once there is something to show (or the user cancelled).
    func start(completion: @escaping () -> Void) {
        guard state != .working else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("katikati-capture-\(UUID().uuidString).png")
        let generation = self.generation
        let inputGeneration = InputSuspension.shared.generation
        guard Self.run(["-i", "-x", "-t", "png", file.path], completion: { [weak self] succeeded in
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    defer { try? FileManager.default.removeItem(at: file) }
                    return succeeded ? Self.recognise(file) : nil
                }.value
                guard let self, self.generation == generation else { return }
                guard InputSuspension.shared.permits(inputGeneration) else {
                    self.state = .cancelled
                    completion()
                    return
                }
                self.state = result.map { .done(text: $0.text, codes: $0.codes) } ?? .cancelled
                if result != nil { NotificationCenter.default.post(name: .dockScreenshotCaptured, object: nil) }
                completion()
            }
        }) else { return }
        state = .working
    }

    func reset() {
        generation &+= 1
        state = .idle
    }

    /// TR-4: runs the same interactive selector for Screenshot OCR Translate, leaving the chosen
    /// region in `file`. Cancellation (Esc) or a failed launch returns false and leaves no file.
    static func captureInteractiveRegion(to file: URL) async -> Bool {
        guard !InputSuspension.shared.isSuspended else { return false }
        let generation = InputSuspension.shared.generation
        let captured = await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let started = run(["-i", "-x", "-t", "png", file.path]) { succeeded in
                    continuation.resume(returning: succeeded
                        && InputSuspension.shared.permits(generation)
                        && FileManager.default.fileExists(atPath: file.path))
                }
                if !started { continuation.resume(returning: false) }
            }
        }, onCancel: {
            Task { @MainActor in cancelInteractiveCapture() }
        })
        return captured && !Task.isCancelled
    }

    static func captureAreaToClipboard() { _ = run(["-i", "-c"]) }
    static func captureWindowToClipboard() { _ = run(["-i", "-w", "-c"]) }

    static func cancelInteractiveCapture() {
        if let interactiveProcess, interactiveProcess.isRunning { interactiveProcess.terminate() }
    }

    @discardableResult
    private static func run(_ arguments: [String], completion: ((Bool) -> Void)? = nil) -> Bool {
        guard interactiveProcess == nil, !InputSuspension.shared.isSuspended else { return false }
        let generation = InputSuspension.shared.generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { process in
            let succeeded = process.terminationStatus == 0
            Task { @MainActor in
                interactiveProcess = nil
                completion?(succeeded && InputSuspension.shared.permits(generation))
            }
        }
        do {
            try process.run()
            interactiveProcess = process
            return true
        } catch {
            return false
        }
    }

    nonisolated static func recognise(_ file: URL) -> (text: String, codes: [String])? {
        guard let image = NSImage(contentsOf: file), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil   // Esc in the selector, or Screen Recording is not allowed: no file
        }
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        let supported = (try? textRequest.supportedRecognitionLanguages()) ?? []
        let wanted = Locale.preferredLanguages.compactMap { tag in supported.first { $0.hasPrefix(String(tag.prefix(2))) } }
        textRequest.recognitionLanguages = Array(NSOrderedSet(array: wanted + ["en-US"])) as? [String] ?? ["en-US"]
        let barcodeRequest = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([textRequest, barcodeRequest])
        let blocks = (textRequest.results ?? []).compactMap { obs -> CaptureRules.Block? in
            obs.topCandidates(1).first.map { CaptureRules.Block(text: $0.string, box: obs.boundingBox) }
        }
        let codes = CaptureRules.uniquePayloads((barcodeRequest.results ?? []).compactMap { $0.payloadStringValue })
        return (CaptureRules.readingOrder(blocks), codes)
    }
}
