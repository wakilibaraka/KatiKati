import AppKit
import SwiftUI

/// Pinned folder chip: the cover alone, at app-icon size in an icon-card slot, like a native
/// Dock stack. The name lives in the hover bubble (`DockStripView.bubbleTitle`) and in `.help`.
///
/// No name row under the cover: it shrank the cover to ~22pt against the neighbours' 32.5pt,
/// widened the card, and its black text with a white halo turned into a smudge on dark glass.
/// 点击一律 onTapGesture（nonactivatingPanel 上勿用 Button）；右键 = 手搓 NSMenu。
struct PinnedFolderChip: View {
    let path: String
    let cover: FolderCover?
    /// 当前排序方式（菜单打勾用;menu builder 每次右键现建,读到的总是最新值）。
    let sortOrder: FolderSortOrder
    let onTap: () -> Void
    /// 内容预览（右键「预览内容」；左键在 preview 模式下也走这个）。
    let onPreview: () -> Void
    /// 打开该路径访达窗口（右键「在访达中打开」；左键在 openFinderWindow 模式下也走这个）。
    let onOpenInFinder: () -> Void
    let onAddFolder: () -> Void
    let onRemove: () -> Void
    let onSetSortOrder: (FolderSortOrder) -> Void
    var isDropTarget = false
    /// Show the in-progress-downloads badge (Downloads folder the user has opened; Phase 8d).
    var showsDownloadActivity = false
    /// Count of files added/modified since the folder was last opened.
    var newFileCount = 0
    /// 任务条尺寸档位的缩放系数。中档 = 1.0，此时所有尺寸与历史字面值逐像素相同。
    /// **故意不给默认值**——漏传必须是编译错误，见 AGENTS《Taskbar Size Tiers》。
    let scale: CGFloat
    /// 侧边栏上这张卡是**方**的（Phase 42b），理由见 `ChipPillMetrics.cardFrameHeight`。
    /// **故意不给默认值**——漏传必须是编译错误。
    let railTile: Bool
    /// 悬停效果档位。**同样故意不给默认值**——漏传必须是编译错误，理由同 `scale`。
    let hoverStyle: HoverStyle
    /// 指针在不在这张卡上。由任务条整条那块跟踪区算好后传进来（见 `StripHoverResolution`）；
    /// 拖动载体传 `false`。**故意不给默认值**，理由同 `scale` / `hoverStyle`。
    let isHovered: Bool

    var isTransferring = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dockThemeStyle) private var dockThemeStyle
    private var theme: DockThemeTokens { .resolved(for: colorScheme, style: dockThemeStyle) }

    /// Hover behaves exactly like an app icon card: the standard tier changes no pixels (the
    /// name bubble is the feedback), the quiet tier gets the shared 1.10 bottom-anchored lift.
    /// `DockStripView.pickUpPose` reads the same rule for the drag carrier's first frame.
    private var quietHoverFeedback: Bool {
        hoverStyle.showsQuietHoverFeedback(isHovering: isHovered)
    }

    private var folderName: String {
        FileManager.default.displayName(atPath: path)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            coverSlot
            Spacer(minLength: 0)
        }
        .frame(width: ChipPillMetrics.cardWidth * scale,
               height: ChipPillMetrics.cardFrameHeight(scale, onRail: railTile))
        .chipQuietHoverScale(quietHoverFeedback,
                             cardWidth: ChipPillMetrics.cardWidth * scale,
                             scale: scale)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .overlay(alignment: .topTrailing) {
            if !showsDownloadActivity, newFileCount > 0 {
                Text(verbatim: newFileCount > 99 ? "99+" : "\(newFileCount)")
                    .font(.system(size: max(8, 9 * scale), weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4 * scale)
                    .padding(.vertical, 1 * scale)
                    .background(Capsule().fill(Color.accentColor))
                    .padding(2 * scale)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isTransferring {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: max(8, 10 * scale), weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3 * scale)
                        .background(Capsule().fill(.black.opacity(0.75)))
                        .offset(x: reduceMotion ? 0 : sin(context.date.timeIntervalSinceReferenceDate * 7) * 3 * scale)
                }
                .accessibilityLabel("Transferring files")
                .allowsHitTesting(false)
            }
        }
        .floatingContextMenu { buildMenu() }
        .help(folderName)
        .animation(.easeOut(duration: 0.12), value: isDropTarget)
    }

    /// The icon-card slot (40pt) with the cover stack and the drop-target ring, lifted as one piece.
    private var coverSlot: some View {
        let slot = ChipPillMetrics.bareIconSlot * scale
        let visible = ChipPillMetrics.bareIconVisibleSlot * scale
        let layers = cover?.layers
            ?? [.init(image: PinnedFolderCoverStore.icon(forPath: path), isThumbnail: false)]
        return ZStack {
            if PinnedFolderStore.downloadsPath() == path {
                DownloadsFolderArtwork(size: visible, watchesFolder: showsDownloadActivity)
            } else {
                ShelfTrayArt(size: visible, state: .empty, tint: .teal)
                // Back to front: the first item of the sort is drawn last, on top.
                ForEach(Array(layers.prefix(StackLayout.depths.count).enumerated()).reversed(), id: \.offset) { index, layer in
                    layerImage(layer, canvas: slot * StackLayout.depths[index].canvas)
                        .scaleEffect(0.48)
                        .offset(y: -slot * 0.22 + slot * StackLayout.depths[index].centerY)
                }
            }
        }
        .frame(width: slot, height: slot)
        .overlay {
            RoundedRectangle(cornerRadius: visible * Self.visibleCornerFraction, style: .continuous)
                .strokeBorder(theme.folderDropRing.color(active: isDropTarget), lineWidth: 1.5)
                .frame(width: visible, height: visible)
        }
        .scaleEffect(isDropTarget ? 1.08 : 1)
    }

    /// Same squircle fraction as the self-drawn shelf tile (drop-target ring only).
    private static let visibleCornerFraction: CGFloat = 0.215

    /// The native Dock stack, as fractions of the icon slot: each item is fitted into a square
    /// canvas centred on the slot's vertical axis; items behind shrink and climb, so the whole
    /// pile spans the slot's height. Measured off the system Dock at tile size 40.
    private enum StackLayout {
        static let depths: [(canvas: CGFloat, centerY: CGFloat)] = [
            (0.925, 0.05), (0.85, -0.04), (0.74, -0.13),
        ]
        /// A thumbnail has no transparent margin of its own, so it fits a smaller box than an icon.
        static let thumbnailFraction: CGFloat = 0.87
        static let thumbnailCornerFraction: CGFloat = 0.05
    }

    /// One item of the pile. Icons carry their own margin and fit the canvas; a thumbnail keeps
    /// its own aspect ratio (never cropped square), with a hairline so a white page reads on glass.
    @ViewBuilder
    private func layerImage(_ layer: FolderCover.Layer, canvas: CGFloat) -> some View {
        if layer.isThumbnail {
            let box = canvas * StackLayout.thumbnailFraction
            let corner = canvas * StackLayout.thumbnailCornerFraction
            Image(nsImage: layer.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(theme.folderThumbHairline.color, lineWidth: 0.5)
                )
                .frame(width: box, height: box)
        } else {
            Image(nsImage: layer.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: canvas, height: canvas)
        }
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        // One header across every Dock surface: the folder in the icon well, its name, the strip's
        // placement/hide pill, then Settings / Control Center / Auto-Hide / Position.
        if let store = AppDelegate.shared?.settingsStore {
            menu.addItem(DockMenuChrome.dockHeader(
                icon: PinnedFolderCoverStore.icon(forPath: path),
                title: folderName,
                store: store,
                menu: menu
            ))
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem(String(localized: "Preview Contents")) { onPreview() })
        menu.addItem(ClosureMenuItem(String(localized: "Open in Finder")) { onOpenInFinder() })
        menu.addItem(.separator())
        // 排序方式 ▸（原生 Stacks 同款）：弹窗网格与 chip 封面都跟随,逐文件夹记忆。
        let sortItem = NSMenuItem(title: String(localized: "Sort by"), action: nil, keyEquivalent: "")
        let sortMenu = NSMenu()
        for order in FolderSortOrder.allCases {
            let item = ClosureMenuItem(order.menuTitle) { onSetSortOrder(order) }
            item.state = order == sortOrder ? .on : .off
            sortMenu.addItem(item)
        }
        sortItem.submenu = sortMenu
        menu.addItem(sortItem)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Add Folder…")) { onAddFolder() })
        menu.addItem(ClosureMenuItem(String(localized: "Remove from Taskbar")) { onRemove() })
        return menu
    }
}
