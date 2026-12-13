import AppKit
import SwiftUI

/// `DOCK_FUNNOTCH_SNAPSHOT=<folder>`: draws the FunNotch preset's **real** views — the
/// closed ear strip, the open shell in every context, the dial, the pixel weather for all
/// six scenes and a cell per tile kind — into PNGs in that folder, writes `report.txt`
/// with each render's frame and measured fitting size, then quits.
///
/// Offscreen only, like `StackPopupSnapshotProbe`: the window is parked at (-30 000,
/// -30 000), never ordered on screen, nothing is clicked. Every view is dismantled after
/// its capture so no `onAppear`-owned timer or telemetry retain outlives the pass.
@MainActor
enum FunNotchSnapshotProbe {
    private static var window: NSWindow?
    private static var directory: URL?
    private static var report: [String] = []

    static func runIfRequested() {
        guard let folder = DebugSwitch.funNotchSnapshot.value(), !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
        log("begin")

        // A MacBook-shaped screen: hardware notch, 32 pt safe area, 1512 pt wide.
        let metrics = NotchDesignSpec.resolve(screenWidth: 1512, safeAreaTop: 32,
                                              auxLeftWidth: nil, auxRightWidth: nil,
                                              menuBarHeight: 24)
        let model = NotchModel()
        let feed = LiveActivityFeed.shared
        let defaults = UserDefaults.standard

        // The shell's context layouts and switch are read from `@AppStorage`; point them at
        // the starter layout for each case and put the user's values back afterwards.
        let savedContexts = defaults.string(forKey: FunNotchLayoutStore.contextKey)
        let savedEnabled = defaults.object(forKey: FunNotchLayoutStore.contextEnabledKey) as? Bool
        let starters = Dictionary(uniqueKeysWithValues: FunNotchLayoutCase.allCases
            .filter { $0 != .standard }
            .map { ($0, FunNotchGrid.starter(for: $0)) })
        defaults.set(FunNotchLayoutStore.encode(contexts: starters), forKey: FunNotchLayoutStore.contextKey)
        defaults.set(true, forKey: FunNotchLayoutStore.contextEnabledKey)

        log("defaults written")
        report.append("metrics: closed \(metrics.closedSize) hardwareNotch \(metrics.hasHardwareNotch) keepout \(metrics.cameraKeepoutBox)")
        report.append("open size: \(NotchGeometry.funNotchOpenSize)")

        // 1. The closed strip, at the width the panel gives this preset.
        model.closedSize = NotchGeometry.funNotchClosedSize(metrics: metrics)
        let closedSize = CGSize(width: model.closedSize.width,
                                height: min(metrics.closedSize.height, 60))
        capture(FunNotchClosedView(model: model, feed: feed, metrics: metrics)
            .frame(width: closedSize.width, height: closedSize.height),
                size: closedSize, named: "closed-ear-strip")

        // 2. The open shell, once per context (the state that resolves to that case).
        let now = Date()
        for layoutCase in FunNotchLayoutCase.allCases {
            var state = FunNotchContextState()
            state.now = now
            switch layoutCase {
            case .standard: break
            case .meetingSoon:
                state.nextMeetingStart = now.addingTimeInterval(300)
                state.nextMeetingEnd = now.addingTimeInterval(1_800)
            case .mediaPlaying: state.isPlaying = true
            case .focusActive: state.isFocusActive = true
            case .charging: state.isCharging = true
            }
            let shell = FunNotchShellView(model: model, feed: feed, metrics: metrics,
                                          contextStateOverride: state)
                .frame(width: NotchGeometry.funNotchOpenSize.width,
                       height: NotchGeometry.funNotchOpenSize.height)
            capture(shell, size: NotchGeometry.funNotchOpenSize, named: "open-\(layoutCase.rawValue)")
        }

        // 3. The dial: compact, full countdown, stopwatch with laps.
        var countdown = FunNotchDialSession()
        countdown.setMinutes(25)
        countdown.start(at: now.addingTimeInterval(-7 * 60 - 12))
        FunNotchTimerStore.shared.session = countdown
        capture(ZStack { Color.black; FunNotchDialView(compact: true) }.frame(width: 120, height: 108),
                size: CGSize(width: 120, height: 108), named: "dial-compact")
        capture(ZStack { Color.black; FunNotchDialView() }.frame(width: 150, height: 168),
                size: CGSize(width: 150, height: 168), named: "dial-countdown")

        var stopwatch = FunNotchDialSession()
        stopwatch.mode = .stopwatch
        stopwatch.reset()
        stopwatch.start(at: now.addingTimeInterval(-134))
        stopwatch.lap(at: now.addingTimeInterval(-96))
        stopwatch.lap(at: now.addingTimeInterval(-31))
        FunNotchTimerStore.shared.session = stopwatch
        capture(ZStack { Color.black; FunNotchDialView() }.frame(width: 150, height: 168),
                size: CGSize(width: 150, height: 168), named: "dial-stopwatch")

        // 4. Pixel weather, every scene, as a still frame (deterministic capture).
        let scenes: [FunNotchPixelWeather.Scene] = [.clear, .cloudy, .fog, .rain, .snow, .storm]
        var sceneShots: [(String, NSImage)] = []
        for scene in scenes {
            let size = CGSize(width: 220, height: 96)
            if let image = image(FunNotchPixelWeather(scene: scene, isAnimating: false)
                .frame(width: size.width, height: size.height), size: size, named: "weather-\(scene.rawValue)") {
                sceneShots.append((scene.rawValue, image))
            }
        }
        write(sheet(sceneShots, cell: CGSize(width: 220, height: 96), columns: 3, title: "pixel weather"),
              named: "weather-sheet")

        // 5. One cell per tile kind, at a wide and at a narrow cell.
        var wide: [(String, NSImage)] = []
        var narrow: [(String, NSImage)] = []
        for kind in FunNotchTileKind.allCases {
            let content = FunNotchTileContent(kind: kind, feed: feed)
            let cell = CGSize(width: 200, height: 86)
            if let image = image(content.frame(width: cell.width, height: cell.height),
                                 size: cell, named: "tile-\(kind.rawValue)") {
                wide.append((kind.rawValue, image))
            }
            let thin = CGSize(width: 92, height: 86)
            if let image = image(content.frame(width: thin.width, height: thin.height),
                                 size: thin, named: nil) {
                narrow.append((kind.rawValue, image))
            }
        }
        write(sheet(wide, cell: CGSize(width: 200, height: 86), columns: 5, title: "tiles, 200 pt"), named: "tile-sheet-wide")
        write(sheet(narrow, cell: CGSize(width: 92, height: 86), columns: 8, title: "tiles, 92 pt (a span-1 cell)"), named: "tile-sheet-narrow")

        // Put the user's own values back before anything else reads them.
        if let savedContexts { defaults.set(savedContexts, forKey: FunNotchLayoutStore.contextKey) }
        else { defaults.removeObject(forKey: FunNotchLayoutStore.contextKey) }
        if let savedEnabled { defaults.set(savedEnabled, forKey: FunNotchLayoutStore.contextEnabledKey) }
        else { defaults.removeObject(forKey: FunNotchLayoutStore.contextEnabledKey) }

        report.append("files: \(directory?.path ?? "?")")
        try? report.joined(separator: "\n").write(to: url.appendingPathComponent("report.txt"),
                                                  atomically: true, encoding: .utf8)
        print("FunNotchSnapshotProbe: wrote \(url.path)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
    }

    // MARK: - Rendering

    private static func capture<Content: View>(_ content: Content, size: CGSize, named name: String) {
        log("start \(name)")
        image(content, size: size, named: name)
        log("done \(name)")
    }

    /// Progress trail for a hung pass: appended before and after every render.
    private static func log(_ line: String) {
        guard let directory else { return }
        let url = directory.appendingPathComponent("step.log")
        let text = line + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Renders `content` at `size` off screen, optionally writes `<name>.png`, and returns
    /// the bitmap. The hosting tree is dismantled afterwards so `onDisappear` runs.
    private static func image<Content: View>(_ content: Content, size: CGSize,
                                             named name: String?) -> NSImage? {
        let host = NSHostingView(rootView: AnyView(content))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000,
                                                  width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        Self.window = window
        defer {
            window.contentView = nil
            window.orderOut(nil)
            Self.window = nil
        }

        host.layoutSubtreeIfNeeded()
        // Let TimelineView, Canvas and a service's first publish land before the capture.
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let scale = window.backingScaleFactor
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        host.cacheDisplay(in: CGRect(origin: .zero, size: size), to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        if let name, let directory {
            try? data.write(to: directory.appendingPathComponent("\(name).png"))
            report.append("\(name): \(Int(size.width))x\(Int(size.height)) @\(scale)x, \(data.count) bytes")
        }
        return NSImage(data: data)
    }

    private static func write(_ image: NSImage?, named name: String) {
        guard let image, let directory,
              let rep = NSBitmapImageRep(data: image.tiffRepresentation ?? Data()),
              let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: directory.appendingPathComponent("\(name).png"))
        report.append("\(name): \(Int(image.size.width))x\(Int(image.size.height)), \(data.count) bytes")
    }

    /// Composes rendered cells into one reviewable sheet with a caption under each.
    private static func sheet(_ items: [(String, NSImage)], cell: CGSize,
                              columns: Int, title: String) -> NSImage? {
        guard !items.isEmpty else { return nil }
        let gap: CGFloat = 10
        let caption: CGFloat = 14
        let rows = Int(ceil(Double(items.count) / Double(columns)))
        let width = CGFloat(columns) * (cell.width + gap) + gap
        let height = CGFloat(rows) * (cell.height + caption + gap) + gap + 22
        let image = NSImage(size: CGSize(width: width, height: height))
        image.lockFocus()
        NSColor(white: 0.10, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        let titleStyle: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor(white: 0.85, alpha: 1),
        ]
        title.draw(at: NSPoint(x: gap, y: height - 18), withAttributes: titleStyle)
        let captionStyle: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor(white: 0.6, alpha: 1),
        ]
        for (index, item) in items.enumerated() {
            let column = index % columns
            let row = index / columns
            let x = gap + CGFloat(column) * (cell.width + gap)
            let y = height - 22 - CGFloat(row + 1) * (cell.height + caption + gap) + caption
            item.1.draw(in: NSRect(x: x, y: y, width: cell.width, height: cell.height))
            item.0.draw(at: NSPoint(x: x, y: y - caption + 2), withAttributes: captionStyle)
        }
        image.unlockFocus()
        return image
    }
}

/// `DOCK_EXPANDED_MEDIA_SHOT=<folder>`: draws the expanded dock media card on its own, with a player
/// that reports a track but no shuffle and no repeat, writes `expanded-media-card.png`, then quits.
/// Off screen only, like the probes above. This is the one card the live dock cannot show while its
/// media slot draws the capsule style.
@MainActor
enum ExpandedMediaCardProbe {
    static func runIfRequested() {
        guard let folder = DebugSwitch.expandedMediaSnapshot.value(), !folder.isEmpty else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var report: [String] = []
        let size = CGSize(width: 430, height: 120)
        let state = NowPlayingState(
            isPlaying: true, title: "No Mode Track", artist: "Test Artist",
            duration: 240, elapsed: 60, elapsedAsOf: Date(), rate: 1,
            shuffleMode: nil, repeatMode: nil
        )
        report.append("state: title=\(state.title ?? "-") shuffle=\(String(describing: state.shuffleMode)) repeat=\(String(describing: state.repeatMode))")

        let host = NSHostingView(rootView: AnyView(
            ExpandedMediaCardView(stateOverride: state)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
        ))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000,
                                                  width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let scale = window.backingScaleFactor
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            rep.size = size
            host.cacheDisplay(in: CGRect(origin: .zero, size: size), to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: directory.appendingPathComponent("expanded-media-card.png"))
                report.append("expanded-media-card.png: \(Int(size.width))x\(Int(size.height)) @\(scale)x, \(data.count) bytes")
            }
        }

        window.contentView = nil
        window.orderOut(nil)
        try? report.joined(separator: "\n").write(to: directory.appendingPathComponent("report.txt"),
                                                  atomically: true, encoding: .utf8)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
    }
}
