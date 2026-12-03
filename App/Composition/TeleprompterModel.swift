import AppKit
import AVFoundation
import Accelerate
import Combine

// Phase 37b — the teleprompter's live state, shared by the floating window and the notch page. The 30 Hz
// timer exists only while playing. Only explicit Voice Pace playback requests microphone access.

@MainActor
final class TeleprompterModel: ObservableObject {
    static let shared = TeleprompterModel()
    static let enabledKey = "com.katikati.teleprompter.enabled"
    private static let scriptKey = "com.katikati.teleprompter.script"
    private static let wpmKey = "com.katikati.teleprompter.wpm"
    private static let fontKey = "com.katikati.teleprompter.font"
    private static let voiceSensitivityKey = "com.katikati.teleprompter.voiceSensitivity"
    private static let voicePaceKey = "com.katikati.teleprompter.voicePace"
    private static let manualKey = "com.katikati.teleprompter.manual"
    private static let mirrorKey = "com.katikati.teleprompter.mirror"
    private static let readingLineKey = "com.katikati.teleprompter.readingLine"
    private static let wrapWidthKey = "com.katikati.teleprompter.wrapWidth"
    private static let colorKey = "com.katikati.teleprompter.color"

    @Published var script: String {
        didSet {
            guard !(oldValue as NSString).isEqual(to: script) else { return }
            document = TeleprompterDocument(script)
            defaults.set(script, forKey: Self.scriptKey)
            pause()
            restart()
        }
    }
    @Published var wpm: Double { didSet { defaults.set(wpm, forKey: Self.wpmKey) } }
    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: Self.fontKey) } }
    @Published var mirrored: Bool { didSet { defaults.set(mirrored, forKey: Self.mirrorKey) } }
    /// Phase 6.3 — where the reading line sits (0.2...0.6 of the viewport) and how wide the text wraps.
    @Published var readingLine: Double { didSet { defaults.set(readingLine, forKey: Self.readingLineKey) } }
    @Published var wrapWidth: Double { didSet { defaults.set(wrapWidth, forKey: Self.wrapWidthKey) } }
    @Published var textColorHex: String { didSet { defaults.set(textColorHex, forKey: Self.colorKey) } }
    @Published var manual: Bool {
        didSet {
            guard manual != oldValue else { return }
            defaults.set(manual, forKey: Self.manualKey)
            if manual { pause() }
        }
    }
    @Published var voiceSensitivity: Double {
        didSet { defaults.set(voiceSensitivity, forKey: Self.voiceSensitivityKey) }
    }
    @Published var voicePace: Bool {
        didSet {
            guard voicePace != oldValue else { return }
            defaults.set(voicePace, forKey: Self.voicePaceKey)
            pause()
        }
    }
    @Published private(set) var isListening = false
    @Published private(set) var isRequestingMicrophone = false
    @Published private(set) var cursor = TeleprompterCursor()
    private(set) var document: TeleprompterDocument
    var progress: Double { Double(cursor.character) / Double(max(1, document.characterCount)) }
    @Published private(set) var isPlaying = false
    @Published private(set) var activePresenter: UUID?

    private let defaults: UserDefaults
    private var presenters: [UUID] = []
    private var visibleReaders: Set<UUID> = []
    private var timer: Timer?
    private var audioEngine: AVAudioEngine?
    private var microphoneSession: UUID?
    private var voiceGate = TeleprompterVoiceGate()
    private var interruptions: [AnyCancellable] = []
    private var audioConfiguration: AnyCancellable?
    private var last = ProcessInfo.processInfo.systemUptime

    init(defaults d: UserDefaults = .standard) {
        defaults = d
        let savedScript = d.string(forKey: Self.scriptKey) ?? ""
        script = savedScript
        document = TeleprompterDocument(savedScript)
        wpm = (d.object(forKey: Self.wpmKey) as? Double).map { min(max($0, TeleprompterSpeed.wpmRange.lowerBound), TeleprompterSpeed.wpmRange.upperBound) } ?? TeleprompterSpeed.defaultWPM
        fontSize = (d.object(forKey: Self.fontKey) as? Double).map { min(max($0, TeleprompterSpeed.fontRange.lowerBound), TeleprompterSpeed.fontRange.upperBound) } ?? TeleprompterSpeed.defaultFont
        let sensitivity = d.object(forKey: Self.voiceSensitivityKey) as? Double ?? 0.6
        voiceSensitivity = sensitivity.isFinite ? min(max(sensitivity, 0), 1) : 0.6
        voicePace = d.bool(forKey: Self.voicePaceKey)
        manual = d.bool(forKey: Self.manualKey)
        mirrored = d.bool(forKey: Self.mirrorKey)
        readingLine = (d.object(forKey: Self.readingLineKey) as? Double).map { min(max($0, 0.2), 0.6) } ?? 0.35
        wrapWidth = (d.object(forKey: Self.wrapWidthKey) as? Double).map { min(max($0, 0.4), 1) } ?? 1
        textColorHex = (d.string(forKey: Self.colorKey)).flatMap { $0.hasPrefix("#") ? $0 : nil } ?? "#FFFFFF"
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            interruptions.append(workspace.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.pause()
            })
        }
    }

    var links: [URL] { document.links }

    func present(_ id: UUID, takeOver: Bool = false) {
        if !presenters.contains(id) { presenters.append(id) }
        if activePresenter == nil || takeOver { activate(id) }
    }

    func dismiss(_ id: UUID) {
        presenters.removeAll { $0 == id }
        guard activePresenter == id else { return }
        activate(presenters.last)
        if activePresenter == nil { pause() }
    }

    private func activate(_ id: UUID?) {
        guard id != activePresenter else { return }
        if microphoneSession != nil { pause() }
        activePresenter = id
    }

    func setReaderVisible(_ visible: Bool, from id: UUID) {
        if visible { visibleReaders.insert(id) }
        else { visibleReaders.remove(id) }
    }

    func togglePlay(from id: UUID) {
        guard !manual, presenters.contains(id) else { return }
        if activePresenter == id && (isPlaying || isRequestingMicrophone) {
            pause()
        } else {
            activate(id)
            if voicePace { requestVoicePace() } else { play() }
        }
    }

    private func play() {
        guard activePresenter != nil, !isPlaying, !script.isEmpty else { return }
        if progress >= 1 { restart() }
        isPlaying = true
        last = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func pause() {
        microphoneSession = nil
        isRequestingMicrophone = false
        audioConfiguration?.cancel()
        audioConfiguration = nil
        if let audioEngine {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            self.audioEngine = nil
        }
        isListening = false
        voiceGate = TeleprompterVoiceGate()
        isPlaying = false
        timer?.invalidate(); timer = nil
    }

    func restart() { cursor = TeleprompterCursor() }

    func nudge(_ characters: Double, from id: UUID) {
        guard id == activePresenter, visibleReaders.contains(id) else { return }
        cursor.shift(byCharacters: characters, limit: document.characterCount)
    }

    /// Jump to a section marker (or any character index) without changing play state.
    func jump(toCharacter index: Int) {
        cursor.move(to: index, limit: document.characterCount)
    }

    /// Explicit hide: stop playback and drop the microphone before the view hides itself.
    func hidePrompter(from id: UUID) {
        if activePresenter == id { pause() }
    }

    private func requestVoicePace() {
        guard !script.isEmpty else { return }
        let session = UUID()
        microphoneSession = session
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            startVoicePace(session)
        case .notDetermined:
            isRequestingMicrophone = true
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self, self.microphoneSession == session else { return }
                    self.isRequestingMicrophone = false
                    if granted { self.startVoicePace(session) } else { self.fallBackToTimed() }
                }
            }
        default:
            fallBackToTimed()
        }
    }

    private func startVoicePace(_ session: UUID) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { fallBackToTimed(); return }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [weak self] buffer, _ in
            guard let samples = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            var rms: Float = 0
            vDSP_rmsqv(samples[0], vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            let level = rms
            let time = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self, self.microphoneSession == session else { return }
                self.voiceGate.observe(level: level, at: time, sensitivity: self.voiceSensitivity)
            }
        }
        audioEngine = engine
        do {
            try engine.start()
        } catch {
            fallBackToTimed()
            return
        }
        audioConfiguration = NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: engine)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, self.microphoneSession == session else { return }
                self.fallBackToTimed()
            }
        isListening = true
        play()
    }

    private func fallBackToTimed() {
        voicePace = false
        play()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - last
        last = now
        guard let activePresenter, visibleReaders.contains(activePresenter) else { return }
        let more = cursor.advance(elapsed: elapsed, wpm: wpm, limit: document.characterCount,
                                  allowsAdvance: !isListening || voiceGate.allowsAdvance(at: now))
        if !more { pause() }
    }
}
