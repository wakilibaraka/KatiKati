import AppKit
import SwiftUI

struct TrashChip: View {
    let isFull: Bool
    let isDropTargeted: Bool
    let scale: CGFloat
    /// 侧边栏上这张卡是**方**的（Phase 49），与其余 rail 卡片一致（主轴长度 = `cardWidth`），
    /// 避免 54pt 的卡片高度在垂直列中撑出多余空隙。**故意不给默认值**——漏传必须是编译错误。
    let railTile: Bool
    let hoverStyle: HoverStyle
    let isHovered: Bool
    let menuItems: [TrashMenuPlan.Item]
    let onTap: () -> Void
    let onOpen: () -> Void
    let onEmpty: () -> Void
    @ObservedObject private var trashStore = TrashStateStore.shared
    @State private var isPressed = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.iconSet) private var iconSet
    @Environment(\.dockThemeStyle) private var dockThemeStyle

    private var currentImage: String {
        if isDropTargeted {
            return "TrashRecycle"
        } else if isFull {
            return "TrashFull"
        } else {
            return "TrashEmpty"
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            artwork
                .frame(width: ChipPillMetrics.bareIconSlot * scale,
                       height: ChipPillMetrics.bareIconSlot * scale)
                
            DockDocumentArrival(trigger: trashStore.toss, size: ChipPillMetrics.bareIconVisibleSlot * scale, toss: true)

            // Standard macOS red badge (dot) for full state
            if isFull && iconSet != .system {
                Circle()
                    .fill(Color.red)
                    .frame(width: 10 * scale, height: 10 * scale)
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.8), lineWidth: 1 * scale)
                    )
                    .shadow(color: .black.opacity(0.3), radius: 1, x: 0, y: 1)
                    .offset(x: -2 * scale, y: 2 * scale)
            }
        }
        .frame(width: ChipPillMetrics.cardWidth * scale,
               height: ChipPillMetrics.cardFrameHeight(scale, onRail: railTile))
        // Add subtle scale/bounce animation on hover
        .scaleEffect(isHovered ? 1.05 : 1.0, anchor: .bottom)
        .scaleEffect(isDropTargeted ? 1.15 : 1.0, anchor: .bottom)
        .animation(.spring(response: 0.3, dampingFraction: 0.6, blendDuration: 0), value: isHovered)
        .animation(.spring(response: 0.3, dampingFraction: 0.5, blendDuration: 0), value: isDropTargeted)
        .animation(.easeInOut(duration: 0.12), value: isFull)
        .chipQuietHoverScale(hoverStyle.showsQuietHoverFeedback(isHovering: isHovered),
                             cardWidth: ChipPillMetrics.cardWidth * scale, scale: scale)
        .chipPressScale(isPressed)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .chipPressGesture(isPressed: $isPressed)
        .floatingContextMenu { buildMenu() }
        .help(String(localized: "Trash"))
        .accessibilityLabel(String(localized: "Trash"))
    }

    @ViewBuilder
    private var artwork: some View {
        switch iconSet {
        case .system:
            if let image = NSImage(named: isFull ? NSImage.trashFullName : NSImage.trashEmptyName) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: IconSet.classicTrashSymbol(isFull: isFull))
                    .font(.system(size: 22 * scale, weight: .regular))
            }
        case .modern:
            Image(currentImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .shadow(color: .black.opacity(0.15), radius: 3, x: 0, y: 2)
        case .classic:
            // Familiar system glyph, tinted by the themed label colour so every preset reads.
            Image(systemName: IconSet.classicTrashSymbol(isFull: isFull))
                .font(.system(size: 22 * scale, weight: .regular))
                .foregroundStyle(DockThemeTokens.resolved(for: colorScheme, style: dockThemeStyle).labelActive.color)
        }
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // Same header as every other Dock surface: icon well, name, placement/hide pill, four tiles.
        // Its custom view also makes this menu open natively instead of through the chip panel.
        if let store = AppDelegate.shared?.settingsStore {
            let icon = NSImage(named: isFull ? NSImage.trashFullName : NSImage.trashEmptyName)
            menu.addItem(DockMenuChrome.dockHeader(
                icon: icon,
                title: String(localized: "Trash"),
                store: store,
                menu: menu
            ))
            menu.addItem(.separator())
        }
        for item in menuItems {
            switch item {
            case .open:
                menu.addItem(ClosureMenuItem(String(localized: "Open Trash"), handler: onOpen))
            case let .empty(enabled):
                let row = ClosureMenuItem(String(localized: "Empty Trash…"), handler: onEmpty)
                row.isEnabled = enabled
                menu.addItem(row)
            }
        }
        return menu
    }
}
