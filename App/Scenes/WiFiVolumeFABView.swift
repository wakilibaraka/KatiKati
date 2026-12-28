import AppKit
import SwiftUI

/// Quick Settings / Control Center button showing the live Wi-Fi/volume status ring.
/// Adapted from Status Trio (Apache-2.0), Copyright 2026 lingyired. See NOTICE.
/// Supports the shared Dock chip style preferences, scroll-wheel volume and Liquid Glass capsule mode.
public struct WiFiVolumeFABView: View {
    @StateObject private var snapshotStore = StatusTrioSnapshotStore.shared
    @State private var isHovered = false
    @AppStorage(DockWiFiItemPrefs.ringSourceKey) private var ringSourceRaw = DockWiFiRingSource.wifi.rawValue
    @AppStorage(DockWiFiItemPrefs.glyphKey) private var glyphRaw = DockWiFiGlyph.auto.rawValue
    @AppStorage(DockWiFiItemPrefs.tileShapeKey) private var tileShapeRaw = DockWiFiTileShape.circle.rawValue
    @AppStorage(DockWiFiItemPrefs.showDotsKey) private var showDots = true
    @AppStorage(DockWiFiItemPrefs.backgroundKey) private var backgroundRaw = StatusTrioDockBackground.follow.rawValue
    @AppStorage(DockWiFiItemPrefs.scrollEnabledKey) private var scrollEnabled = true
    @AppStorage(DockWiFiItemPrefs.scrollStepKey) private var scrollStep = 0.04
    @AppStorage(DockWiFiItemPrefs.naturalDirectionKey) private var naturalDirection = false
    @AppStorage(StatusTrioStrokeWeight.defaultsKey) private var strokeRaw = StatusTrioStrokeWeight.regular.rawValue
    var capsuleMode: Bool = false
    var dockScale: CGFloat = 1.0
    var onTap: (() -> Void)?

    public init(capsuleMode: Bool = false, dockScale: CGFloat = 1.0, onTap: (() -> Void)? = nil) {
        self.capsuleMode = capsuleMode
        self.dockScale = dockScale
        self.onTap = onTap
    }

    public var body: some View {
        let status = snapshotStore.snapshot.status
        let volume = status.volume
        let wifi = status.wifi
        let volumeLevel = volume.isMuted ? 0.0 : Double(volume.level)
        let activeDots = volume.isMuted ? 0 : Int(round(volumeLevel * 12.0))
        let ringSource = DockWiFiRingSource(rawValue: ringSourceRaw) ?? .wifi
        let wifiLevel = wifi.isConnected ? max(0.15, Double(wifi.signalSteps) / 3.0) : 0.0
        let ringLevel = ringSource == .wifi ? wifiLevel : volumeLevel
        let glyph = DockWiFiGlyph(rawValue: glyphRaw) ?? .auto
        let tileShape = DockWiFiTileShape(rawValue: tileShapeRaw) ?? .circle
        let background = StatusTrioDockBackground(rawValue: backgroundRaw) ?? .follow
        let weight = StatusTrioStrokeWeight.current()
        let visualScale = capsuleMode ? max(0.5, (54 * dockScale) / 40) : 1.0
        let ringWidth = max(1.2, weight.lineWidth)

        ZStack {
            ringTrack(level: ringLevel, lineWidth: ringWidth)
            if showDots {
                volumeDotsRing(activeCount: activeDots, isMuted: volume.isMuted)
            }
            Image(systemName: glyphName(glyph, wifi: wifi, volume: volume))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isHovered ? 1.0 : (wifi.isPoweredOn || ringSource == .volume ? 0.92 : 0.6)))
        }
        .frame(width: 40, height: 40)
        .scaleEffect(visualScale)
        .modifier(CapsuleOrTileModifier(capsuleMode: capsuleMode, isHovered: isHovered,
                                        tileShape: tileShape, background: background))
        .contentShape(Rectangle())
        .overlay(
            CapsuleVolumeScrollCatcher { delta, precise in
                guard scrollEnabled else { return }
                let prefs = DockWiFiItemPrefs(ringSource: ringSource, glyph: glyph, tileShape: tileShape,
                                              showDots: showDots, background: background,
                                              semanticColor: false, scrollEnabled: scrollEnabled,
                                              scrollStep: scrollStep, naturalDirection: naturalDirection)
                let change = prefs.volumeDelta(delta: delta, precise: precise)
                let next = min(max(status.volume.level + change, 0), 1)
                _ = snapshotStore.setVolume(next)
            }
        )
        .onHover { hovering in isHovered = hovering }
        .onTapGesture { onTap?() }
        .onAppear { snapshotStore.acquire() }
        .onDisappear { snapshotStore.release() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Control Center"))
        .accessibilityAddTraits(.isButton)
        .help(Text(verbatim: volume.isMuted ? "Control Center • Muted" : "Control Center • Volume: \(volume.percent)%"))
    }

    private func glyphName(_ glyph: DockWiFiGlyph, wifi: WiFiStatus, volume: VolumeStatus) -> String {
        switch glyph {
        case .auto: return wifi.isPoweredOn ? wifi.symbolName : volume.symbolName
        case .wifi: return wifi.symbolName
        case .bluetooth: return snapshotStore.snapshot.status.bluetoothAudioDeviceName == nil ? "dot.radiowaves.left.and.right" : "headphones"
        case .volume: return volume.symbolName
        }
    }

    @ViewBuilder
    private func ringTrack(level: Double, lineWidth: Double) -> some View {
        ZStack {
            if capsuleMode, #available(macOS 26.0, *) {
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(isHovered ? 0.34 : 0.20), Color.white.opacity(0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.75)
                    .frame(width: 34, height: 34)
            }
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
                .frame(width: 28, height: 28)
            Circle()
                .trim(from: 0, to: min(max(level, 0), 1))
                .stroke(Color.white.opacity(isHovered ? 0.95 : 0.78),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .frame(width: 28, height: 28)
                .rotationEffect(.degrees(-90))
        }
    }

    private func volumeDotsRing(activeCount: Int, isMuted: Bool) -> some View {
        let radius: Double = 14.0
        return ZStack {
            ForEach(0..<12, id: \.self) { index in
                let angle = -90.0 + Double(index) * 30.0
                let rad = angle * .pi / 180.0
                let x = radius * cos(rad)
                let y = radius * sin(rad)
                let isActive = !isMuted && index < activeCount
                Circle()
                    .fill(isActive ? Color.white.opacity(0.96) : Color.white.opacity(isMuted ? 0.08 : 0.18))
                    .frame(width: 2.3, height: 2.3)
                    .offset(x: CGFloat(x), y: CGFloat(y))
            }
        }
        .frame(width: 40, height: 40)
    }
}

private struct CapsuleOrTileModifier: ViewModifier {
    let capsuleMode: Bool
    let isHovered: Bool
    let tileShape: DockWiFiTileShape
    let background: StatusTrioDockBackground
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if capsuleMode {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if background == .follow || background == .clear {
            content.dockTileChrome(isHovered: isHovered)
        } else {
            let shape = RoundedRectangle(cornerRadius: tileShape == .circle ? 20 : 12, style: .continuous)
            let fill = background == .dark ? Color.black.opacity(isHovered ? 0.72 : 0.58)
                                           : Color.white.opacity(isHovered ? 0.88 : 0.76)
            let ink = background == .dark ? Color.white : Color.black
            content
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(ink.opacity(0.16), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        }
    }
}

/// Consumes scroll-wheel events locally over the Control Center Wi-Fi + Volume ring without forwarding
/// them to the main dock strip scroll view. Momentum phases are ignored so volume does not overshoot.
private struct CapsuleVolumeScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> CapsuleVolumeScrollView {
        let view = CapsuleVolumeScrollView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: CapsuleVolumeScrollView, context: Context) {
        nsView.onScroll = onScroll
    }
}

private final class CapsuleVolumeScrollView: NSView {
    var onScroll: ((CGFloat, Bool) -> Void)?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil, NSApp.currentEvent?.type == .scrollWheel else { return nil }
        return self
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.05 else { return }
        onScroll?(delta, event.hasPreciseScrollingDeltas)
    }
}
