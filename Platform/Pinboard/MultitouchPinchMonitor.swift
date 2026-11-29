import AppKit

@MainActor
final class MultitouchPinchMonitor {
    var onPinch: (() -> Void)?
    private var subscription: UUID?
    private var detector = PinchDetector()

    @discardableResult
    func start() -> Bool {
        guard subscription == nil else { return true }
        subscription = MultitouchFrameStream.shared.subscribe { [weak self] points in
            guard let self else { return }
            let positions = points.map { (x: $0.x, y: $0.y) }
            if self.detector.feed(fingers: positions.count, spread: PinchDetector.spread(of: positions)) {
                self.onPinch?()
            }
        }
        return subscription != nil
    }

    func stop() {
        if let subscription { MultitouchFrameStream.shared.unsubscribe(subscription) }
        subscription = nil
        detector = PinchDetector()
    }
}

/// One private device registration for the pinch and gesture features.
@MainActor
final class MultitouchFrameStream {
    static let shared = MultitouchFrameStream()

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Void
    nonisolated private static let mailbox = FrameMailbox()
    nonisolated private static let callback: Callback = { _, raw, count, _, _ in
        guard let raw, (0...32).contains(count), !InputSuspension.shared.isSuspended,
              let generation = mailbox.generation else { return 0 }
        let session = InputSuspension.shared.generation
        let points = MTTouchFrameParser.parse(raw: raw, count: Int(count))
        if mailbox.enqueue(points, generation: generation, session: session) {
            Task { @MainActor in
                let frames = mailbox.drain(generation: generation)
                for (points, session) in frames where InputSuspension.shared.permits(session) {
                    for handler in Array(shared.handlers.values) { handler(points) }
                }
            }
        }
        return 0
    }

    private var handlers: [UUID: ([MultitouchPoint]) -> Void] = [:]
    private var devices: [AnyObject] = []
    private var unregister: Register?
    private var stopDevice: Stop?

    func subscribe(_ handler: @escaping ([MultitouchPoint]) -> Void) -> UUID? {
        guard !handlers.isEmpty || startDevices() else { return nil }
        let id = UUID()
        handlers[id] = handler
        return id
    }

    func unsubscribe(_ id: UUID) {
        guard handlers.removeValue(forKey: id) != nil, handlers.isEmpty else { return }
        Self.mailbox.setActive(false)
        for device in devices {
            let pointer = Unmanaged.passUnretained(device).toOpaque()
            unregister?(pointer, Self.callback)
            stopDevice?(pointer)
        }
        devices = []
    }

    private func startDevices() -> Bool {
        guard let framework = Self.framework,
              let create = dlsym(framework, "MTDeviceCreateList"),
              let register = dlsym(framework, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(framework, "MTUnregisterContactFrameCallback"),
              let start = dlsym(framework, "MTDeviceStart"),
              let stop = dlsym(framework, "MTDeviceStop") else { return false }
        let list = unsafeBitCast(create, to: CreateList.self)().takeRetainedValue() as [AnyObject]
        guard !list.isEmpty else { return false }
        self.unregister = unsafeBitCast(unregister, to: Register.self)
        stopDevice = unsafeBitCast(stop, to: Stop.self)
        devices = list
        Self.mailbox.setActive(true)
        for device in list {
            let pointer = Unmanaged.passUnretained(device).toOpaque()
            unsafeBitCast(register, to: Register.self)(pointer, Self.callback)
            unsafeBitCast(start, to: Start.self)(pointer, 0)
        }
        return true
    }

    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW
    )

    private final class FrameMailbox: @unchecked Sendable {
        private let lock = NSLock()
        private var active = false
        private var revision: UInt64 = 0
        private var frames: [([MultitouchPoint], UInt64)] = []

        var generation: UInt64? {
            lock.lock()
            defer { lock.unlock() }
            return active ? revision : nil
        }

        func setActive(_ active: Bool) {
            lock.lock()
            defer { lock.unlock() }
            self.active = active
            revision &+= 1
            frames.removeAll()
        }

        func enqueue(_ points: [MultitouchPoint], generation: UInt64, session: UInt64) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard active, generation == revision else { return false }
            let needsDrain = frames.isEmpty
            // Keep contact-count transitions and the latest frame during a burst.
            if frames.count >= 2, let last = frames.last, last.0.count == points.count,
               frames[frames.count - 2].0.count == points.count, last.1 == session {
                frames[frames.count - 1] = (points, session)
            } else {
                if frames.count == 8 {
                    // shortcut: cancel the ambiguous gesture on overflow, increase the cap if real devices hit it.
                    frames = [([], session)]
                }
                frames.append((points, session))
            }
            return needsDrain
        }

        func drain(generation: UInt64) -> [([MultitouchPoint], UInt64)] {
            lock.lock()
            defer { lock.unlock() }
            guard active, generation == revision else { return [] }
            defer { frames.removeAll(keepingCapacity: true) }
            return frames
        }
    }
}
