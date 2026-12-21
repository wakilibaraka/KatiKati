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
        if folder.hasSuffix("preset-audit") {
            let lines = capturePresetAudit(to: url)
            print("FunNotchSnapshotProbe: preset audit wrote \(lines.count) lines to \(url.path)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(0) }
            return
        }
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

extension FunNotchSnapshotProbe {
    /// Audit helper for live/offscreen pixel + geometry inspection of all 8 notch presets and all pages.
    @discardableResult
    static func capturePresetAudit(to url: URL) -> [String] {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        var lines: [String] = []
        let builtinMetrics = NotchGeometry.metrics(
            screenWidth: 1710, safeAreaTop: 37.5, auxLeftWidth: 751, auxRightWidth: 751, menuBarHeight: 38
        )
        let extMetricsBar24 = NotchGeometry.metrics(
            screenWidth: 2304, safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 24
        )
        let defaults = UserDefaults.standard
        let savedPreset = defaults.string(forKey: NotchSizePreset.defaultsKey)
        let savedCustom = defaults.object(forKey: NotchSizePreset.customScaleKey)
        defer {
            if let savedPreset { defaults.set(savedPreset, forKey: NotchSizePreset.defaultsKey) } else { defaults.removeObject(forKey: NotchSizePreset.defaultsKey) }
            if let savedCustom { defaults.set(savedCustom, forKey: NotchSizePreset.customScaleKey) } else { defaults.removeObject(forKey: NotchSizePreset.customScaleKey) }
        }

        lines.append("=== HARDWARE METRICS ===")
        lines.append("Built-in: closedSize=\(builtinMetrics.closedSize) physicalCutoutWidth=208.0 keepout=\(builtinMetrics.cameraKeepoutBox)")
        lines.append("External (bar=24): closedSize=\(extMetricsBar24.closedSize)")

        func snap<V: View>(_ view: V, size: CGSize, name: String, cutoutW: CGFloat? = nil, cutoutH: CGFloat = 37.5) {
            let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
            host.frame = NSRect(origin: .zero, size: size)
            let win = NSWindow(
                contentRect: NSRect(x: -30_000, y: -30_000, width: max(1, size.width), height: max(1, size.height)),
                styleMask: .borderless, backing: .buffered, defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.contentView = host
            win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let fit = host.fittingSize

            let scale: CGFloat = 2
            let pw = max(1, Int((size.width * scale).rounded()))
            let ph = max(1, Int((size.height * scale).rounded()))
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) {
                rep.size = size
                host.cacheDisplay(in: NSRect(origin: .zero, size: size), to: rep)

                var cutoutPixels = 0
                var minPX = Int.max
                var maxPX = -1
                if let cw = cutoutW, cw > 0 {
                    let x0 = max(0, Int(((size.width - cw) / 2.0 * scale).rounded()) + 2)
                    let x1 = min(pw - 1, Int(((size.width + cw) / 2.0 * scale).rounded()) - 2)
                    let yMax = min(ph - 1, Int((cutoutH * scale).rounded()))
                    for py in 0..<yMax {
                        for px in x0..<x1 {
                            if let c = rep.colorAt(x: px, y: py) {
                                let luma = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                                if luma > 0.14 && c.alphaComponent > 0.2 {
                                    cutoutPixels += 1
                                    minPX = min(minPX, px)
                                    maxPX = max(maxPX, px)
                                }
                            }
                        }
                    }
                    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = ctx
                        NSColor(calibratedRed: 1, green: 0.15, blue: 0.2, alpha: 0.26).setFill()
                        NSRect(x: (size.width - cw) / 2.0, y: size.height - cutoutH, width: cw, height: cutoutH).fill()
                        NSColor(calibratedRed: 1, green: 0.35, blue: 0.35, alpha: 0.85).setStroke()
                        let border = NSBezierPath(rect: NSRect(x: (size.width - cw) / 2.0 + 0.5, y: size.height - cutoutH + 0.5, width: cw - 1, height: cutoutH - 1))
                        border.lineWidth = 1
                        border.stroke()
                        NSGraphicsContext.restoreGraphicsState()
                    }
                }
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url.appendingPathComponent("\(name).png"))
                }
                let overflowW = fit.width > size.width + 1
                let overflowH = fit.height > size.height + 1
                let cutoutInfo = cutoutW != nil
                    ? " cutoutHit=\(cutoutPixels)" + (cutoutPixels > 0 ? " [x:\(Int(Double(minPX)/Double(scale)))..\(Int(Double(maxPX)/Double(scale)))]" : "")
                    : ""
                lines.append("\(name) | frame=\(Int(size.width))x\(Int(size.height)) fit=\(Int(fit.width.rounded()))x\(Int(fit.height.rounded()))\(overflowW || overflowH ? " OVERFLOW" : "")\(cutoutInfo)")
            }
            win.contentView = nil
            win.orderOut(nil)
        }

        func makeIslandModel(skin: LiveIslandSkin, metrics: NotchMetrics, closedSize: CGSize, openSize: CGSize, stageSize: CGSize, isBuiltin: Bool, isOpen: Bool, bentoSuite: Bool) -> NotchModel {
            let m = NotchModel()
            m.skin = skin
            m.isOpen = isOpen
            m.closedSize = closedSize
            m.openSize = openSize
            if skin == .dynamicIsland {
                let bridge = IslandLiveBridge()
                bridge.start()
                let topo = IslandDisplayTopology.resolve(
                    screenWidth: metrics.hasHardwareNotch ? 1710 : 2304,
                    screenHeight: metrics.hasHardwareNotch ? 1112 : 1296,
                    safeAreaTop: metrics.hasHardwareNotch ? 37.5 : 0,
                    auxLeftWidth: metrics.hasHardwareNotch ? 751 : nil,
                    auxRightWidth: metrics.hasHardwareNotch ? 751 : nil,
                    menuBarHeight: metrics.hasHardwareNotch ? 38 : 24,
                    isBuiltinDisplay: isBuiltin,
                    isOLED: false,
                    supportsMultiTouch: false
                )
                bridge.driver.stageWidth = Double(stageSize.width)
                bridge.driver.applySkinAndSize(skin: skin, openSize: openSize, isWide: false)
                bridge.driver.reduceMotion = true
                if isOpen {
                    bridge.driver.store.start(IslandActivitySpec(id: "audit.music", label: "Audit Track", priority: 10))
                    bridge.driver.store.expand("audit.music")
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                if isOpen {
                    bridge.driver.isShowingBentoSuite = bentoSuite
                }
                bridge.driver.updateDisplayTopology(topo, touchEnabled: false, nonNotchBehavior: .compactPill)
                bridge.driver.snapForSnapshot()
                m.islandBridge = bridge
            }
            return m
        }

        lines.append("\n=== PRESETS ===")
        for skin in LiveIslandSkin.allCases {
            for (scaleName, preset) in [("1.0x", NotchSizePreset.standard), ("0.85x", NotchSizePreset.compact)] {
                defaults.set(preset.rawValue, forKey: NotchSizePreset.defaultsKey)
                let base = NotchGeometry.openSize(for: skin)
                var scaled = CGSize(width: base.width * NotchSizePreset.current(), height: base.height * NotchSizePreset.current())
                if skin.usesFunNotchShell || skin.usesAdaptiveDashboard {
                    scaled.height = max(scaled.height, base.height)
                }
                let openSize = NotchLayoutSpec.fit(scaled, screenWidth: 1710, closedWidth: builtinMetrics.closedSize.width)
                let closedSize = skin == .funNotch
                    ? NotchGeometry.funNotchClosedSize(metrics: builtinMetrics)
                    : NotchGeometry.closedCapsuleSize(builtinMetrics, showsActivity: true)

                if scaleName == "1.0x" {
                    let cs = NotchGeometry.stageSize(for: skin, isExpanded: false, isWide: false, metrics: builtinMetrics, closedSize: closedSize, openSize: openSize)
                    let cm = makeIslandModel(skin: skin, metrics: builtinMetrics, closedSize: closedSize, openSize: openSize, stageSize: cs, isBuiltin: true, isOpen: false, bentoSuite: false)
                    snap(NotchIslandView(model: cm, metrics: builtinMetrics, theme: .auto),
                         size: cs, name: "preset-\(skin.rawValue)-builtin-closed", cutoutW: 208)
                }
                let os = NotchGeometry.stageSize(for: skin, isExpanded: true, isWide: false, metrics: builtinMetrics, closedSize: closedSize, openSize: openSize)
                let om = makeIslandModel(skin: skin, metrics: builtinMetrics, closedSize: closedSize, openSize: openSize, stageSize: os, isBuiltin: true, isOpen: true, bentoSuite: true)
                snap(NotchIslandView(model: om, metrics: builtinMetrics, theme: .auto),
                     size: os, name: "preset-\(skin.rawValue)-builtin-open-\(scaleName)", cutoutW: 208)
                if skin == .dynamicIsland && scaleName == "1.0x" {
                    let am = makeIslandModel(skin: skin, metrics: builtinMetrics, closedSize: closedSize, openSize: openSize, stageSize: os, isBuiltin: true, isOpen: true, bentoSuite: false)
                    snap(NotchIslandView(model: am, metrics: builtinMetrics, theme: .auto),
                         size: os, name: "preset-dynamicIsland-builtin-activity", cutoutW: 208)
                }
            }

            defaults.set(NotchSizePreset.standard.rawValue, forKey: NotchSizePreset.defaultsKey)
            let base = NotchGeometry.openSize(for: skin)
            let extOpen = NotchLayoutSpec.fit(base, screenWidth: 2304, closedWidth: extMetricsBar24.closedSize.width)
            let es = NotchGeometry.stageSize(for: skin, isExpanded: true, isWide: false, metrics: extMetricsBar24, closedSize: extMetricsBar24.closedSize, openSize: extOpen)
            let em = makeIslandModel(skin: skin, metrics: extMetricsBar24, closedSize: extMetricsBar24.closedSize, openSize: extOpen, stageSize: es, isBuiltin: false, isOpen: true, bentoSuite: true)
            snap(NotchIslandView(model: em, metrics: extMetricsBar24, theme: .auto),
                 size: es, name: "preset-\(skin.rawValue)-ext-open")

            if skin == .boring || skin == .spacious {
                let wm = makeIslandModel(skin: skin, metrics: extMetricsBar24, closedSize: CGSize(width: extOpen.width, height: extMetricsBar24.closedSize.height), openSize: extOpen, stageSize: CGSize(width: extOpen.width, height: extMetricsBar24.closedSize.height), isBuiltin: false, isOpen: false, bentoSuite: false)
                snap(NotchIslandView(model: wm, metrics: extMetricsBar24, theme: .auto, wideBar: true),
                     size: wm.closedSize, name: "preset-\(skin.rawValue)-ext-widebar")
            }
        }

        lines.append("\n=== PAGES ===")
        defaults.set(NotchSizePreset.standard.rawValue, forKey: NotchSizePreset.defaultsKey)
        let pages: [NotchPage] = [.home, .smartHome, .shelf, .aiTracker, .peripherals, .studioHub, .teleprompter, .cameraMirror, .keepAwake, .audioDeck, .calendar]
        let belowNotchMetrics = NotchMetrics(closedSize: CGSize(width: 120, height: 26), hasHardwareNotch: false)
        let sizes: [(String, LiveIslandSkin, CGSize, NotchHomeLayout, NotchMetrics)] = [
            ("full-640", .boring, CGSize(width: 640, height: 190), .full, builtinMetrics),
            ("compact-480", .classic, CGSize(width: 480, height: 190), .compact, builtinMetrics),
            ("liquid-500", .liquid, CGSize(width: 500, height: 184), .compact, belowNotchMetrics)
        ]
        for (label, skin, openSz, layout, mtr) in sizes {
            for page in pages {
                let m = NotchModel()
                m.skin = skin
                m.isOpen = true
                m.activePage = page
                m.closedSize = mtr.closedSize
                m.openSize = openSz
                snap(ZStack {
                    Color.black
                    NotchHomeView(model: m, feed: LiveActivityFeed.shared, metrics: mtr, calendarEnabled: true, layout: layout)
                }, size: openSz, name: "page-\(label)-\(page)", cutoutW: mtr.hasHardwareNotch ? 208 : nil)
            }
        }

        try? lines.joined(separator: "\n").write(to: url.appendingPathComponent("audit.txt"), atomically: true, encoding: .utf8)
        return lines
    }
}
