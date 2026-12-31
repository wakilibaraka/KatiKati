import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The drawer pop's dock icon (DockPops-style): a tile with a live 2 × 2 preview of the pop's first
/// items. Sits at the head of the tail zone, left of the pinned folders (Downloads) and the Trash.
/// Click opens the pop (`PopGridPopupView`); anything dropped on it joins the pop (`StripDropRouting
/// .addToPop`), and a window card dragged onto it stashes its app (`PanelCoordinator.dragDropZones`).
/// **Not draggable** (fixed place), like the shelf.
struct PopChip: View {
    @ObservedObject var popStore: PopStore
    let isDropTargeted: Bool
    /// 任务条尺寸档位的缩放系数。**故意不给默认值**——漏传必须是编译错误，见 AGENTS《Taskbar Size Tiers》。
    let scale: CGFloat
    /// 侧边栏上这张卡是**方**的。**故意不给默认值**。
    let railTile: Bool
    /// 悬停效果档位。**故意不给默认值**。
    let hoverStyle: HoverStyle
    let isHovered: Bool
    var visibleSize: CGFloat = ChipPillMetrics.bareIconVisibleSlot
    let onTap: () -> Void
    let onAddFolder: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var quietHoverFeedback: Bool {
        hoverStyle.showsQuietHoverFeedback(isHovering: isHovered)
    }

    private var helpText: String {
        popStore.items.isEmpty
            ? String(localized: "Drawer — drag apps, files or folders here")
            : String(format: String(localized: "Drawer · %d of %d"), popStore.items.count, PopPolicy.capacity)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            tile
            Spacer(minLength: 0)
        }
        .frame(width: ChipPillMetrics.cardWidth * scale,
               height: ChipPillMetrics.cardFrameHeight(scale, onRail: railTile))
        .chipQuietHoverScale(quietHoverFeedback,
                             cardWidth: ChipPillMetrics.cardWidth * scale,
                             scale: scale)
        .scaleEffect(isDropTargeted ? 1.08 : 1)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .floatingContextMenu { buildMenu() }
        .help(helpText)
        .animation(.easeInOut(duration: 0.12), value: isDropTargeted)
    }

    /// An opaque tile drawn at `visibleSize`, like the shelf (a translucent tile vanishes on
    /// dark glass — see `ShelfChip.shelfIcon`), holding up to four mini icons.
    ///
    /// Empty, it is an amber squircle with a drawn 2 × 2 shelf glyph so it reads as one of the
    /// Mid-Dock utility tiles (same radius, rim and shadow) instead of a dim grey placeholder.
    private var tile: some View {
        let art = visibleSize * scale
        let inset = art * 0.12
        let cell = (art - inset * 3) / 2
        let preview = Array(popStore.items.prefix(4))
        return ZStack {
            RoundedRectangle(cornerRadius: art * 0.22, style: .continuous)
                .fill(preview.isEmpty
                      ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.98, green: 0.66, blue: 0.30),
                                                              Color(red: 0.86, green: 0.36, blue: 0.16)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                      : AnyShapeStyle(colorScheme == .dark ? Color(white: 0.28) : Color(white: 0.93)))
                .overlay(
                    RoundedRectangle(cornerRadius: art * 0.22, style: .continuous)
                        .strokeBorder(isDropTargeted ? Color.accentColor : (preview.isEmpty ? Color.white.opacity(0.20) : themeRing),
                                      lineWidth: isDropTargeted ? 2 : (preview.isEmpty ? 0.75 : (popStore.theme == nil ? 0.5 : 1.5)))
                )
                .overlay(
                    // Top sheen, shared by the utility squircles' glass look.
                    RoundedRectangle(cornerRadius: art * 0.22, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(preview.isEmpty ? 0.16 : 0.05), .clear],
                                             startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
            if preview.isEmpty {
                DrawerTileGlyph(size: art * 0.48)
            } else {
                VStack(spacing: inset) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: inset) {
                            ForEach(0..<2, id: \.self) { column in
                                let index = row * 2 + column
                                if index < preview.count, let path = preview[index].iconPath {
                                    Image(nsImage: FolderIconResolver.resolve(path))
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: cell, height: cell)
                                } else {
                                    Color.clear.frame(width: cell, height: cell)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(width: art, height: art)
        // 槽位仍是 40pt，与所有图标卡一致——只有画出来的方块缩到 32.5。
        .frame(width: ChipPillMetrics.bareIconSlot * scale,
               height: ChipPillMetrics.bareIconSlot * scale)
    }

    /// The pop's own theme tint on the tile, so the Dock icon matches the pop it opens
    /// (DockPops); a plain rim while the pop follows the app's theme.
    private var themeRing: Color {
        guard let style = popStore.theme else { return Color.black.opacity(0.12) }
        return DockThemeTokens.resolved(for: colorScheme, style: style).panelRimHighlighted.color
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(String(localized: "Open Drawer")) { onTap() })
        menu.addItem(.separator())
        menu.addItem(submenu(String(localized: "View"), items: PopViewMode.allCases.map { mode in
            (title: mode.title, checked: popStore.viewMode == mode, action: { popStore.setViewMode(mode) })
        }))
        menu.addItem(submenu(String(localized: "Theme"), items: [
            (title: String(localized: "Match App"), checked: popStore.theme == nil, action: { popStore.setTheme(nil) }),
        ] + DockThemeStyle.presets.map { style in
            (title: style.menuTitle, checked: popStore.theme == style, action: { popStore.setTheme(style) })
        }))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Add Folder…")) { onAddFolder() })
        return menu
    }

    private func submenu(_ title: String, items: [(title: String, checked: Bool, action: () -> Void)]) -> NSMenuItem {
        let menu = NSMenu()
        for entry in items {
            let item = ClosureMenuItem(entry.title) { entry.action() }
            item.state = entry.checked ? .on : .off
            menu.addItem(item)
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

/// The empty-Drawer mark: four rounded cells with a soft inner tray line, drawn in white so it
/// stays crisp at any taskbar size tier without depending on an SF Symbol's optical size.
private struct DrawerTileGlyph: View {
    let size: CGFloat

    var body: some View {
        let gap = size * 0.14
        let cell = (size - gap) / 2
        let radius = cell * 0.32
        let opacities: [CGFloat] = [0.98, 0.82, 0.82, 0.66]
        return VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { column in
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color.white.opacity(opacities[row * 2 + column]))
                            .frame(width: cell, height: cell)
                    }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

extension PopItem {
    /// The file whose icon stands for this item: the app bundle (looked up by bundle id; nil when the
    /// app is gone) or the item's own path.
    var iconPath: String? {
        switch kind {
        case .app: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: reference)?.path
        case .file, .folder: return reference
        }
    }

    var displayName: String {
        switch kind {
        case .app: return AppDisplayNameResolver.displayName(for: reference)
        case .file, .folder: return FileManager.default.displayName(atPath: reference)
        }
    }
}

/// Where the pop chip is on screen, for the coordinator's stash drop zone. The strip writes both halves
/// (its `"strip"`-space chip frame and its own screen rect); the coordinator reads `screenRect` at drag
/// time. A reference box so the strip can update it at frame rate without re-rendering anything.
@MainActor
final class PopChipFrameSink {
    var stripFrame: CGRect = .zero
    var utilityStripFrames: [String: CGRect] = [:]
    var stripRootScreenRect: CGRect = .zero

    /// Same mapping as `DockStripView.popChipTapped`. nil until both halves are known.
    var screenRect: CGRect? {
        guard stripFrame != .zero, stripRootScreenRect != .zero else { return nil }
        return CGRect(x: stripRootScreenRect.minX + stripFrame.minX,
                      y: stripRootScreenRect.maxY - stripFrame.maxY,
                      width: stripFrame.width, height: stripFrame.height)
    }

    func utilityScreenRect(id: String) -> CGRect? {
        guard let frame = utilityStripFrames[id], frame != .zero, stripRootScreenRect != .zero else { return nil }
        return CGRect(x: stripRootScreenRect.minX + frame.minX,
                      y: stripRootScreenRect.maxY - frame.maxY,
                      width: frame.width, height: frame.height)
    }
}

// MARK: - Dock App Group Tile (DockFolders, Slice DO-5)

/// iOS/iPadOS-style App Folder tile directly on the Dock strip showing a mini 2×2 or 3×3 preview grid.
struct DockAppGroupChip: View {
    let group: DockAppGroup
    @ObservedObject var groupStore: DockAppGroupStore
    @ObservedObject var runningApplicationStore: RunningApplicationStore
    let scale: CGFloat
    let railTile: Bool
    let hoverStyle: HoverStyle
    let isHovered: Bool
    let onTap: () -> Void

    @State private var isDropTargeted = false
    @Environment(\.colorScheme) private var colorScheme

    private var hasRunningApp: Bool {
        group.appIDs.contains { runningApplicationStore.isRunning($0) }
    }

    var body: some View {
        let art = ChipPillMetrics.bareIconVisibleSlot * scale
        let cols = group.iconGrid.columns
        let inset = art * (cols == 2 ? 0.12 : 0.08)
        let cell = (art - inset * CGFloat(cols + 1)) / CGFloat(cols)
        let preview = Array(group.appIDs.prefix(group.iconGrid.previewLimit))

        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack {
                RoundedRectangle(cornerRadius: art * 0.215, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.26).opacity(0.88) : Color(white: 0.93).opacity(0.92))
                RoundedRectangle(cornerRadius: art * 0.215, style: .continuous)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.white.opacity(0.22),
                                  lineWidth: isDropTargeted ? 2 : 0.75)
                if preview.isEmpty {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: art * 0.42, weight: .medium))
                        .foregroundStyle(Color.secondary)
                } else {
                    VStack(spacing: inset) {
                        ForEach(0..<cols, id: \.self) { row in
                            HStack(spacing: inset) {
                                ForEach(0..<cols, id: \.self) { col in
                                    let index = row * cols + col
                                    if index < preview.count {
                                        Image(nsImage: AppIconResolver.icon(for: preview[index]))
                                            .resizable()
                                            .interpolation(.high)
                                            .frame(width: cell, height: cell)
                                    } else {
                                        Color.clear.frame(width: cell, height: cell)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: art, height: art)
            .frame(width: ChipPillMetrics.bareIconSlot * scale,
                   height: ChipPillMetrics.bareIconSlot * scale)
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            if hasRunningApp && !railTile {
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 4 * scale, height: 4 * scale)
                    .offset(y: -1 * scale)
            }
        }
        .frame(width: ChipPillMetrics.cardWidth * scale,
               height: ChipPillMetrics.cardFrameHeight(scale, onRail: railTile))
        .chipQuietHoverScale(hoverStyle.showsQuietHoverFeedback(isHovering: isHovered),
                             cardWidth: ChipPillMetrics.cardWidth * scale,
                             scale: scale)
        .scaleEffect(isDropTargeted ? 1.08 : 1)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            groupStore.handleAppDrop(providers, into: group.id)
        }
        .floatingContextMenu { buildMenu() }
        .help(Text(verbatim: group.name))
        .animation(.easeInOut(duration: 0.12), value: isDropTargeted)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let tiles: [DockMenuChrome.Tile] = [
            .init(symbol: "arrow.up.forward.app", caption: String(localized: "Open")) { onTap() },
            .init(symbol: "wand.and.stars", caption: String(localized: "Auto-Group Apps")) {
                groupStore.autoGroupInstalledApps()
            },
            .init(symbol: "trash", caption: String(localized: "Delete")) {
                groupStore.deleteGroup(group.id)
            },
        ]
        menu.addItem(DockMenuChrome.header(
            icon: nil,
            symbol: "square.grid.2x2",
            title: group.name,
            status: "\(group.appIDs.count)",
            tiles: tiles,
            menu: menu
        ))
        menu.addItem(.separator())
        MenuChrome.action(String(localized: "Open"), symbol: "arrow.up.forward.app", in: menu) { onTap() }
        MenuChrome.submenu(String(localized: "Icon Grid"), symbol: "square.grid.2x2", in: menu) { sub in
            let item2 = ClosureMenuItem(String(localized: "2×2 Grid")) { groupStore.setIconGrid(.grid2x2, for: group.id) }
            item2.state = group.iconGrid == .grid2x2 ? .on : .off
            let item3 = ClosureMenuItem(String(localized: "3×3 Grid")) { groupStore.setIconGrid(.grid3x3, for: group.id) }
            item3.state = group.iconGrid == .grid3x3 ? .on : .off
            sub.addItem(item2)
            sub.addItem(item3)
        }
        let syncItem = MenuChrome.action(String(localized: "Sync with Launcher Folders"),
                                        symbol: "arrow.triangle.2.circlepath", in: menu) {
            groupStore.setSyncWithLauncher(!groupStore.syncWithLauncherFolders)
        }
        syncItem.state = groupStore.syncWithLauncherFolders ? .on : .off
        MenuChrome.action(String(localized: "Auto-Group Apps"), symbol: "wand.and.stars", in: menu) {
            groupStore.autoGroupInstalledApps()
        }
        menu.addItem(.separator())
        MenuChrome.action(String(localized: "Delete Group"), symbol: "trash", in: menu) {
            groupStore.deleteGroup(group.id)
        }
        return menu
    }
}
