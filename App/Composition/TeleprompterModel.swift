import AppKit

// Phase 37b — the teleprompter's live state, shared by the floating window and the notch page. The 30 Hz
// timer exists only while playing; paused or closed it does nothing. No camera, no permission.

@MainActor
final class TeleprompterModel: ObservableObject {
    static let shared = TeleprompterModel()
    static let enabledKey = "com.katikati.teleprompter.enabled"
    private static let scriptKey = "com.katikati.teleprompter.script"
    private static let wpmKey = "com.katikati.teleprompter.wpm"
    private static let fontKey = "com.katikati.teleprompter.font"
    private static let manualKey = "com.katikati.teleprompter.manual"
    private static let mirrorKey = "com.katikati.teleprompter.mirror"

    @Published var script: String {
        didSet {
            guard script != oldValue else { return }
            defaults.set(script, forKey: Self.scriptKey)
            pause()
            restart()
        }
    }
    @Published var wpm: Double { didSet { defaults.set(wpm, forKey: Self.wpmKey) } }
    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: Self.fontKey) } }
    @Published var mirrored: Bool { didSet { defaults.set(mirrored, forKey: Self.mirrorKey) } }
    @Published var manual: Bool {
        didSet {
            guard manual != oldValue else { return }
            defaults.set(manual, forKey: Self.manualKey)
            if manual { pause() }
        }
    }
    @Published private(set) var progress = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var activePresenter: UUID?

    private let defaults: UserDefaults
    private var presenters: [UUID] = []
    private var contentHeight = 0.0
    private var timer: Timer?
    private var last = ProcessInfo.processInfo.systemUptime

    init(defaults d: UserDefaults = .standard) {
        defaults = d
        script = d.string(forKey: Self.scriptKey) ?? ""
        wpm = (d.object(forKey: Self.wpmKey) as? Double).map { min(max($0, TeleprompterSpeed.wpmRange.lowerBound), TeleprompterSpeed.wpmRange.upperBound) } ?? TeleprompterSpeed.defaultWPM
        fontSize = (d.object(forKey: Self.fontKey) as? Double).map { min(max($0, TeleprompterSpeed.fontRange.lowerBound), TeleprompterSpeed.fontRange.upperBound) } ?? TeleprompterSpeed.defaultFont
        manual = d.bool(forKey: Self.manualKey)
        mirrored = d.bool(forKey: Self.mirrorKey)
    }

    var links: [URL] { ScriptLinks.urls(in: script) }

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
        contentHeight = 0
        activePresenter = id
    }

    func reportHeight(_ height: Double, from id: UUID) {
        guard id == activePresenter, height.isFinite, height >= 0 else { return }
        contentHeight = height
    }

    func togglePlay(from id: UUID) {
        guard !manual, presenters.contains(id) else { return }
        if activePresenter == id && isPlaying {
            pause()
        } else {
            activate(id)
            play()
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
        isPlaying = false
        timer?.invalidate(); timer = nil
    }

    func restart() { progress = 0 }

    private var laidOutScroll: TeleprompterScroll {
        var scroll = TeleprompterScroll()
        scroll.nudge(progress * contentHeight, contentHeight: contentHeight)
        return scroll
    }

    func nudge(_ points: Double) {
        guard contentHeight > 0 else { return }
        var scroll = laidOutScroll
        scroll.nudge(points, contentHeight: contentHeight)
        progress = scroll.offset / contentHeight
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - last
        last = now
        guard contentHeight > 0 else { return }
        var scroll = laidOutScroll
        let more = scroll.advance(dt: elapsed, wpm: wpm, fontSize: fontSize, contentHeight: contentHeight)
        progress = scroll.offset / contentHeight
        if !more { pause() }
    }
}
