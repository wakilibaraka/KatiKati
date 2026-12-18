import AppKit
import SwiftUI

/// Everything the deck draws is driven by this model (Phase 7A-D2); the controller owns panels, timers and
/// the state machine and just publishes into it.
@MainActor
final class DeckViewModel: ObservableObject {
    @Published var state: DeckState = .rest
    /// False → tabs are off-screen (rest / exiting); true → shingled in. Flipped two frames after the panel resizes.
    @Published var revealed = false
    /// The panel is fan-sized (stays true while the exit animation plays, until the panel shrinks to the pill).
    @Published var showsFan = false
    @Published var showAll = false
    @Published var showArchived = false
    @Published var tabs: [Note] = []
    @Published var buttons: [DeckButton] = []
    @Published var tileStyle: EdgeTileStyle = .glass
    @Published var iconSet: EdgeIconSet = .classic
    @Published var barStyle: EdgeBarStyle = .paper
    @Published var magnifyPeak: CGFloat = DeckMagnification.maxScale
    @Published var scale: Double = 1
    @Published var magnify = true
    /// Pointer's y in the panel's top-left space while it is over the fanned deck (drives button magnification).
    @Published var pointerY: CGFloat?
    @Published var tabFont: String = ""
    @Published var onRight = true
    @Published var showRunningDots = true
    @Published var collapseToButton = false
    /// Pill / tile accent colours when there are no note tabs.
    @Published var accentDashes: [NotePaletteEntry] = []

    @Published var keyboardSelectionIndex: Int? = nil
    /// Tab frames in the panel's top-left view space (published by the tabs themselves); the controller turns the
    /// mouse poll into hover-preview / hover-open from these, so no SwiftUI hover callbacks are needed.
    @Published var tabFrames: [String: CGRect] = [:]
    /// Round-button frames (same space) by index in `buttons`; drives the hover-name bubble.
    @Published var buttonFrames: [Int: CGRect] = [:]

    var onTab: (String, CGRect) -> Void = { _, _ in }
    var onReorder: (String, Int) -> Void = { _, _ in }
    var onContext: (DeckContextAction, String) -> Void = { _, _ in }
    var onDragging: (Bool) -> Void = { _ in }
    /// ⌥-drag of the resting pill: `true` while moving, `false` on release.
    var onPillDrag: (Bool) -> Void = { _ in }
    var onButton: (DeckButton, CGRect) -> Void = { _, _ in }

    var metrics: DeckMetrics { DeckMetrics(scale: CGFloat(scale)) }
    var deckFont: DeckFont { DeckFont(postScript: tabFont, scale: CGFloat(scale)) }

    var filteredTabs: [Note] { tabs.filter { showArchived || !$0.archived } }
    var visibleTabs: [Note] {
        let filtered = filteredTabs
        return showAll ? filtered : Array(filtered.prefix(DeckGeometry.fanLimit))
    }
    var hiddenCount: Int { showAll ? 0 : max(0, filteredTabs.count - DeckGeometry.fanLimit) }

    /// One layout used by both the view and the controller's panel sizing.
    func layout(panelHeight: CGFloat) -> DeckLayout {
        let font = deckFont
        let measure = font.measure
        let longest = visibleTabs.map { measure.total(VerticalLabelLayout.runs(for: $0.displayTitle.uppercased())) }.max() ?? 0
        let totalBtnHeight: CGFloat?
        if buttons.contains(where: { $0.isRichCard }) {
            let h = buttons.map { $0.cardHeight(unit: metrics.buttonSize) }.reduce(0, +)
            let gaps = CGFloat(max(0, buttons.count - 1)) * 4
            totalBtnHeight = h + gaps
        } else {
            totalBtnHeight = nil
        }
        return DeckGeometry.layout(metrics, panelHeight: panelHeight, count: visibleTabs.count,
                                   hasMore: hiddenCount > 0, longestLabel: longest, buttons: buttons.count,
                                   buttonsHeight: totalBtnHeight)
    }

    /// Items that give the pill its dashes: note tabs + button accents so 1 note never collapses the pill.
    var pillItemCount: Int {
        let raw = max(1, filteredTabs.count + buttons.count)
        return collapseToButton ? min(3, raw) : raw
    }
}

/// A live or pinned macOS app shown on the EdgeBar (ExtraDock preset).
struct EdgeAppItem: Hashable, Identifiable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let isRunning: Bool
    let isActive: Bool
}

/// Root view of a deck panel: the pill at rest, the fan otherwise.
struct DeckRootView: View {
    @ObservedObject var model: DeckViewModel
    @AppStorage("com.katikati.theme.followDockTheme") private var followDockTheme = true
    @AppStorage("com.katikati.theme.material") private var dockThemeToken = DockThemeStyle.auto.token
    @Environment(\.colorScheme) private var colorScheme

    private var activeThemeStyle: DockThemeStyle {
        followDockTheme ? (DockThemeStyle(token: dockThemeToken) ?? .auto) : .auto
    }

    var body: some View {
        let tokens = DockThemeTokens.resolved(for: colorScheme, style: activeThemeStyle)
        ZStack {
            if model.showsFan { DeckFanView(model: model) } else { DeckPillView(model: model) }
        }
        .overlay {
            if followDockTheme, activeThemeStyle.tintsPlate, model.showsFan {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tokens.styleTokens.rim.color.opacity(0.35), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.dockThemeStyle, activeThemeStyle)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Right-click menu actions on a tab.
enum DeckContextAction: Equatable {
    case togglePin
    case archive
    case delete
    case color(Int)
}

private struct TabFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Round buttons stacked under the tabs.
enum DeckButton: Hashable {
    case app(EdgeAppItem)
    case focus
    case clock
    case batteryWifi
    case habits
    case hydration
    case food
    case notesPreview
    case counter
    case stickyNote
    case analogClock
    case bluetoothWifi
    case remindersAndTasks
    case systemAndBattery
    case timeAndAlarms
    case captureAndScreenshot
    case newNote
    case settings
    case status(StatusKind)
    case widget(WidgetTile)
    case productivity(ProductivityItem)

    var symbol: String {
        switch self {
        case .app: return "app.fill"
        case .focus: return "bolt.fill"
        case .clock: return "clock.fill"
        case .batteryWifi: return "battery.100.bolt"
        case .habits: return "square.grid.3x3.fill"
        case .hydration: return "drop.fill"
        case .food: return "fork.knife"
        case .notesPreview: return "note.text"
        case .counter: return "plusminus.circle.fill"
        case .stickyNote: return "note.text"
        case .analogClock: return "clock"
        case .bluetoothWifi: return "antenna.radiowaves.left.and.right"
        case .remindersAndTasks: return "checklist"
        case .systemAndBattery: return "cpu"
        case .timeAndAlarms: return "alarm.fill"
        case .captureAndScreenshot: return "camera.viewfinder"
        case .newNote: return "plus"
        case .settings: return "gearshape"
        case .status(.wifi): return "wifi"
        case .status(.battery): return "battery.100"
        case .status(.volume): return "speaker.wave.2.fill"
        case .widget(.weather): return "cloud.sun.fill"
        case .widget(.nowPlaying): return "music.note"
        case .widget(.bluetooth): return "wave.3.right.circle.fill"
        case .widget(.systemMonitor): return "cpu"
        case .widget(.aiUsage): return "chart.donut"
        case .productivity(.reminders): return "checklist"
        case .productivity(.alarms): return "alarm.fill"
        case .productivity(.time): return "timer"
        case .productivity(.tasks): return "list.bullet.rectangle"
        case .productivity(.clipboard): return "doc.on.clipboard"
        case .productivity(.capture): return "text.viewfinder"
        case .productivity(.screenshot): return "camera.viewfinder"
        case .productivity(.windows): return "rectangle.split.2x1"
        case .productivity(.screenTime): return "hourglass"
        }
    }

    var edgeItem: EdgeItem? {
        switch self {
        case .app: return .apps
        case .focus: return .focus
        case .clock: return .clock
        case .batteryWifi: return .batteryWifi
        case .habits: return .habits
        case .hydration: return .hydration
        case .food: return .food
        case .notesPreview: return .notesPreview
        case .counter: return .counter
        case .stickyNote: return .stickyNote
        case .analogClock: return .analogClock
        case .newNote: return .newNote
        case .settings: return .settings
        case .bluetoothWifi, .widget(.bluetooth): return .bluetooth
        case .systemAndBattery, .widget(.systemMonitor): return .systemMonitor
        case .remindersAndTasks: return .reminders
        case .timeAndAlarms: return .time
        case .captureAndScreenshot: return .capture
        case .status: return .status
        case let .widget(tile):
            switch tile {
            case .weather: return .weather
            case .nowPlaying: return .nowPlaying
            case .bluetooth: return .bluetooth
            case .systemMonitor: return .systemMonitor
            case .aiUsage: return .aiUsage
            }
        case let .productivity(item):
            switch item {
            case .reminders: return .reminders
            case .alarms: return .alarms
            case .time: return .time
            case .tasks: return .tasks
            case .clipboard: return .clipboard
            case .capture: return .capture
            case .screenshot: return .screenshot
            case .windows: return .windows
            case .screenTime: return .screenTime
            }
        }
    }

    /// Palette index for the coloured style (stable per button).
    var accent: Int {
        switch self {
        case .app: return 4
        case .focus: return 2
        case .clock: return 5
        case .batteryWifi: return 4
        case .habits: return 6
        case .hydration: return 1
        case .food: return 3
        case .notesPreview: return 0
        case .counter: return 2
        case .stickyNote: return 0
        case .analogClock: return 5
        case .bluetoothWifi: return 4
        case .remindersAndTasks: return 3
        case .systemAndBattery: return 5
        case .timeAndAlarms: return 6
        case .captureAndScreenshot: return 2
        case .newNote: return 0
        case .settings: return 7
        case .status(.wifi): return 4
        case .status(.battery): return 5
        case .status(.volume): return 3
        case .widget(.weather): return 1
        case .widget(.nowPlaying): return 2
        case .widget(.bluetooth): return 4
        case .widget(.systemMonitor): return 6
        case .widget(.aiUsage): return 0
        case .productivity(.reminders): return 3
        case .productivity(.alarms): return 6
        case .productivity(.time): return 5
        case .productivity(.tasks): return 2
        case .productivity(.clipboard): return 1
        case .productivity(.capture): return 4
        case .productivity(.screenshot): return 2
        case .productivity(.windows): return 7
        case .productivity(.screenTime): return 0
        }
    }
}

// MARK: - Bezel Dock Shape (ExtraDock)

/// Vertical bezel-melded dock silhouette with concave top and bottom flaring ears flush against the screen edge.
struct EdgeBezelDockShape: Shape {
    var onRight: Bool = true
    var earRadius: CGFloat = 10
    var cornerRadius: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = min(2, rect.width * 0.15)
        let span = max(1, rect.width - inset)
        let r = min(cornerRadius, span * 0.55, rect.height * 0.25)
        let ear = min(earRadius, max(0, span - r), max(0, (rect.height - 2 * r) * 0.25))
        var p = Path()
        if onRight {
            let edgeX = rect.maxX
            let innerX = rect.minX + inset
            let topY = rect.minY + ear
            let botY = rect.maxY - ear
            p.move(to: CGPoint(x: edgeX, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: edgeX - ear, y: topY), control: CGPoint(x: edgeX, y: topY))
            p.addLine(to: CGPoint(x: innerX + r, y: topY))
            p.addQuadCurve(to: CGPoint(x: innerX, y: topY + r), control: CGPoint(x: innerX, y: topY))
            p.addLine(to: CGPoint(x: innerX, y: botY - r))
            p.addQuadCurve(to: CGPoint(x: innerX + r, y: botY), control: CGPoint(x: innerX, y: botY))
            p.addLine(to: CGPoint(x: edgeX - ear, y: botY))
            p.addQuadCurve(to: CGPoint(x: edgeX, y: rect.maxY), control: CGPoint(x: edgeX, y: botY))
            p.closeSubpath()
        } else {
            let edgeX = rect.minX
            let innerX = rect.maxX - inset
            let topY = rect.minY + ear
            let botY = rect.maxY - ear
            p.move(to: CGPoint(x: edgeX, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: edgeX + ear, y: topY), control: CGPoint(x: edgeX, y: topY))
            p.addLine(to: CGPoint(x: innerX - r, y: topY))
            p.addQuadCurve(to: CGPoint(x: innerX, y: topY + r), control: CGPoint(x: innerX, y: topY))
            p.addLine(to: CGPoint(x: innerX, y: botY - r))
            p.addQuadCurve(to: CGPoint(x: innerX - r, y: botY), control: CGPoint(x: innerX, y: botY))
            p.addLine(to: CGPoint(x: edgeX + ear, y: botY))
            p.addQuadCurve(to: CGPoint(x: edgeX, y: rect.maxY), control: CGPoint(x: edgeX, y: botY))
            p.closeSubpath()
        }
        return p
    }
}

// MARK: - Pill (at rest)

struct DeckPillView: View {
    @ObservedObject var model: DeckViewModel

    private var dashes: [Color] {
        let noteColors = model.tabs.map { NotePalette.entry(at: $0.color).dashColor }
        let buttonColors = model.barStyle == .paper
            ? model.accentDashes.map { _ in AIUsagePalette.coral }
            : model.accentDashes.map(\.dashColor)
        let colors = noteColors + buttonColors
        let m = model.collapseToButton ? 3 : DeckGeometry.maxDashes
        return Array(colors.prefix(m)) + (colors.count > m ? [Color.secondary.opacity(0.5)] : [])
    }

    @ViewBuilder private var pillBackground: some View {
        if model.barStyle == .bezelDock || model.collapseToButton {
            EdgeBezelDockShape(onRight: model.onRight, earRadius: 6, cornerRadius: 6)
                .fill(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95))
                .overlay(
                    EdgeBezelDockShape(onRight: model.onRight, earRadius: 6, cornerRadius: 6)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.5)
                )
        } else if model.barStyle == .fluid {
            // One droplet, no dashes cut out of it: the note colours ride on top as glowing dots.
            FluidRailBody(centers: [], radius: model.metrics.pillWidth / 2, vertical: true,
                          lightAtStart: !model.onRight)
        } else if model.barStyle == .liquidGlass {
            EdgeGlassSurface(shape: Capsule(style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AIUsagePalette.ground)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 6, x: model.onRight ? -2 : 2, y: 1)
        }
    }

    var body: some View {
        let m = model.metrics
        Group {
            if dashes.isEmpty && model.barStyle == .bezelDock {
                EdgeRevealLipView(side: model.onRight ? .right : .left, isHovered: false)
            } else {
                VStack(spacing: m.dashGap) {
                    ForEach(Array((dashes.isEmpty ? [Color.secondary.opacity(0.4)] : dashes).enumerated()), id: \.offset) { _, c in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(c).frame(width: m.dashWidth, height: m.dashHeight)
                    }
                }
                .padding(.vertical, m.pillPad)
                .frame(width: m.pillWidth)
                .background(pillBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.onRight ? .trailing : .leading)
        .padding(model.onRight ? .trailing : .leading, 1)
        .contentShape(Rectangle())
        .accessibilityLabel(Text("Edge Bars"))
        .help(Text("Edge Bars"))
        // The panel only accepts mouse events at rest while ⌥ is held over it, so a plain click never lands here.
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { _ in model.onPillDrag(true) }
            .onEnded { _ in model.onPillDrag(false) })
    }
}

// MARK: - Fan

private struct LocalButtonMidYsKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

struct DeckFanView: View {
    @ObservedObject var model: DeckViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragID: String?
    @State private var dragTarget = 0
    @State private var hoveredIndex: Int?
    @State private var localButtonMidYs: [Int: CGFloat] = [:]

    private var visibleTabs: [Note] { model.visibleTabs }
    private var hiddenCount: Int { model.hiddenCount }

    var body: some View {
        let m = model.metrics
        let font = model.deckFont
        GeometryReader { geo in
            let layout = model.layout(panelHeight: max(1, geo.size.height))
            ZStack(alignment: model.onRight ? .topTrailing : .topLeading) {
                stack(layout: layout, metrics: m, font: font)
                    .padding(.vertical, model.barStyle == .bezelDock ? 10 * CGFloat(model.scale) : 0)
                    .padding(model.onRight ? .leading : .trailing, model.barStyle == .bezelDock ? 6 * CGFloat(model.scale) : 0)
                    .background(alignment: model.onRight ? .trailing : .leading) {
                        if model.barStyle == .paper {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AIUsagePalette.ground)
                                .opacity(model.revealed ? 1 : 0)
                        } else if model.barStyle == .bezelDock {
                            EdgeBezelDockShape(onRight: model.onRight, earRadius: 10, cornerRadius: 13)
                                .fill(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.96))
                                .overlay(
                                    EdgeBezelDockShape(onRight: model.onRight, earRadius: 10, cornerRadius: 13)
                                        .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                                )
                                .shadow(color: .black.opacity(0.32), radius: 8, x: model.onRight ? -2 : 2, y: 2)
                                .opacity(model.revealed ? 1 : 0)
                                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.revealed)
                        }
                    }
                    .overlay(alignment: model.onRight ? .trailing : .leading) {
                        if model.barStyle != .bezelDock { spine(layout) }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.onRight ? .topTrailing : .topLeading)
            .padding(.top, max(0, (geo.size.height - (layout.stackHeight + (model.barStyle == .bezelDock ? 20 * CGFloat(model.scale) : 0))) / 2))
            .overlay(alignment: model.onRight ? .topTrailing : .topLeading) {
                Button {
                    model.showArchived.toggle()
                    model.showAll = false
                } label: {
                    Image(systemName: model.showArchived ? "archivebox.fill" : "archivebox")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(5)
                        .background(.black.opacity(0.25), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.8))
                .help(Text("Archive"))
                .padding(model.onRight ? .trailing : .leading, 4)
            }
        }
    }

    private func stack(layout: DeckLayout, metrics m: DeckMetrics, font: DeckFont) -> some View {
        let total = visibleTabs.count + (hiddenCount > 0 ? 1 : 0) + model.buttons.count
        // Negative spacing makes the tabs shingle, but it would also overlap the buttons: undo it per button.
        let spacing = visibleTabs.isEmpty ? 0 : layout.spacing
        return VStack(spacing: spacing) {
            ForEach(Array(visibleTabs.enumerated()), id: \.element.id) { idx, note in
                DeckTab(note: note, isOpen: model.state.expandedID == note.id, height: layout.itemHeight, strip: layout.pitch,
                        onRight: model.onRight, metrics: m, deckFont: font, lifted: dragID == note.id, barStyle: model.barStyle,
                        action: { rect in model.onTab(note.id, rect) },
                        menu: { model.onContext($0, note.id) },
                        onDragChanged: { dy in
                            if dragID != note.id { dragID = note.id; dragTarget = idx; model.onDragging(true) }
                            let next = DeckGeometry.dragTarget(from: idx, dy: dy, pitch: layout.pitch, count: visibleTabs.count)
                            if next != dragTarget { dragTarget = next }
                        },
                        onDragEnded: { dy in
                            let to = DeckGeometry.dragTarget(from: idx, dy: dy, pitch: layout.pitch, count: visibleTabs.count)
                            dragID = nil
                            model.onDragging(false)
                            if to != idx { model.onReorder(note.id, to - idx) }
                        })
                    .offset(y: dragID == nil ? 0 : DeckGeometry.dragShift(
                        index: idx, from: visibleTabs.firstIndex { $0.id == dragID } ?? idx, to: dragTarget, pitch: layout.pitch))
                    .animation(dragID == note.id ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: dragTarget)
                    .zIndex(dragID == note.id ? 900 : 0)
                    .staged(index: idx, total: total, revealed: model.revealed, onRight: model.onRight, travel: m.tabWidth + 24)
            }
            if hiddenCount > 0 {
                DeckMoreTab(count: hiddenCount, height: m.moreTabHeight, width: m.tabWidth, onRight: model.onRight) { model.showAll = true }
                    .padding(.top, m.tabGap - spacing)
                    .staged(index: visibleTabs.count, total: total, revealed: model.revealed, onRight: model.onRight, travel: m.tabWidth + 24)
            }
            ForEach(Array(model.buttons.enumerated()), id: \.element) { i, button in
                let isCard = button.isRichCard
                let hoveredKey = hoveredIndex.map(String.init)
                let row = DeckRoundButton(
                    button: button,
                    style: model.tileStyle,
                    iconSet: model.iconSet,
                    barStyle: model.barStyle,
                    peak: model.magnifyPeak,
                    size: m.buttonSize,
                    onRight: model.onRight,
                    showRunningDots: model.showRunningDots,
                    pointerY: model.magnify ? model.pointerY : nil
                ) { rect in model.onButton(button, rect) }
                    .background(GeometryReader { proxy in
                        Color.clear
                            .preference(key: ButtonFramesKey.self, value: [i: proxy.frame(in: .global)])
                            .preference(key: LocalButtonMidYsKey.self, value: [i: proxy.frame(in: .named("edgeButtonStack")).midY])
                    })
                    .scaleEffect(EdgeSpotlightPolicy.scale(hoveredID: hoveredKey, itemID: String(i), reduceMotion: reduceMotion))
                    .opacity(EdgeSpotlightPolicy.opacity(hoveredID: hoveredKey, itemID: String(i)))
                    .onHover { isOver in
                        hoveredIndex = isOver ? i : (hoveredIndex == i ? nil : hoveredIndex)
                    }
                    .padding(.top, (i == 0 && visibleTabs.isEmpty && hiddenCount == 0 ? 0 : (isCard ? 4 : m.buttonGap) - spacing))
                    .padding(model.onRight ? .trailing : .leading, isCard ? 0 : (m.tabWidth - m.buttonSize) / 2)
                    .staged(index: visibleTabs.count + (hiddenCount > 0 ? 1 : 0) + i, total: total, revealed: model.revealed,
                            onRight: model.onRight, travel: m.tabWidth + 24)

                if button == .settings {
                    row.dropDestination(for: String.self) { items, _ in
                        handleRemoveDrop(items: items)
                    }
                } else if let raw = button.edgeItem?.rawValue {
                    row.draggable(raw)
                } else {
                    row
                }
            }
        }
        .coordinateSpace(name: "edgeButtonStack")
        .frame(width: model.buttons.contains { $0.isRichCard } ? max(52, m.tabWidth * 1.75) : m.tabWidth)
        .animation(.easeInOut(duration: 0.18), value: visibleTabs.map(\.id))
        .onPreferenceChange(TabFramesKey.self) { frames in
            if model.tabFrames != frames { model.tabFrames = frames }
        }
        .onPreferenceChange(ButtonFramesKey.self) { frames in
            if model.buttonFrames != frames { model.buttonFrames = frames }
        }
        .onPreferenceChange(LocalButtonMidYsKey.self) { mids in
            if localButtonMidYs != mids { localButtonMidYs = mids }
        }
        .dropDestination(for: String.self) { items, location in
            handleReorderDrop(items: items, pointerY: location.y)
        }
    }

    private func handleReorderDrop(items: [String], pointerY: CGFloat) -> Bool {
        guard let raw = items.first, let dropped = EdgeItem(rawValue: raw) else { return false }
        let orderedMids = localButtonMidYs.sorted { $0.key < $1.key }.map(\.value)
        let insertAt = EdgeInsertIndex.index(forY: pointerY, itemMidYs: orderedMids)
        let currentItems = model.buttons.compactMap(\.edgeItem)
        let nextOrder = EdgeCustomOrder.inserting(dropped, at: insertAt, in: currentItems)
        UserDefaults.standard.set(EdgeCustomOrder.encode(nextOrder.map(\.rawValue)), forKey: EdgeCustomOrder.defaultsKey)
        NotificationCenter.default.post(name: Notification.Name("com.katikati.edge.orderDidChange"), object: nil)
        return true
    }

    private func handleRemoveDrop(items: [String]) -> Bool {
        guard let raw = items.first, let dropped = EdgeItem(rawValue: raw), dropped != .settings else { return false }
        let currentItems = model.buttons.compactMap(\.edgeItem)
        let nextOrder = EdgeCustomOrder.removing(dropped, from: currentItems)
        UserDefaults.standard.set(EdgeCustomOrder.encode(nextOrder.map(\.rawValue)), forKey: EdgeCustomOrder.defaultsKey)
        NotificationCenter.default.post(name: Notification.Name("com.katikati.edge.orderDidChange"), object: nil)
        return true
    }

    private func spine(_ layout: DeckLayout) -> some View {
        EdgeLine()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            .foregroundColor(model.barStyle == .paper ? AIUsagePalette.coral.opacity(0.65) : Color.white.opacity(0.35))
            .frame(width: 1, height: layout.stackHeight + 26)
            .padding(model.onRight ? .trailing : .leading, 3)
            .allowsHitTesting(false)
    }
}

// MARK: - Tabs

/// A paper tab: its title turned on its side, leaning 3°, drawn past the screen edge so the lean opens no wedge.
struct DeckTab: View {
    let note: Note
    let isOpen: Bool
    let height: CGFloat
    /// The part of this tab the next one does not cover.
    let strip: CGFloat
    let onRight: Bool
    let metrics: DeckMetrics
    let deckFont: DeckFont
    var lifted = false
    var barStyle: EdgeBarStyle = .paper
    let action: (CGRect) -> Void
    var menu: (DeckContextAction) -> Void = { _ in }
    var onDragChanged: (CGFloat) -> Void = { _ in }
    var onDragEnded: (CGFloat) -> Void = { _ in }

    @State private var hovering = false
    @State private var dragging = false
    /// Local so only this tab redraws while it follows the pointer (not animated: a spring reads as lag).
    @State private var dy: CGFloat = 0

    var body: some View {
        let palette = NotePalette.entry(at: note.color)
        ZStack(alignment: .top) {
            if barStyle == .fluid {
                // A dark shard with the note's own colour as its edge stripe, so colour still says
                // which note this is without a paper tab in the middle of a black rail.
                ZStack(alignment: onRight ? .leading : .trailing) {
                    EdgeTabShape(onRight: onRight)
                        .fill(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(isOpen || hovering ? 0.98 : 0.9))
                    Rectangle().fill(palette.dashColor).frame(width: 2.5).padding(.vertical, 5)
                }
                .shadow(color: .black.opacity(lifted ? 0.42 : 0.28), radius: lifted ? 16 : 8, x: onRight ? -3 : 3, y: 2)
            } else if barStyle == .liquidGlass {
                EdgeGlassSurface(shape: EdgeTabShape(onRight: onRight), tint: palette.paperColor)
                    .opacity(isOpen || hovering || lifted ? 1 : 0.92)
            } else {
                EdgeTabShape(onRight: onRight)
                    .fill(palette.paperColor)
                    .shadow(color: .black.opacity(lifted ? 0.42 : (isOpen || hovering ? 0.32 : 0.22)),
                            radius: lifted ? 16 : (isOpen || hovering ? 9 : 6), x: onRight ? -3 : 3, y: lifted ? 6 : 2)
            }
            VerticalTabLabel(title: note.displayTitle, strip: strip, onRight: onRight,
                             ink: barStyle == .fluid ? Color.white.opacity(0.9) : palette.inkColor,
                             metrics: metrics, deckFont: deckFont)
                .offset(x: onRight ? -metrics.bleed / 2 : metrics.bleed / 2)
        }
        .frame(width: metrics.tabWidth + metrics.bleed, height: height, alignment: .top)
        .rotationEffect(.degrees(DeckGeometry.lean(onRight: onRight)), anchor: onRight ? .trailing : .leading)
        .offset(x: onRight ? metrics.bleed : -metrics.bleed)
        .frame(width: metrics.tabWidth)
        .contentShape(Rectangle())
        .overlay(alignment: onRight ? .topTrailing : .topLeading) {
            if note.pinned {
                Circle().fill(palette.dashColor).frame(width: 5, height: 5)
                    .padding(.top, 7).padding(onRight ? .trailing : .leading, 9)
            }
        }
        .overlay(
            GeometryReader { proxy in
                Color.clear.contentShape(Rectangle()).gesture(press(frame: proxy.frame(in: .global)))
            }
        )
        .background(GeometryReader { proxy in
            Color.clear.preference(key: TabFramesKey.self, value: [note.id: proxy.frame(in: .global)])
        })
        .scaleEffect(lifted ? 1.04 : 1, anchor: onRight ? .trailing : .leading)
        .offset(y: dy)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isOpen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: note.displayTitle))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { action(.zero) }
        .nativeContextMenu { buildContextMenu() }
    }

    /// One gesture, not a tap competing with a long-press: a press that never travels is a tap; anything past the
    /// slop is a reorder drag (and can no longer fire the tap). Global space so the tab's own offset can't feed back.
    private func press(frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                if !dragging, abs(v.translation.height) > DeckGeometry.dragSlop { dragging = true }
                guard dragging else { return }
                dy = v.translation.height
                onDragChanged(dy)
            }
            .onEnded { v in
                if dragging {
                    onDragEnded(v.translation.height)
                } else if abs(v.translation.height) <= DeckGeometry.dragSlop {
                    action(frame)
                }
                dragging = false
                dy = 0
            }
    }

    /// The note tab's right-click, wearing the same header as every other surface: the note's name,
    /// its pin state, and the three actions a glance at the rail actually offers.
    private func buildContextMenu() -> NSMenu {
        let nsMenu = NSMenu()
        nsMenu.addItem(DockMenuChrome.header(
            icon: nil,
            symbol: "note.text",
            title: note.displayTitle,
            status: note.pinned ? String(localized: "Pin") : nil,
            tiles: [
                .init(symbol: note.pinned ? "pin.slash" : "pin",
                      caption: note.pinned ? String(localized: "Unpin") : String(localized: "Pin")) {
                    menu(.togglePin)
                },
                .init(symbol: "tray.and.arrow.down", caption: String(localized: "Archive")) {
                    menu(.archive)
                },
                .init(symbol: "trash", caption: String(localized: "Delete")) {
                    menu(.delete)
                },
            ],
            menu: nsMenu
        ))
        nsMenu.addItem(.separator())
        let pinRow = MenuChrome.action(note.pinned ? String(localized: "Unpin") : String(localized: "Pin"),
                                       symbol: note.pinned ? "pin.slash" : "pin", in: nsMenu) {
            menu(.togglePin)
        }
        pinRow.state = note.pinned ? .on : .off
        MenuChrome.submenu(String(localized: "Color"), symbol: "paintpalette", in: nsMenu) { sub in
            for index in 0..<NotePalette.all.count {
                let item = ClosureMenuItem(Self.colorTitle(index)) { menu(.color(index)) }
                item.state = index == note.color ? .on : .off
                sub.addItem(item)
            }
        }
        MenuChrome.action(String(localized: "Archive"), symbol: "tray.and.arrow.down", in: nsMenu) {
            menu(.archive)
        }
        nsMenu.addItem(.separator())
        MenuChrome.action(String(localized: "Delete"), symbol: "trash", in: nsMenu) { menu(.delete) }
        return nsMenu
    }

    static func colorTitle(_ index: Int) -> String {
        NotePalette.entry(at: index).name
    }

    static func colorName(_ index: Int) -> Text {
        switch NotePalette.entry(at: index).name {
        case "Lemon": return Text("Lemon")
        case "Peach": return Text("Peach")
        case "Rose": return Text("Rose")
        case "Lilac": return Text("Lilac")
        case "Sky": return Text("Sky")
        case "Mint": return Text("Mint")
        case "Sand": return Text("Sand")
        default: return Text("Slate")
        }
    }
}

struct DeckMoreTab: View {
    let count: Int
    let height: CGFloat
    let width: CGFloat
    let onRight: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                EdgeTabShape(onRight: onRight, radius: 9)
                    .fill(.ultraThinMaterial)
                    .shadow(color: .black.opacity(0.18), radius: 5, x: onRight ? -2 : 2, y: 1)
                Text(verbatim: "+\(count)").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(DeckPressStyle())
    }
}

// MARK: - Round buttons (glass or coloured)

struct DeckRoundButton: View {
    let button: DeckButton
    let style: EdgeTileStyle
    var iconSet: EdgeIconSet = .classic
    var barStyle: EdgeBarStyle = .paper
    var peak: CGFloat = DeckMagnification.maxScale
    let size: CGFloat
    var onRight = true
    var showRunningDots = true
    /// Pointer y in panel space (nil = no magnification).
    var pointerY: CGFloat?
    let action: (CGRect) -> Void

    @State private var hovering = false

    var body: some View {
        GeometryReader { proxy in
            Button {
                action(proxy.frame(in: .global))
            } label: {
                buttonContent
                    .scaleEffect(magnification(proxy.frame(in: .global).midY), anchor: onRight ? .trailing : .leading)
                    .animation(.easeOut(duration: 0.1), value: pointerY)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .frame(width: button.isRichCard ? max(52, size * 1.85) : size,
               height: button.isRichCard ? button.cardHeight(unit: size) : size)
        .accessibilityLabel(button.labelText)
    }

    @ViewBuilder
    private var buttonContent: some View {
        if button == .widget(.aiUsage) {
            AIUsageEdgeTile(size: size)
        } else if button.isRichCard {
            DeckRichCardView(button: button, width: max(52, size * 1.85), onRight: onRight, barStyle: barStyle)
                .scaleEffect(hovering ? 1.03 : 1)
        } else if case let .app(app) = button {
            Image(nsImage: AppIconResolver.icon(for: app.bundleID))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size * 0.9, height: size * 0.9)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .frame(width: size, height: size)
                .overlay(alignment: onRight ? .trailing : .leading) {
                    if showRunningDots && app.isRunning {
                        let dot = max(4, size * 0.15)
                        Circle()
                            .fill(Color.green)
                            .frame(width: dot, height: dot)
                            .offset(x: onRight ? 2 : -2)
                    }
                }
                .scaleEffect(hovering ? 1.08 : 1)
                .contentShape(Rectangle())
        } else {
            Image(systemName: button.symbol)
                .font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(barStyle == .liquidGlass ? Color.primary.opacity(0.85) : .white)
                .shadow(color: .black.opacity(iconSet == .realistic ? 0.35 : 0), radius: 1, y: 1)
                .frame(width: size, height: size)
                .background(background)
                .scaleEffect(hovering ? 1.08 : 1)
                .contentShape(Circle())
        }
    }

    private func magnification(_ centerY: CGFloat) -> CGFloat {
        guard let pointerY else { return 1 }
        return DeckMagnification.scale(distance: pointerY - centerY, maxScale: peak)
    }

    @ViewBuilder private var background: some View {
        let accent = NotePalette.entry(at: button.accent).dashColor
        if barStyle == .bezelDock {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.18 : 0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
        } else if barStyle == .fluid {
            // A bead on the rail: the ring is the button, the interior stays the bar's own body.
            Circle().strokeBorder(
                LinearGradient(colors: [accent.opacity(0.85), Color.white.opacity(0.18)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1.5
            )
            .background(Circle().fill(Color.white.opacity(hovering ? 0.10 : 0.04)))
        } else if barStyle == .liquidGlass {
            EdgeGlassSurface(shape: Circle(), tint: accent)
        } else {
            paperBackground(accent)
        }
    }

    @ViewBuilder private func paperBackground(_ accent: Color) -> some View {
        switch iconSet {
        case .modern:
            // Flat squircle tile with a soft two-stop gradient of the button's accent.
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                .shadow(color: accent.opacity(0.35), radius: 4, y: 2)
        case .realistic:
            // Raised glass bead: body gradient, bright top gloss, inner rim, contact shadow.
            ZStack {
                Circle().fill(RadialGradient(colors: [accent.opacity(0.95), accent.opacity(0.55)], center: .topLeading,
                                             startRadius: 1, endRadius: size))
                Circle().fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .center))
                    .padding(size * 0.06).mask(Circle().padding(size * 0.02))
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .black.opacity(0.25)], startPoint: .top, endPoint: .bottom),
                                      lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
        case .classic:
            let rim = style == .coloured ? accent : AIUsagePalette.track
            Circle().fill(hovering ? AIUsagePalette.coral.opacity(0.35) : AIUsagePalette.card)
                .overlay(Circle().strokeBorder(rim, lineWidth: 1))
        }
    }

    private var label: Text { button.labelText }
}

// MARK: - Staging (the 42 ms shingle)

private struct DeckStaged: ViewModifier {
    let index: Int
    let total: Int
    let revealed: Bool
    let onRight: Bool
    let travel: CGFloat

    func body(content: Content) -> some View {
        let delay = revealed ? Double(index) * 0.042 : Double(max(0, total - 1 - index)) * 0.030
        content
            .offset(x: revealed ? 0 : (onRight ? travel : -travel))
            .opacity(revealed ? 1 : 0)
            .animation(.spring(response: 0.34, dampingFraction: 0.84).delay(delay), value: revealed)
    }
}

extension View {
    fileprivate func staged(index: Int, total: Int, revealed: Bool, onRight: Bool, travel: CGFloat) -> some View {
        modifier(DeckStaged(index: index, total: total, revealed: revealed, onRight: onRight, travel: travel))
    }
}

extension DeckButton {
    /// The button's name (hover bubble, tooltip, VoiceOver).
    var labelText: Text {
        switch self {
        case let .app(item): return Text(verbatim: item.name)
        case .focus: return Text("Focus")
        case .clock: return Text("Clock")
        case .batteryWifi: return Text("Battery & Wi-Fi")
        case .habits: return Text("Habits")
        case .hydration: return Text("Hydration")
        case .food: return Text("Nutrition")
        case .notesPreview: return Text("Notes")
        case .counter: return Text("Counter")
        case .stickyNote: return Text("Sticky Note")
        case .analogClock: return Text("Analog Clock")
        case .bluetoothWifi: return Text(verbatim: "Bluetooth & Wi-Fi")
        case .remindersAndTasks: return Text(verbatim: "Reminders & Tasks")
        case .systemAndBattery: return Text(verbatim: "System & Battery")
        case .timeAndAlarms: return Text(verbatim: "Time & Alarms")
        case .captureAndScreenshot: return Text(verbatim: "Capture & Screenshot")
        case .newNote: return Text("New Note")
        case .settings: return Text("KatiKati Settings")
        case .status(.wifi): return Text(verbatim: "Wi-Fi")
        case .status(.battery): return Text("Battery")
        case .status(.volume): return Text("Volume")
        case .widget(.weather): return Text("Weather")
        case .widget(.nowPlaying): return Text("Now Playing")
        case .widget(.bluetooth): return Text("Bluetooth")
        case .widget(.systemMonitor): return Text("System")
        case .widget(.aiUsage): return Text("AI Usage")
        case .productivity(.reminders): return Text("Reminders")
        case .productivity(.alarms): return Text("Alarms")
        case .productivity(.time): return Text("Time")
        case .productivity(.tasks): return Text("Tasks")
        case .productivity(.clipboard): return Text("Clipboard")
        case .productivity(.capture): return Text("Capture")
        case .productivity(.screenshot): return Text("Copy Screenshot")
        case .productivity(.windows): return Text("Windows")
        case .productivity(.screenTime): return Text("Screen Time")
        }
    }
}

// MARK: - Side Deck notification inbox (SD-2)

/// The notification inbox, moved out of the notch and into the Left Edge Bar's Side Deck. The bell tab
/// draws the persistent history Notification Center has shown (`NotificationMirrorService`) as a vertical
/// list you can filter, open, mark read and dismiss. The notch keeps only transient event pills and never
/// draws an inbox inside itself again.
/// OW-3: the persistent scratch note. Typing goes through `ScratchpadStore`, which debounces the atomic file
/// write; the badge is the pure count, and Copy All / Clear are the whole feature.
struct ScratchpadPane: View {
    @ObservedObject private var store = ScratchpadStore.shared
    @State private var copied = false

    @Environment(\.sideDeckStyle) private var deckStyle
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide

    var body: some View {
        if deckStyle == .graphite {
            SideDeckPageSkeleton(wide: graphiteWide, workspaceMinHeight: 270, hero: {
                SideDeckGraphiteHero(tab: .scratchpad, value: Text(verbatim: store.document.wordCount.formatted() + "w"), detail: Text(verbatim: String(store.document.text.prefix(120))))
            }, strip: {
                SideDeckPageStrip {
                    SideDeckStripCell(label: Text("Scratchpad"), value: Text(verbatim: store.document.characterCount.formatted() + "c"), showsRule: false)
                }
            }, main: {
                legacyBody.sideDeckGraphiteWorkspace()
            }, cards: [AnyView(SideDeckGraphiteMetric(label: Text("Scratchpad"), value: Text(verbatim: store.document.characterCount.formatted() + "c")))])
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: "\(store.document.wordCount)w · \(store.document.characterCount)c")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(store.copyAll(), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Group {
                        if copied {
                            Text("Copied")
                        } else {
                            Text("Copy All")
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .disabled(store.document.isEmpty)
                Button {
                    store.clear()
                } label: {
                    Text("Clear").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .disabled(store.document.isEmpty)
            }
            TextEditor(text: Binding(get: { store.document.text }, set: { store.update($0) }))
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .padding(12)
    }
}

/// SD-3a: the one card surface every SideDeck page draws — 18 pt continuous radius on the deck's own glass
/// (`EdgeGlassSurface`: system glass on macOS 26, frosted below it, solid under Reduce Transparency, hairline
/// rim and one soft shadow). The notch's `.notchCard()` is deliberately not reused: its 0.10 white reads as the
/// notch's palette and leaves deck text sitting on a surface that belongs to another panel.
struct SideDeckCardSurface: ViewModifier {
    var radius: CGFloat = 18
    /// SV-5: the page's accent, published once by the shell. Nil in classic, which keeps the untinted glass.
    @Environment(\.sideDeckPageTint) private var pageTint
    /// GR-1: graphite draws cards as its own layered charcoal, so every page gets the studio surface without a
    /// single call site changing — all 34 `sideDeckCard()` sites land here.
    @Environment(\.sideDeckStyle) private var preset

    @ViewBuilder func body(content: Content) -> some View {
        if preset == .graphite {
            let shape = RoundedRectangle(cornerRadius: SideDeckGraphite.radius, style: .continuous)
            content
                .background(
                    shape.fill(LinearGradient(colors: [SideDeckGraphite.color(SideDeckGraphite.cardTop),
                                                       SideDeckGraphite.color(SideDeckGraphite.cardBottom)],
                                              startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.14),
                                                Color.white.opacity(SideDeckGraphite.stroke)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
                )
        } else {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content.background(EdgeGlassSurface(shape: shape, tint: pageTint?.color))
        }
    }
}

extension View {
    func sideDeckCard(radius: CGFloat = 18) -> some View { modifier(SideDeckCardSurface(radius: radius)) }
}

struct SideDeckStorageView: View {
    @Environment(\.sideDeckStyle) private var stylePreset
    private var graphite: Bool { stylePreset == .graphite }
    let columnCount: Int
    @ObservedObject private var scanner = StorageScanService.shared
    @State private var scanOwner = UUID()
    @State private var cacheScan: Task<Void, Never>?
    @State private var volumes: [DriveVolume] = []
    @ObservedObject private var cleaner = CleanerService.shared
    /// SD-3b: the notch Storage page's "Scan App Leftovers" result, kept alive here now that the page is gone.
    @State private var leftoverCandidates: [CleanupCandidate] = []
    /// SD-3d: the developer-cache catalogue as measured on this machine, cheapest-to-reclaim totals included.
    @State private var devCaches: [DevCacheReading] = []

    var body: some View {
        Group {
            if graphite {
        // GR-2: the reference skeleton — the disk's own reading as the hero, the mounted volumes as the
        // page's strip, and the rankings that can be acted on as the stat column.
        SideDeckPageSkeleton(
            wide: columnCount > 1,
            hero: { capacity },
            strip: { volumeStrip },
            main: {
                VStack(alignment: .leading, spacing: 12) {
                    mountedVolumes
                    devCacheSection
                }
            },
            cards: [
                AnyView(graphiteItemColumn(title: Text("Large Files"), items: scanner.files)),
                AnyView(graphiteItemColumn(title: Text("Developer & Cache"), items: scanner.dev)),
                AnyView(actionsCard)
            ]
        )
            } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                legacyCapacity
                mountedVolumes
                devCacheSection
                let columns = columnCount > 1 ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                columns {
                    itemColumn(title: "Large Files", items: scanner.files)
                    itemColumn(title: String(localized: "Developer & Cache"), items: scanner.dev)
                }
                actions
            }
            .padding(12)
        }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button(String(localized: "Scan")) {
                    scanner.scan(owner: scanOwner)
                    measureDevCaches()
                    volumes = DriveInventory.volumes()
                }
                .disabled(scanner.state == .scanning || cacheScan != nil)
                .accessibilityIdentifier("SideDeckScanStorage")
                Spacer()
            }.padding(.horizontal, 12)
        }
        .onAppear { volumes = DriveInventory.volumes() }
        .onDisappear {
            scanner.cancel(owner: scanOwner)
            cacheScan?.cancel()
            cacheScan = nil
        }
    }

    /// GR-2: the page's strip. Storage has no hourly series, so the strip carries its nearest equivalent —
    /// one cell per mounted volume, named with the capacity it reports.
    @ViewBuilder private var volumeStrip: some View {
        SideDeckPageStrip {
            if volumes.isEmpty {
                SideDeckStripCell(label: Text("Drives"), value: Text(verbatim: volumes.count.formatted()), showsRule: false)
            }
                ForEach(Array(volumes.enumerated()), id: \.element.id) { index, volume in
                    SideDeckStripCell(
                        label: Text(verbatim: volume.name.uppercased()),
                        value: Text(verbatim: volume.capacityText),
                        showsRule: index > 0
                    )
                }
        }
    }

    /// GR-2: the four cleanup actions, in the stat column rather than as a loose footer row at the bottom of
    /// a scrolled page (where they were the last thing and the least reachable).
    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SideDeckCardHeader(Text("Actions"), symbol: "wand.and.stars")
            actionRow(Text("Review Caches"), symbol: "sparkles") { reviewCachesTapped() }
            actionRow(cleaner.isScanningLeftovers ? Text("Scanning…") : Text("Scan App Leftovers"),
                      symbol: "app.badge") { scanLeftovers() }
                .disabled(cleaner.isScanningLeftovers)
            if !scanner.hasFullDiskAccess {
                actionRow(Text("Allow Full Disk Access"), symbol: "lock.open") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .help(Text("Allow Full Disk Access for the Whole Disk"))
            }
        }
        .padding(SideDeckGraphite.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// GR-3: one action row of the Storage stat card — full-width so it fits the narrow column.
    private func actionRow(_ title: Text, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                title.lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// GR-3: the stat-column version of a Storage list. The skeleton draws the card, so this body only
    /// supplies the shared header and the rows; the legacy path keeps `itemColumn` with its own card.
    private func graphiteItemColumn(title: Text, items: [StorageItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SideDeckCardHeader(title, symbol: "internaldrive")
            if items.isEmpty {
                if scanner.state == .scanning {
                    Text("Scanning…")
                } else {
                    Text("Nothing Large Found")
                }
            }
            ForEach(items.prefix(5)) { item in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    HStack {
                        Text(verbatim: item.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.system(size: 10))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .contextMenu { rowMenu(for: item) }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(SideDeckGraphite.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var capacity: some View {
        let disk = SystemMonitorSampler.disk()
        let used = Double(disk.total > disk.free ? disk.total - disk.free : 0)
        let fraction = disk.total == 0 ? 0 : used / Double(disk.total)
        // The large-file and developer-folder lists are rankings and can cover the same bytes as this catalogue.
        let reclaimable = DevCacheCatalog.reclaimableBytes(devCaches)
        let reclaimableFraction = disk.total == 0 ? 0
            : min(fraction, Double(reclaimable) / Double(disk.total))
        return VStack(alignment: .leading, spacing: 6) {
            // GR-2: the hero states the page's primary reading (used) at hero size, with what is free
            // beside it, instead of a 13 pt label and a hairline number in the corner.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Used")
                        .font(SideDeckGraphite.eyebrowFont)
                        .textCase(.uppercase).kerning(0.6)
                        .foregroundStyle(.secondary)
                    Text(verbatim: SystemMonitorFormat.bytes(used))
                        .font(SideDeckGraphite.heroFont(wide: columnCount > 1))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Available")
                        .font(SideDeckGraphite.eyebrowFont)
                        .textCase(.uppercase).kerning(0.6)
                        .foregroundStyle(.secondary)
                    Text(verbatim: SystemMonitorFormat.bytes(Double(disk.free)))
                        .font(SideDeckGraphite.valueFont)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 6)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(Color.accentColor)
                        .frame(width: geo.size.width * fraction)
                    // SD-3d: the slice of that bar this card can reclaim in one click, so the gauge answers
                    // "how much can I get back" and not just "how full am I".
                    if reclaimableFraction > 0 {
                        Capsule().fill(Color.orange)
                            .frame(width: geo.size.width * reclaimableFraction)
                    }
                }
            }
            .frame(height: columnCount > 1 ? 12 : 8)
            HStack(spacing: 4) {
                Image(systemName: "hammer").font(.system(size: 8)).foregroundStyle(.orange)
                Text(verbatim: ByteCountFormatter.string(fromByteCount: reclaimable, countStyle: .file))
                    .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                Text("Reclaimable").font(.system(size: 9)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(SideDeckWidgetSize.full.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sideDeckCard(radius: SideDeckWidgetSize.full.radius)
    }

    private var legacyCapacity: some View {
        let disk = SystemMonitorSampler.disk()
        let used = Double(disk.total > disk.free ? disk.total - disk.free : 0)
        let fraction = disk.total == 0 ? 0 : used / Double(disk.total)
        // The large-file and developer-folder lists are rankings and can cover the same bytes as this catalogue.
        let reclaimable = DevCacheCatalog.reclaimableBytes(devCaches)
        let reclaimableFraction = disk.total == 0 ? 0
            : min(fraction, Double(reclaimable) / Double(disk.total))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Storage").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text("Used")
                    .font(.caption2).foregroundStyle(.secondary)
                Text(verbatim: SystemMonitorFormat.bytes(used))
                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(Color.accentColor)
                        .frame(width: geo.size.width * fraction)
                    // SD-3d: the slice of that bar this card can reclaim in one click, so the gauge answers
                    // "how much can I get back" and not just "how full am I".
                    if reclaimableFraction > 0 {
                        Capsule().fill(Color.orange)
                            .frame(width: geo.size.width * reclaimableFraction)
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 4) {
                Image(systemName: "hammer").font(.system(size: 8)).foregroundStyle(.orange)
                Text(verbatim: ByteCountFormatter.string(fromByteCount: reclaimable, countStyle: .file))
                    .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                Text("Reclaimable").font(.system(size: 9)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("Available").font(.caption2).foregroundStyle(.secondary)
                Text(verbatim: SystemMonitorFormat.bytes(Double(disk.free)))
                    .font(.caption2.monospacedDigit())
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(SideDeckWidgetSize.full.padding)
        .sideDeckCard(radius: SideDeckWidgetSize.full.radius)
    }

    /// SD-3d: the ClearDisk-style catalogue. Each row is one known cache root with what it weighs and how
    /// risky it is to reclaim; the levels are the already-localized Low / Medium / High, and only Low and
    /// Medium are swept by the one-click reclaim, so an archive or a container image always needs its own
    /// confirmation.
    private var devCacheSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Developer").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                if !devCaches.isEmpty {
                    Button("Move to Trash") { reclaimDevCaches() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 9))
                }
            }
            if devCaches.isEmpty {
                Text("Nothing Large Found").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            ForEach(DevCacheCatalog.ordered(devCaches)) { reading in
                HStack(spacing: 5) {
                    Image(systemName: reading.target.symbol)
                        .font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 12)
                    Text(verbatim: reading.target.title).lineLimit(1)
                    Text(verbatim: reading.target.risk.localizedTitle)
                        .font(.system(size: 8, weight: .semibold))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(riskTint(reading.target.risk).opacity(0.18)))
                        .foregroundStyle(riskTint(reading.target.risk))
                    Spacer(minLength: 4)
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: reading.bytes, countStyle: .file))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.system(size: 9))
                .help(Text(verbatim: reading.paths.joined(separator: "\n")))
                .contextMenu {
                    Button(String(localized: "Reveal")) {
                        NSWorkspace.shared.activateFileViewerSelecting(reading.paths.map { URL(fileURLWithPath: $0) })
                    }
                    Button(String(localized: "Move to Trash"), role: .destructive) {
                        let homeRoot = [URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)]
                        for path in reading.paths {
                            let url = URL(fileURLWithPath: path)
                            guard AppRemovalPlanner.isWithinAllowedBoundary(url, allowedRoots: homeRoot) else { continue }
                            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                        }
                        measureDevCaches()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
    }

    private func riskTint(_ risk: DevCacheTarget.Risk) -> Color {
        switch risk {
        case .low: return .green
        case .medium: return .orange
        case .high: return .red
        }
    }

    /// Only Scan and explicit cleanup actions request a measurement.
    private func measureDevCaches() {
        cacheScan?.cancel()
        let home = NSHomeDirectory()
        cacheScan = Task.detached(priority: .utility) {
            let readings = DevCacheCatalog.snapshot(
                home: home,
                isDirectory: { path in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                        && isDirectory.boolValue
                },
                size: { Task.isCancelled ? 0 : StorageScanService.size(of: $0) },
                children: { path in
                    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
                        .filter { !$0.hasPrefix(".") }
                        .map { path + "/" + $0 }
                }
            )
            await MainActor.run {
                guard !Task.isCancelled else { return }
                devCaches = readings
                // The page that measured is the only writer; the dashboard reads this instead of scanning.
                DevCacheSnapshotStore.save(readings)
                cacheScan = nil
            }
        }
    }

    private func reclaimDevCaches() {
        let sweep = DevCacheCatalog.ordered(devCaches).filter { $0.target.risk.isReclaimableInOneClick }
        guard !sweep.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Move to Trash?")
        alert.informativeText = String(format: String(localized: "%d items, %@."), sweep.reduce(0) { $0 + $1.paths.count },
                                       ByteCountFormatter.string(fromByteCount: DevCacheCatalog.reclaimableBytes(devCaches),
                                                                 countStyle: .file))
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let homeRoot = [URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)]
        for path in sweep.flatMap(\.paths) {
            let url = URL(fileURLWithPath: path)
            guard AppRemovalPlanner.isWithinAllowedBoundary(url, allowedRoots: homeRoot) else { continue }
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        measureDevCaches()
    }

    @ViewBuilder private var mountedVolumes: some View {
        if !volumes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Drives").font(.caption.weight(.semibold))
                ForEach(volumes) { volume in
                    HStack {
                        Image(systemName: "internaldrive")
                        Text(verbatim: volume.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: volume.capacityText).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption2)
                }
            }
            .padding(SideDeckWidgetSize.medium.padding)
            .sideDeckCard(radius: SideDeckWidgetSize.medium.radius)
        }
    }

    private func itemColumn(title: String, items: [StorageItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold))
            // The notch page's two empty states, carried over so a finished scan that found nothing says so
            // instead of leaving a blank column. Both strings were already catalogued.
            if items.isEmpty {
                if scanner.state == .scanning {
                    Text("Scanning…").font(.system(size: 9)).foregroundStyle(.secondary)
                } else {
                    Text("Nothing Large Found").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            ForEach(items.prefix(5)) { item in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    HStack {
                        Text(verbatim: item.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.system(size: 9))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .contextMenu { rowMenu(for: item) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SideDeckWidgetSize.compact.padding)
        .sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
    }

    /// SD-3b: the row menu the notch's Storage page carried — reveal, copy the path, or move the item to the
    /// Trash (never an unlink, so every mistake is recoverable from the Trash).
    @ViewBuilder
    private func rowMenu(for item: StorageItem) -> some View {
        Button(String(localized: "Reveal")) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
        }
        Button(String(localized: "Copy Path")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.path, forType: .string)
        }
        Button(String(localized: "Move to Trash"), role: .destructive) {
            let allowed = [URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)]
            let url = URL(fileURLWithPath: item.path)
            guard AppRemovalPlanner.isWithinAllowedBoundary(url, allowedRoots: allowed) else { return }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                let alert = NSAlert()
                alert.messageText = String(localized: "Move to Trash is unavailable on this volume.")
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: String(localized: "OK"))
                alert.runModal()
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button("Review Caches") { reviewCachesTapped() }.buttonStyle(.borderless)
            Button {
                scanLeftovers()
            } label: {
                cleaner.isScanningLeftovers ? Text("Scanning…") : Text("Scan App Leftovers")
            }
            .buttonStyle(.borderless)
            .disabled(cleaner.isScanningLeftovers)
            Spacer(minLength: 0)
            if !scanner.hasFullDiskAccess {
                Button("Allow Full Disk Access") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderless)
                .help(Text("Allow Full Disk Access for the Whole Disk"))
            }
        }
        .font(.system(size: 10, weight: .semibold))
    }

    /// SD-3b: ported from the notch Storage page, which owned the only confirmation that told the owner how
    /// many cache folders it found, how much they weigh, and what actually happened afterwards.
    private func reviewCachesTapped() {
        cleaner.scan {
            let candidates = cleaner.candidates
            guard !candidates.isEmpty else {
                let empty = NSAlert()
                empty.messageText = String(localized: "Nothing to Clean")
                empty.informativeText = String(localized: "No cache folder older than a week and larger than 50 MB was found.")
                NSApp.activate(ignoringOtherApps: true)
                empty.runModal()
                return
            }
            let total = ByteCountFormatter.string(fromByteCount: CleanupPlan.totalBytes(candidates), countStyle: .file)
            let preview = candidates.prefix(8).map { candidate in
                "• \(candidate.name) — \(ByteCountFormatter.string(fromByteCount: candidate.bytes, countStyle: .file))"
            }.joined(separator: "\n")
            let alert = NSAlert()
            alert.messageText = String(localized: "Move Caches to the Trash?")
            alert.informativeText = String(format: String(localized: "%d items, %@. They are moved to the Trash, so you can put them back; apps rebuild them as needed.\n\n%@"),
                                           candidates.count, total, preview)
            alert.alertStyle = .warning
            alert.addButton(withTitle: String(localized: "Move to Trash"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let outcome = cleaner.clean(candidates)
            let done = NSAlert()
            done.messageText = String(localized: "Caches Moved to the Trash")
            let moved = String(format: String(localized: "%d items, %@."), outcome.moved,
                               ByteCountFormatter.string(fromByteCount: outcome.bytes, countStyle: .file))
            let failed = outcome.failed > 0
                ? " " + String(format: String(localized: "%d could not be moved."), outcome.failed)
                : ""
            done.informativeText = moved + failed
            NSApp.activate(ignoringOtherApps: true)
            done.runModal()
        }
    }

    /// SD-3b: the notch page's app-leftover scan, same picker, same Trash-first confirmation.
    private func scanLeftovers() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Scan App Leftovers")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        cleaner.scanLeftovers(forAppAt: appURL) {
            leftoverCandidates = cleaner.leftoverCandidates
            showLeftoverReview()
        }
    }

    private func showLeftoverReview() {
        guard !leftoverCandidates.isEmpty else {
            let alert = NSAlert()
            alert.messageText = String(localized: "No Apps Found")
            alert.informativeText = String(localized: "Nothing to Clean")
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        let preview = leftoverCandidates.prefix(8).map {
            "• \($0.name) — \(ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file))"
        }.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = String(localized: "Move to Trash?")
        alert.informativeText = String(format: String(localized: "Scanned %d potential leftover locations in ~/Library.\n\n%@"),
                                       leftoverCandidates.count, preview)
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let outcome = cleaner.clean(leftoverCandidates)
        let done = NSAlert()
        done.messageText = String(localized: "Move to Trash")
        done.informativeText = "\(outcome.moved) moved, \(outcome.failed) failed."
        done.addButton(withTitle: String(localized: "OK"))
        done.runModal()
    }
}

struct SideDeckWeatherView: View {
    @Environment(\.sideDeckStyle) private var stylePreset
    private var graphite: Bool { stylePreset == .graphite }
    /// GR-2: the panel's column count, so the page can lay out the reference skeleton and the grids keep
    /// agreeing with the shell.
    var columnCount: Int = 1
    @ObservedObject private var service = WeatherService.shared
    @AppStorage(WeatherUnits.temperatureKey) private var tempUnit: TemperatureUnit = .celsius
    @AppStorage(WeatherUnits.windKey) private var windUnit: WindSpeedUnit = .kmh
    @AppStorage(WeatherService.refreshIntervalKey) private var refreshMinutes: Int = 30
    @AppStorage(WeatherHeroStyle.storageKey) private var heroStyle: WeatherHeroStyle = SideDeckWeatherStyle.defaultHero
    /// SV-6: the layout preset the standalone weather surface uses, honoured here too. `fullScreen` is the
    /// scenery hero, `glance` the sky hero without the landscape, `classic` the flat accent card.
    @AppStorage(WeatherLayoutPreset.storageKey) private var heroLayout: WeatherLayoutPreset = SideDeckWeatherStyle.defaultLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// SV-6: the deck is only ever on screen while it is presented, so scenery animates exactly while visible.
    @State private var isVisible = false
    @State private var showingCitySearch = false
    @State private var cityQuery = ""
    @State private var cityResults: [SavedCity] = []
    @State private var isSearchingCities = false

    /// SD-2 / Release 1: adaptive glass Weather page modeled on the Weather dashboard's depth and hierarchy.
    var body: some View {
        let state = service.currentState
        let c = WeatherModernSpec.accent(condition: state.conditionFamily, isNight: state.isNight)
        let accent = Color(red: c.r, green: c.g, blue: c.b)

        Group {
            if graphite {
        // GR-2: the reference skeleton — the sky as the hero, the page's own hourly series as the thin
        // strip beneath it, and the forecast plus the source controls as the stat column.
        SideDeckPageSkeleton(
            wide: columnCount > 1,
            featuredHero: true,
            hero: {
                VStack(alignment: .leading, spacing: 12) {
                    heroCard(state: state, accent: accent)
                    if showingCitySearch { citySearchCard }
                }
            },
            strip: {
                if let detail = state.detail {
                    hourlyStrip(detail.hourly, accent: accent)
                } else {
                    SideDeckPageStrip { SideDeckStripCell(label: Text("Hourly"), value: Text("Weather data unavailable"), showsRule: false) }
                }
            },
            main: {
                Group {
                    if let detail = state.detail { dailyCard(detail.daily, accent: accent) }
                    else { emptyCard(state: state) }
                }
            },
            cards: [
                AnyView(weatherConditions(state, accent: accent)),
                AnyView(VStack(alignment: .leading, spacing: 10) {
                    SideDeckCardHeader(Text("Weather"), symbol: "slider.horizontal.3")
                    controlsContent
                }.padding(SideDeckGraphite.cardPadding))
            ]
        )
        .accessibilityElement(children: .contain)
            } else {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                heroCard(state: state, accent: accent)
                if showingCitySearch { citySearchCard }
                if let detail = state.detail {
                    hourlyCard(detail.hourly, accent: accent)
                    dailyCard(detail.daily, accent: accent)
                } else {
                    emptyCard(state: state)
                }
                controlsCard
            }
            .padding(12)
        }
            }
        }
        .onAppear {
            isVisible = true
            Task { await service.refresh() }
        }
        .onDisappear { isVisible = false }
        .onChange(of: refreshMinutes) { _ in service.syncRefreshInterval() }
        .accessibilityIdentifier("SideDeckWeatherPage")
    }

    private func weatherConditions(_ state: WeatherState, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SideDeckCardHeader(Text("Weather"), symbol: SideDeckTab.weather.symbol)
            if let detail = state.detail {
                Label(WeatherUnits.wind(detail.windSpeed, windUnit) + " " + WeatherUnits.compass(detail.windDirection),
                      systemImage: "wind")
                    .foregroundStyle(.secondary)
            } else {
                Text("Weather data unavailable").foregroundStyle(.secondary)
            }
        }
        .padding(SideDeckGraphite.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heroCard(state: WeatherState, accent: Color) -> some View {
        let today = state.detail?.daily.first
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 7, height: 7)
                        Menu {
                            Button { service.select(.current) } label: {
                                Label("Current Location", systemImage: "location.fill")
                            }
                            if !service.savedCities.cities.isEmpty {
                                Divider()
                                ForEach(service.savedCities.cities) { city in
                                    Button { service.select(.city(city.id)) } label: {
                                        Text(verbatim: city.subtitle.isEmpty ? city.name : "\(city.name), \(city.subtitle)")
                                    }
                                }
                            }
                            Divider()
                            Button { showingCitySearch.toggle() } label: {
                                Label("Add City…", systemImage: "magnifyingglass")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: state.hasData ? state.cityName : String(localized: "Select Location"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .menuStyle(.borderlessButton)
                    }
                    Text(verbatim: state.hasData ? state.conditionText : String(localized: "No weather data yet"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if let lat = state.latitude, let lon = state.longitude {
                        Text(verbatim: String(format: "%.2f°, %.2f°", lat, lon))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
                if state.hasData {
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: WeatherUnits.degrees(state.temperatureCelsius, tempUnit))
                                .font(.system(size: graphite ? (columnCount > 1 ? 72 : 46) : 36, weight: .light, design: .rounded))
                                .monospacedDigit()
                            Image(systemName: state.glyphName)
                                .font(.system(size: 22))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .trailing, spacing: 2) {
                            if let today {
                                Text(verbatim: "H:\(WeatherUnits.degrees(today.high, tempUnit)) L:\(WeatherUnits.degrees(today.low, tempUnit))")
                            }
                            if let detail = state.detail {
                                Text(verbatim: "\(WeatherUnits.wind(detail.windSpeed, windUnit)) \(WeatherUnits.compass(detail.windDirection))")
                            }
                        }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            if graphite, let detail = state.detail, detail.hourly.count >= 2 {
                Spacer(minLength: 6)
                SideDeckWeatherCurve(temperatures: detail.hourly.prefix(8).map(\.temperature), accent: accent)
                    .frame(height: columnCount > 1 ? 56 : 24)
            }
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: graphite ? .infinity : nil, alignment: .leading)
        .background {
            // SV-6: Scene is the sky wash; the Glance layout adds the flat-vector landscape behind it, and only
            // while the page is on screen. Classic is the plain accent card.
            if heroStyle == .scene, state.hasData {
                if heroLayout == .fullScreen {
                    ZStack {
                        WeatherArt.gradient(condition: state.conditionFamily, isNight: state.isNight)
                            .opacity(0.34)
                        WeatherScenery(condition: state.conditionFamily, isNight: state.isNight,
                                       animate: isVisible && !reduceMotion)
                            .opacity(0.55)
                    }
                } else {
                    WeatherArt.gradient(condition: state.conditionFamily, isNight: state.isNight).opacity(0.32)
                }
            } else {
                LinearGradient(colors: [accent.opacity(0.14), accent.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.sideDeckCard()
    }

    private var citySearchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Search city…", text: $cityQuery).textFieldStyle(.plain).font(.system(size: 12))
                    .onSubmit { runCitySearch() }
                if isSearchingCities { ProgressView().controlSize(.small) }
                else { Button("Search") { runCitySearch() }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)) }
                Button { showingCitySearch = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain)
            }
            ForEach(cityResults.prefix(5)) { city in
                Button {
                    _ = service.addCity(city); service.select(.city(city.id))
                    showingCitySearch = false; cityQuery = ""; cityResults = []
                } label: {
                    HStack {
                        Text(verbatim: city.subtitle.isEmpty ? city.name : "\(city.name), \(city.subtitle)").font(.system(size: 11.5))
                        Spacer(minLength: 0)
                        Text(verbatim: String(format: "%.1f, %.1f", city.latitude, city.longitude))
                            .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                    }.padding(.vertical, 3)
                }.buttonStyle(.plain)
            }
        }
        .padding(12)
        .sideDeckCard()
    }

    private func runCitySearch() {
        let q = cityQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingCities = true
        Task {
            let results = await service.searchCities(q)
            cityResults = results
            isSearchingCities = false
        }
    }

    /// GR-2: the page's strip is the hourly series itself — one hairline-separated cell per hour, with the
    /// hour's glyph over its reading, instead of a second full card under the hero.
    @ViewBuilder private func hourlyStrip(_ hours: [WeatherHourPoint], accent: Color) -> some View {
        let slice = Array(hours.prefix(8))
        if slice.count >= 2 {
            SideDeckPageStrip {
                ForEach(Array(slice.enumerated()), id: \.element.id) { index, hour in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if index > 0 {
                                Rectangle().fill(Color.primary.opacity(0.08))
                                    .frame(width: 1, height: 20).padding(.trailing, 3)
                            }
                            Text(index == 0 ? String(localized: "Now") : hour.hourLabel)
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: WeatherResponseParsing.mapWeatherCode(code: hour.code).symbol)
                                .font(.system(size: 10))
                                .foregroundStyle(index == 0 ? accent : .secondary)
                            Text(verbatim: WeatherUnits.degrees(hour.temperature, tempUnit))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            if hour.precipProbability >= 10 {
                                Text(verbatim: "\(Int(hour.precipProbability.rounded()))%")
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.cyan)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func hourlyCard(_ hours: [WeatherHourPoint], accent: Color) -> some View {
        let slice = Array(hours.prefix(8))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Hourly").font(.system(size: 10, weight: .heavy, design: .monospaced)).foregroundStyle(.secondary)
            if slice.count >= 2 && heroLayout != .classic {
                let temps = slice.map(\.temperature)
                let lo = temps.min() ?? 0, hi = max((temps.max() ?? 1), lo + 1)
                GeometryReader { geo in
                    Path { p in
                        for (i, t) in temps.enumerated() {
                            let x = geo.size.width * (CGFloat(i) + 0.5) / CGFloat(slice.count)
                            let y = geo.size.height * (1 - CGFloat((t - lo) / (hi - lo)))
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }.frame(height: 18)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 6)], spacing: 8) {
                ForEach(Array(slice.enumerated()), id: \.element.id) { index, hour in
                    VStack(spacing: 4) {
                        Text(index == 0 ? String(localized: "Now") : hour.hourLabel)
                            .font(.system(size: 9, weight: index == 0 ? .semibold : .regular, design: .monospaced))
                        Image(systemName: WeatherResponseParsing.mapWeatherCode(code: hour.code).symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(index == 0 ? accent : .secondary)
                        Text(verbatim: WeatherUnits.degrees(hour.temperature, tempUnit))
                            .font(.system(size: 10, weight: .medium)).monospacedDigit()
                        if hour.precipProbability >= 10 {
                            Text(verbatim: "\(Int(hour.precipProbability.rounded()))%")
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.cyan)
                        }
                    }
                    .foregroundStyle(index == 0 ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(12)
        .sideDeckCard()
    }

    private func dailyCard(_ days: [WeatherDayPoint], accent: Color) -> some View {
        let weekLow = days.prefix(7).map(\.low).min() ?? 0
        let weekHigh = days.prefix(7).map(\.high).max() ?? 1
        let span = max(1, weekHigh - weekLow)

        return VStack(alignment: .leading, spacing: 6) {
            Text("Forecast").font(.system(size: 10, weight: .heavy, design: .monospaced)).foregroundStyle(.secondary)
            ForEach(Array(days.prefix(7))) { day in
                HStack(spacing: 8) {
                    Text(verbatim: day.id == days.first?.id ? String(localized: "Today") : DailyTile.weekday(day.date))
                        .frame(width: 44, alignment: .leading)
                    Image(systemName: WeatherResponseParsing.mapWeatherCode(code: day.code).symbol)
                        .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 18)
                    Text(verbatim: WeatherUnits.degrees(day.low, tempUnit)).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    GeometryReader { geo in
                        let startFrac = max(0, min(1, (day.low - weekLow) / span))
                        let endFrac = max(startFrac, min(1, (day.high - weekLow) / span))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(accent.opacity(0.75))
                                .frame(width: max(6, geo.size.width * (endFrac - startFrac))).offset(x: geo.size.width * startFrac)
                        }
                    }.frame(height: 5)
                    Text(verbatim: WeatherUnits.degrees(day.high, tempUnit)).frame(width: 34, alignment: .trailing)
                }.font(.system(size: 10.5)).monospacedDigit()
            }
        }.padding(12).sideDeckCard()
    }

    private func emptyCard(state: WeatherState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Weather data unavailable").font(.system(size: 12, weight: .semibold))
            if service.needsLocation {
                Button("Use Current Location") { service.requestLocationAccess() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).sideDeckCard()
    }

    private var controlsCard: some View {
        controlsContent
            .padding(12)
            .sideDeckCard()
    }

    /// GR-3: the controls without their own surface — the Graphite stat column wraps them in the one
    /// shared card, so there is never a card inside a card.
    private var controlsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // SV-6: every weather style is reachable from the deck, not only from Settings › Widgets.
            HStack(spacing: 8) {
                Picker("Style", selection: $heroStyle) {
                    Text("Scene").tag(WeatherHeroStyle.scene)
                    Text("Classic").tag(WeatherHeroStyle.classic)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 118)
                Picker("Layout", selection: $heroLayout) {
                    Text("Glance").tag(WeatherLayoutPreset.fullScreen)
                    Text("Overview").tag(WeatherLayoutPreset.glance)
                    Text("Classic").tag(WeatherLayoutPreset.classic)
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    weatherUnits
                    weatherRefresh
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) {
                    weatherUnits
                    weatherRefresh
                }
            }
            HStack(spacing: 6) {
                Text(verbatim: "Open-Meteo · \(locationStatusLabel)")
                    .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    if service.locationStatus == .notDetermined { service.requestLocationAccess() }
                    else { showingCitySearch.toggle() }
                } label: {
                    Text(verbatim: service.locationStatus == .notDetermined ? String(localized: "Allow Location") : String(localized: "Choose City"))
                }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold))
            }
        }
    }

    private var weatherUnits: some View {
        HStack(spacing: 8) {
            Picker("Temperature Unit", selection: $tempUnit) {
                Text(verbatim: "°C").tag(TemperatureUnit.celsius)
                Text(verbatim: "°F").tag(TemperatureUnit.fahrenheit)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 84)
            Picker("Wind", selection: $windUnit) {
                Text(verbatim: "km/h").tag(WindSpeedUnit.kmh)
                Text(verbatim: "mph").tag(WindSpeedUnit.mph)
                Text(verbatim: "m/s").tag(WindSpeedUnit.ms)
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
        }
    }

    private var weatherRefresh: some View {
        HStack(spacing: 8) {
            Picker("Refresh", selection: $refreshMinutes) {
                Text(verbatim: "15m").tag(15)
                Text(verbatim: "30m").tag(30)
                Text(verbatim: "60m").tag(60)
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            Button { Task { await service.refresh() } } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain).help(Text("Refresh"))
            .accessibilityLabel(Text("Refresh"))
        }
    }

    private var locationStatusLabel: String {
        switch service.locationStatus {
        case .authorizedAlways, .authorized: return String(localized: "Location On")
        case .denied, .restricted: return String(localized: "Location Off")
        case .notDetermined: return String(localized: "Location Needed")
        @unknown default: return String(localized: "Location")
        }
    }
}

struct SideDeckQuickAccessView: View {
    let onLauncher: () -> Void
    let onCommandBar: () -> Void
    var onCloseDeck: () -> Void = {}

    private enum Mode: String {
        case commandBar
        case launcher
    }

    @AppStorage("com.katikati.sideDeck.quickAccessMode") private var modeRaw: String = Mode.commandBar.rawValue

    private var mode: Mode {
        Mode(rawValue: modeRaw) ?? .commandBar
    }

    private var modeBinding: Binding<Mode> {
        Binding(get: { mode }, set: { modeRaw = $0.rawValue })
    }

    @Environment(\.sideDeckStyle) private var deckStyle
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide
    @Environment(\.sideDeckPageTint) private var pageTint

    var body: some View {
        if deckStyle == .graphite {
            SideDeckPageSkeleton(wide: graphiteWide, workspaceMinHeight: 320, hero: {
                SideDeckGraphiteHero(tab: .quickAccess, value: mode == .commandBar ? Text("Command Bar") : Text("Launcher"))
            }, strip: {
                SideDeckPageStrip {
                    SideDeckStripCell(label: Text("Mode"), value: mode == .commandBar ? Text("Command Bar") : Text("Launcher"), showsRule: false)
                }
            }, main: {
                legacyBody.sideDeckGraphiteWorkspace()
            }, cards: [AnyView(quickButton(title: String(localized: "Command Bar"), symbol: "command", action: onCommandBar).frame(height: 72)), AnyView(quickButton(title: String(localized: "Launcher"), symbol: "square.grid.2x2", action: onLauncher).frame(height: 72))])
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Mode", selection: modeBinding) {
                    Text("Command Bar").tag(Mode.commandBar)
                    Text("Launcher").tag(Mode.launcher)
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Button {
                    if mode == .commandBar { onCommandBar() } else { onLauncher() }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(mode == .commandBar ? Text("Open Command Bar") : Text("Open Launcher"))
                .accessibilityLabel(mode == .commandBar ? Text("Open Command Bar") : Text("Open Launcher"))
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            embeddedContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { prepareCurrentMode() }
        .onChange(of: modeRaw) { _, _ in prepareCurrentMode() }
        .onDisappear { teardownAllEmbedded() }
    }

    @ViewBuilder
    private var embeddedContent: some View {
        if let app = AppDelegate.shared {
            if mode == .commandBar {
                app.commandBarPanel.makeEmbeddedView { onCloseDeck() }
            } else {
                app.launcherPanel.makeEmbeddedView { onCloseDeck() }
            }
        } else {
            fallbackButtons
        }
    }

    private var fallbackButtons: some View {
        VStack(spacing: 12) {
            Text("Quick Access").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 12) {
                quickButton(title: String(localized: "Launcher"), symbol: "square.grid.2x2", action: onLauncher)
                quickButton(title: String(localized: "Command Bar"), symbol: "command", action: onCommandBar)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func prepareCurrentMode() {
        guard let app = AppDelegate.shared else { return }
        if mode == .commandBar {
            app.launcherPanel.teardownEmbedded()
            app.commandBarPanel.prepareEmbedded()
        } else {
            app.commandBarPanel.teardownEmbedded()
            app.launcherPanel.prepareEmbedded()
        }
    }

    private func teardownAllEmbedded() {
        AppDelegate.shared?.commandBarPanel.teardownEmbedded()
        AppDelegate.shared?.launcherPanel.teardownEmbedded()
    }

    private func quickButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(deckStyle == .graphite ? (pageTint?.color ?? .primary) : .primary)
                Text(verbatim: title).font(.system(size: 11, weight: .semibold))
            }
            // SD-2: the Command Bar and Launcher entries fill the panel rather than sitting in two tiles.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // GR-3: in Graphite the skeleton card is the surface, so the button does not paint a second one.
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(deckStyle == .graphite ? Color.clear : Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }
}

struct SideDeckNotificationsView: View {
    @Environment(\.sideDeckStyle) private var stylePreset
    private var graphite: Bool { stylePreset == .graphite }
    /// GR-2: the panel's column count, so the page renders the reference skeleton at wide widths.
    var columnCount: Int = 1
    @ObservedObject var controller: WindowDrawerController
    @ObservedObject private var mirror = NotificationMirrorService.shared
    @AppStorage(NotificationHistoryStore.StorageKey.quietMode) private var quietMode = false
    @State private var collapsedApps: Set<String?> = []

    init(columnCount: Int = 1, controller: WindowDrawerController) {
        self.columnCount = columnCount
        self.controller = controller
    }

    private var entries: [NotificationHistoryEntry] { controller.visibleNotifications }

    var body: some View {
        Group {
            if graphite {
        // GR-2: the reference skeleton — the inbox's own reading as the hero, the All/Unread strip, the
        // grouped list as the main area, and the per-app tally plus the bulk actions as the stat column.
        SideDeckPageSkeleton(
            wide: columnCount > 1,
            hero: { summaryHero },
            strip: { notificationStrip },
            main: {
                // GR-3: the grouped rows are cards already, so only the empty states sit on one workspace card.
                if entries.isEmpty { content.sideDeckGraphiteWorkspace() } else { rows }
            },
            cards: [
                AnyView(appTallyCard.padding(SideDeckGraphite.cardPadding)),
                AnyView(filterStrip.padding(SideDeckGraphite.cardPadding))
            ]
        )
            } else {
        VStack(alignment: .leading, spacing: 8) {
            filterStrip
            if !quietMode, let live = mirror.live { liveCard(live) }
            content
        }
        .padding(12)
            }
        }
        .onAppear {
            mirror.startBanners()
            mirror.loadHistory()
        }
        .onDisappear { mirror.stopBanners() }
        .onChange(of: controller.selectedNotification?.id) {
            if let selected = controller.selectedNotification { collapsedApps.remove(selected.appBundleId) }
        }
    }

    /// GR-2: the page's hero — the unread count at hero size, the newest entry as the reading beside it, so
    /// the inbox states its own size before the list starts.
    private var summaryHero: some View {
        let unread = NotificationDigest.unreadCount(entries)
        let latest = entries.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unread")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(unread)")
                        .font(SideDeckGraphite.heroFont(wide: columnCount > 1))
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("All")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(entries.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 2)
            if let live = mirror.live, !quietMode {
                liveCard(live)
            } else if let latest {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: latest.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                    Text(verbatim: latest.timestamp.formatted(.relative(presentation: .named)))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No Notifications Yet")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    private var notificationStrip: some View {
        let recent = Array(entries.prefix(columnCount > 1 ? 4 : 2))
        return SideDeckPageStrip {
            if recent.isEmpty {
                SideDeckStripCell(label: Text("History"), value: Text("No Notifications Yet"), showsRule: false)
            }
            ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                SideDeckStripCell(label: Text(entry.timestamp, format: .dateTime.hour().minute()),
                                  value: Text(verbatim: entry.title), showsRule: index > 0)
            }
        }
    }

    /// GR-2: the stat column's first card — the same grouping the list uses, read as a tally.
    private var appTallyCard: some View {
        let groups = NotificationDigest.groups(entries)
        return VStack(alignment: .leading, spacing: 8) {
            SideDeckCardHeader(Text("Notifications"), symbol: SideDeckTab.notifications.symbol)
            if groups.isEmpty {
                Text("No Notifications Yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            ForEach(groups.prefix(6)) { group in
                HStack(spacing: 6) {
                    Image(nsImage: NotificationAppIcon.icon(for: group.bundleID))
                        .resizable().frame(width: 14, height: 14)
                    Text(verbatim: NotificationAppIcon.name(for: group.bundleID))
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: "\(group.unreadCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(group.unreadCount > 0 ? Color.accentColor : Color.secondary)
                }
            }
        }
    }

    /// All / Unread plus the two bulk actions. The pills drive the same filter the deck's search bar feeds,
    /// so typing and the pill always agree on what the list shows.
    private var filterStrip: some View {
        HStack(spacing: 6) {
            filterPill(Text("All"), isOn: !controller.notificationsUnreadOnly) {
                controller.notificationsUnreadOnly = false
            }
            filterPill(Text("Unread"), isOn: controller.notificationsUnreadOnly) {
                controller.notificationsUnreadOnly = true
            }
            .accessibilityIdentifier(controller.notificationsUnreadOnly ? "SideDeckUnreadSelected" : "SideDeckUnreadFilter")
            Spacer(minLength: 0)
            Button { mirror.markAllRead() } label: {
                Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(mirror.historyStore.unreadCount == 0)
            .help(Text("Mark All Read"))
            Button { mirror.clearHistoryStore() } label: {
                Text("Clear").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(mirror.historyStore.entries.isEmpty)
            .help(Text("Clear Inbox"))
        }
    }

    private func filterPill(_ title: Text, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.secondary)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(isOn ? Color.accentColor : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The banner Notification Center is drawing right now. It carries no app name: the accessibility tree
    /// does not name the notifying app, and this view does not guess one.
    private func liveCard(_ notification: MirroredNotification) -> some View {
        let body = VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: notification.title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
            if let detail = notification.detail {
                Text(verbatim: detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 5)
        // GR-3: inside the hero card the live banner is a row, not a card inside a card.
        return Group {
            if graphite {
                body.background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06)))
            } else {
                body.sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
            }
        }
    }

    /// One door at a time: the grant that blocks the live banners comes before the one that blocks the
    /// history, and neither is ever asked for from code.
    @ViewBuilder
    private var content: some View {
        if !entries.isEmpty {
            rows
        } else if !controller.query.isEmpty || controller.notificationsUnreadOnly {
            message(Text("No matching notifications"))
        } else if !mirror.canReadBanners {
            door(Text("Accessibility Is Off"), pane: "Privacy_Accessibility")
        } else {
            switch mirror.historyState {
            case .noAccess:
                door(Text("Full Disk Access Is Off"), pane: "Privacy_AllFiles")
            case .unsupported:
                message(Text("Notification History Unavailable"))
            case .idle, .loading, .loaded:
                message(Text("No Notifications Yet"))
            }
        }
    }

    /// SD-7: grouped by app, newest group first, each group carrying its own unread count. Selection follows
    /// the entry's id, because a grouped list no longer has one flat row number per entry.
    private var rows: some View {
        SideDeckPageFlow {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(NotificationDigest.groups(entries)) { group in
                    DisclosureGroup(isExpanded: Binding(
                        get: { !collapsedApps.contains(group.bundleID) },
                        set: { if $0 { collapsedApps.remove(group.bundleID) } else { collapsedApps.insert(group.bundleID) } }
                    )) {
                        ForEach(group.entries) { entry in
                            card(entry, selected: controller.selectedNotification?.id == entry.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(nsImage: NotificationAppIcon.icon(for: group.bundleID))
                                .resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                            Text(verbatim: NotificationAppIcon.name(for: group.bundleID))
                                .font(.caption.weight(.semibold)).lineLimit(1)
                            if group.unreadCount > 0 {
                                Text(verbatim: "\(group.unreadCount)")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.22)))
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(SideDeckWidgetSize.compact.padding)
                    .sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func card(_ entry: NotificationHistoryEntry, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button { controller.openNotification(entry) } label: {
                HStack(alignment: .top, spacing: 6) {
                    Circle()
                        .fill(entry.isRead ? Color.clear : Color.accentColor)
                        .frame(width: 6, height: 6)
                        .padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.title)
                            .font(.system(size: 12, weight: entry.isRead ? .regular : .semibold))
                            .lineLimit(2)
                        if let body = entry.body {
                            Text(verbatim: body).font(.system(size: 11))
                                .foregroundStyle(.secondary).lineLimit(2)
                        }
                        Text(verbatim: entry.timestamp.formatted(.relative(presentation: .named)))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button { controller.dismissNotification(entry) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss"))
            .help(Text("Dismiss"))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(
            selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06)
        ))
        .contextMenu { Button("Dismiss") { controller.dismissNotification(entry) } }
    }

    private func message(_ text: Text) -> some View {
        text.font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func door(_ text: Text, pane: String) -> some View {
        VStack(spacing: 5) {
            text.font(.system(size: 12, weight: .semibold))
            Button(String(localized: "Open System Settings")) { openPrivacy(pane) }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// `AgendaPane.openPrivacy`'s route, inlined: this view is part of the deck, not the settings window.
    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Side Deck rail (SD-1/SD-2)

/// One button of the Left Edge Bar's Side Deck rail, with an optional count badge: unread notifications
/// under the bell, staged items under the paperclip.
///
/// RS-3: the button answers on pointer-down (the plate appears and the glyph settles to 0.94), keeps a hover
/// plate while the pointer crosses it, and hands its selection plate to the rail's shared namespace so the
/// plate slides from the old item to the new one instead of blinking from one to the other.
struct SideDeckRailButton: View {
    let symbol: String
    let title: Text
    /// SV-9: the wide rail names its destinations. The glyph column keeps the pointer's tooltip and the
    /// accessibility label, which is what the live check reads either way.
    var showsTitle = false
    /// What the row prints when `showsTitle` is on. `title` stays the accessible name, which is why the foot's
    /// "Pin Strip Open" button can be a one-word "Pin" row without losing the label the live check proves.
    var label: Text? = nil
    let selected: Bool
    var badge = 0
    let selectionNamespace: Namespace.ID
    /// RS-6: which selection plate this button answers to. Every rail destination shares the rail's plate — one
    /// plate travels between them — while Pin owns its own, so pinning never drags the plate off a destination.
    var plateID: String = SideDeckSelectionPlate.rail
    /// SV-4: the destination's own accent, so the column reads as a colour map of the deck. Nil in classic.
    var accent: SideDeckRGB? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.sideDeckStyle) private var preset
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .background { plate }
                .overlay(alignment: showsTitle ? .trailing : .topTrailing) {
                    if badge > 0 {
                        SideDeckBadgeCount(count: badge)
                            .padding(.trailing, showsTitle ? 8 : 0)
                            .offset(x: showsTitle ? 0 : 2, y: showsTitle ? 0 : -2)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(SideDeckRailButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: badge > 0 ? badge.formatted() : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The glyph, or the destination's name beside it. Both share one ink ramp, so a hovering row highlights the
    /// word and the icon together instead of only half a button.
    /// GR-1: on graphite the rail's ink is white on charcoal — the selected destination is a lit tile, the rest
    /// are dim glyphs — so the deck reads as one dark panel with a current location, not a column of grey icons.
    private var ink: Color {
        if preset == .graphite {
            return Color.white.opacity(selected ? SideDeckGraphite.ink : (hovering ? 0.82 : SideDeckGraphite.secondaryInk))
        }
        return Color.primary.opacity(selected ? 1 : (hovering ? 0.94 : 0.72))
    }

    @ViewBuilder private var content: some View {
        if showsTitle {
            HStack(spacing: 8) {
                glyph
                (label ?? title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .allowsTightening(true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: SideDeckRailLayout.itemHeight)
            .accessibilityHidden(true)
        } else {
            glyph
                .foregroundStyle(ink)
                .frame(width: SideDeckRailLayout.itemHeight, height: SideDeckRailLayout.itemHeight)
        }
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: showsTitle ? 14 : 16, weight: selected || hovering ? .medium : .regular))
            .frame(width: showsTitle ? 18 : nil)
    }

    /// The selection plate lives in the rail's namespace; the hover plate is local, because a pointer crossing
    /// the column is not a state change the rest of the deck should animate.
    @ViewBuilder private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: preset == .graphite ? 12 : 10, style: .continuous)
        if preset == .graphite {
            // GR-1: one lit tile travels between destinations, the studio panel's only raised surface.
            if selected {
                shape.fill(SideDeckGraphite.color(SideDeckGraphite.tile))
                    .matchedGeometryEffect(id: plateID, in: selectionNamespace)
            } else {
                shape.fill(Color.white.opacity(hovering ? SideDeckGraphite.tileHover : 0))
            }
        } else if selected {
            shape.fill(selectedPlate)
                .matchedGeometryEffect(id: plateID, in: selectionNamespace)
        } else {
            shape.fill(Color.primary.opacity(hovering ? 0.10 : 0))
        }
    }

    /// SV-4: the coloured plate in vivid, the system accent in classic.
    private var selectedPlate: Color {
        guard let accent else { return Color.accentColor.opacity(0.26) }
        let tint = SideDeckTheme(preset: .vivid, isDark: colorScheme == .dark).plateTint
        return accent.color.opacity(tint)
    }
}

/// The shared ids the rail and the page dock match their selection plates on.
enum SideDeckSelectionPlate {
    static let rail = "sideDeck.rail.selection"
    static let pageDock = "sideDeck.pageDock.selection"
    /// RS-6: the Pin toggle's own plate. Sharing the rail's id would make one button's plate fly to the other.
    static let pin = "sideDeck.rail.pin"
}

/// RS-3: press on pointer-down, settle on release. Springs, so a second press or a pointer that leaves mid-press
/// retargets instead of restarting a fixed-duration animation.
struct SideDeckRailButtonStyle: ButtonStyle {
    var reduceMotion = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0)))
            .scaleEffect(configuration.isPressed && !reduceMotion ? SideDeckMotion.standard.pressScale : 1)
            .animation(configuration.isPressed
                       ? .spring(response: SideDeckMotion.standard.pressResponse,
                                 dampingFraction: SideDeckMotion.standard.pressDamping)
                       : .spring(response: SideDeckMotion.standard.releaseResponse,
                                 dampingFraction: SideDeckMotion.standard.releaseDamping),
                       value: configuration.isPressed)
    }
}

/// RS-4: the page dock's press state — the same pointer-down rule as the rail, a lighter touch.
struct SideDeckDockButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(configuration.isPressed
                       ? .spring(response: SideDeckMotion.standard.pressResponse,
                                 dampingFraction: SideDeckMotion.standard.pressDamping)
                       : .spring(response: SideDeckMotion.standard.releaseResponse,
                                 dampingFraction: SideDeckMotion.standard.releaseDamping),
                       value: configuration.isPressed)
    }
}

/// The little count capsule the rail and the bell tab share.
struct SideDeckBadgeCount: View {
    let count: Int

    var body: some View {
        Text(verbatim: count > 99 ? "99+" : "\(count)")
            .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor))
            .fixedSize()
    }
}

/// 13b: the small name bubble shown beside the button under the pointer (hosted in the bar's flyout panel).
struct DeckLabelBubble: View {
    let button: DeckButton

    var body: some View {
        button.labelText
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .fixedSize()
    }
}

struct ButtonFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - OW-5b: the FX / Gold / Crypto ticker

/// The ticker is **off until switched on here**, and the badge always says whether the numbers on screen are
/// live, read back from disk, or unreachable — a stale price with no badge is worse than no price.
struct TickerPane: View {
    @ObservedObject private var feed = TickerFeed.shared
    @AppStorage(TickerCachePolicy.enabledKey) private var enabled = false

    @Environment(\.sideDeckStyle) private var deckStyle
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide

    var body: some View {
        if deckStyle == .graphite {
            let quote = enabled ? feed.snapshot?.quotes.first : nil
            SideDeckPageSkeleton(wide: graphiteWide, hero: {
                SideDeckGraphiteHero(tab: .markets, value: Text(verbatim: quote.map(TickerFormat.value) ?? "—"), detail: quote.map { Text(verbatim: $0.id) })
            }, strip: {
                SideDeckPageStrip {
                    if enabled, let snapshot = feed.snapshot {
                        ForEach(Array(snapshot.quotes.prefix(3).enumerated()), id: \.element.id) { index, reading in
                            SideDeckStripCell(label: Text(verbatim: reading.id), value: Text(verbatim: TickerFormat.value(reading)), showsRule: index > 0)
                        }
                    } else {
                        SideDeckStripCell(label: Text("Ticker"), value: Text("No prices yet"), showsRule: false)
                    }
                }
            }, main: {
                legacyBody.sideDeckGraphiteWorkspace()
            }, cards: [AnyView(VStack(alignment: .leading, spacing: 8) {
                SideDeckCardHeader(Text("Ticker"), symbol: "chart.line.uptrend.xyaxis", trailing: AnyView(badge))
                Text(verbatim: enabled ? (feed.snapshot?.fetchedAt.formatted(date: .omitted, time: .shortened) ?? String(localized: "No prices yet")) : String(localized: "No prices yet"))
                    .font(SideDeckGraphite.metaFont)
                    .foregroundStyle(.secondary)
            }.padding(SideDeckGraphite.cardPadding).frame(maxWidth: .infinity, alignment: .leading))])
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle(isOn: $enabled) {
                    Text("Ticker").font(.system(size: 11, weight: .semibold))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                Spacer(minLength: 0)
                badge
            }
            if enabled {
                if let snapshot = feed.snapshot, !snapshot.quotes.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(snapshot.quotes) { quote in
                            HStack(spacing: 8) {
                                Text(verbatim: quote.id)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                Spacer(minLength: 0)
                                Text(verbatim: TickerFormat.value(quote))
                                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                if let change = TickerFormat.change(quote.changeFraction) {
                                    Text(verbatim: change)
                                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle((quote.changeFraction ?? 0) >= 0 ? Color.green : Color.red)
                                }
                            }
                        }
                    }
                    Text(verbatim: snapshot.fetchedAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No prices yet")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .onAppear {
            feed.retain()
            feed.refresh()
        }
        .onDisappear { feed.release() }
        .onChange(of: enabled) { _ in feed.refresh() }
    }

    private var badge: some View {
        let label: String = {
            switch feed.freshness {
            case .live: return String(localized: "Live")
            case .cached: return String(localized: "Cached")
            case .offline: return String(localized: "Offline")
            }
        }()
        let tint: Color = {
            switch feed.freshness {
            case .live: return .green
            case .cached: return .orange
            case .offline: return .secondary
            }
        }()
        return Text(verbatim: label)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.14)))
            .accessibilityLabel(label)
    }
}
