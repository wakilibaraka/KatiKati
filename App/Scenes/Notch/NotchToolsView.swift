import AppKit
import SwiftUI

/// Studio Hub / Droppy Shelf tab: renders user-configured shelf widgets (File Tray, Pomodoro Focus,
/// Clipboard + Quick Note, System Stats) with Dynamic Glass / Liquid Glass / Solid OLED card chrome.
struct NotchToolsView: View {
    let isDropTargeted: Bool
    /// The open window's width, so the shelf can reflow at native type on the compact preset.
    var openWidth: CGFloat = NotchGeometry.openSize.width
    private let services = ProductivityServices.shared

    var body: some View {
        DroppyShelfView(services: services, isDropTargeted: isDropTargeted, openWidth: openWidth)
    }
}

struct DroppyShelfView: View {
    let services: ProductivityServices
    let isDropTargeted: Bool
    var openWidth: CGFloat = NotchGeometry.openSize.width
    @AppStorage(DroppyShelfConfigStore.orderKey) private var orderRaw = ""
    @AppStorage(DroppyShelfConfigStore.hiddenKey) private var hiddenRaw = DroppyShelfConfigStore.encodeHidden(DroppyShelfConfigStore.defaultHidden)
    @AppStorage(DroppyShelfConfigStore.glassKey) private var glassRaw = DroppyGlassMaterial.dynamicGlass.rawValue
    @AppStorage(DroppyShelfConfigStore.accentKey) private var accentRaw = DroppyAccentTheme.oceanBlue.rawValue
    @AppStorage(NotchCompactHome.CompactCardOverflow.storageKey) private var overflowRaw = NotchCompactHome.defaultOverflow.rawValue
    @State private var pageIndex = 0

    private var overflow: NotchCompactHome.CompactCardOverflow {
        NotchCompactHome.CompactCardOverflow(rawValue: overflowRaw) ?? NotchCompactHome.defaultOverflow
    }

    private var visibleWidgets: [DroppyShelfWidgetKind] {
        let hidden = DroppyShelfConfigStore.decodeHidden(hiddenRaw)
        return DroppyShelfConfigStore.decodeOrder(orderRaw).filter { !hidden.contains($0) }
    }

    private var glassMaterial: DroppyGlassMaterial {
        DroppyGlassMaterial(rawValue: glassRaw) ?? .dynamicGlass
    }

    private var accentTheme: DroppyAccentTheme {
        DroppyAccentTheme(rawValue: accentRaw) ?? .oceanBlue
    }

    private var accentColor: Color {
        NotchHexColor.rgba(accentTheme.hex).color
    }

    var body: some View {
        let widgets = visibleWidgets
        let compact = widgets.count > 3
        Group {
            if widgets.isEmpty {
                shelfCard(compact: false) {
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        Text(verbatim: "All shelf widgets are hidden — enable widgets in Notch Settings.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity)
                        Spacer(minLength: 0)
                    }
                }
            } else if NotchCompactHome.compactsCards(openWidth: openWidth) {
                // Plan 1.5b2: fit the cards into the window by default. The sideways row and arrow
                // paging stayed as opt-in behaviours, since a scroll gesture over the open notch is
                // claimed by the panel's own page navigation.
                switch overflow {
                case .fit where NotchCompactHome.canFitCards(openWidth: openWidth, cards: widgets.count):
                    cardsRow(widgets, compact: compact, fitsWindow: true)
                case .scroll:
                    ScrollView(.horizontal, showsIndicators: false) {
                        cardsRow(widgets, compact: compact, nativeWidth: true)
                    }
                case .fit, .pages:
                    pagedCards(widgets, compact: compact)
                }
            } else {
                cardsRow(widgets, compact: compact, nativeWidth: false)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: widgets.map(\.id)) { _, ids in
            pageIndex = min(pageIndex, max(0, ids.count - 1))
        }
    }

    private func cardsRow(_ widgets: [DroppyShelfWidgetKind],
                          compact: Bool,
                          nativeWidth: Bool = false,
                          fitsWindow: Bool = false) -> some View {
        let dense = compact || fitsWindow
        return HStack(alignment: .top, spacing: dense ? NotchCompactHome.nativeSpacing : NotchLayoutSpec.homeSpacing) {
            ForEach(widgets) { kind in
                shelfCard(compact: dense) {
                    widgetBody(for: kind)
                }
                .frame(width: fitsWindow
                       ? NotchCompactHome.fitCardWidth(openWidth: openWidth, cards: widgets.count)
                       : (nativeWidth ? NotchCompactHome.cardWidth(openWidth: openWidth, cards: widgets.count) : nil))
            }
        }
        .frame(width: fitsWindow ? NotchCompactHome.usableWidth(openWidth: openWidth) : nil)
    }

    /// Opt-in arrow/dot paging: one full-width card at a time, so no card is clipped or scrolled past.
    private func pagedCards(_ widgets: [DroppyShelfWidgetKind], compact: Bool) -> some View {
        let index = min(pageIndex, widgets.count - 1)
        return VStack(spacing: 4) {
            shelfCard(compact: compact) {
                widgetBody(for: widgets[index])
            }
            HStack(spacing: 6) {
                pageArrow("chevron.left", label: Text("Previous"), enabled: index > 0) { pageIndex = index - 1 }
                HStack(spacing: 4) {
                    ForEach(widgets.indices, id: \.self) { dot in
                        Circle()
                            .fill(Color.white.opacity(dot == index ? 0.85 : 0.25))
                            .frame(width: 4, height: 4)
                    }
                }
                pageArrow("chevron.right", label: Text("Next"), enabled: index < widgets.count - 1) { pageIndex = index + 1 }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(width: NotchCompactHome.usableWidth(openWidth: openWidth))
    }

    private func pageArrow(_ symbol: String, label: Text, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 14)
                .background(Capsule().fill(Color.white.opacity(enabled ? 0.14 : 0.05)))
                .foregroundStyle(.white.opacity(enabled ? 0.8 : 0.25))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(!enabled)
    }

    @ViewBuilder
    private func widgetBody(for kind: DroppyShelfWidgetKind) -> some View {
        switch kind {
        case .fileTray:
            DroppyFileTrayView(accentColor: accentColor, isDropTargeted: isDropTargeted)
        case .pomodoro:
            NotchFocusCard(focus: services.focus, timer: services.timer)
        case .clipboardNotes:
            NotchClipboardCard(clipboard: services.clipboard, tasks: services.tasks)
        case .systemStats:
            NotchSystemCard(monitor: services.systemMonitor)
        }
    }

    /// NP-4: the shelf cards wore the accent as a 0.28 blue border and a tinted fill, which is why Studio
    /// Hub read as a different product from the rest of the notch. They now wear the page's one card token;
    /// the accent survives only in the small glyphs and pills inside the card.
    private func shelfCard<C: View>(compact: Bool, @ViewBuilder _ content: () -> C) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchDesignSpec.cardCornerRadius, style: .continuous)
        return content()
            .padding(compact ? 9 : NotchDesignSpec.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if glassMaterial == .liquidGlass {
                    shape.fill(.ultraThinMaterial)
                } else {
                    shape.fill(Color.white.opacity(NotchDesignSpec.cardFillOpacity))
                }
            }
            .overlay(shape.strokeBorder(Color.white.opacity(NotchDesignSpec.cardStrokeOpacity),
                                        lineWidth: NotchDesignSpec.cardStrokeWidth))
    }
}

private enum NotchToolsFallbackShelf {
    @MainActor static let shared = ShelfStore()
}

struct DroppyFileTrayView: View {
    let accentColor: Color
    var expanded = false
    let isDropTargeted: Bool
    var isFloatingBasket = false
    @ObservedObject private var tray = DroppyFileTrayStore.shared
    @ObservedObject private var shelfStore = AppDelegate.shared?.shelfStore ?? NotchToolsFallbackShelf.shared
    @AppStorage(ShelfPolicy.syncNotchTrayKey) private var syncNotchTray = true
    @AppStorage(ShelfTapePolicy.enabledKey) private var tapeScrolling = true
    @State private var isBusy = false
    @State private var statusText: String?
    @State private var selection = Set<String>()
    @State private var selectionAnchor: String?
    /// Phase 9.2 — nil shows everything; otherwise only items carrying this tag.
    @State private var tagFilter: UUID?
    @State private var smartFilter: ShelfSmartCollection = .all
    @State private var searchQuery = ""
    /// OCR text for search, read only while a query is active and cached by file date/size.
    @ObservedObject private var ocr = ShelfOCRStore.shared

    private struct TrayEntry: Identifiable {
        let id: String
        let path: String
        let isPinned: Bool
        var url: URL { URL(fileURLWithPath: path) }
        var fileName: String { url.lastPathComponent }
    }

    private var entries: [TrayEntry] {
        if syncNotchTray {
            return shelfStore.items.map { TrayEntry(id: $0.id.uuidString, path: $0.path, isPinned: $0.isPinned) }
        }
        return tray.items.map { TrayEntry(id: $0.id.uuidString, path: $0.path, isPinned: $0.isPinned) }
    }

    private var isFiltering: Bool {
        tagFilter != nil || smartFilter != .all || !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The shelf's order, narrowed by the tag filter and then by the search query. Neither reorders or
    /// edits the shelf: both only remove items, and an empty query returns everything.
    private var shownEntries: [TrayEntry] {
        guard syncNotchTray else { return entries }
        let rows = entries.map { entry in
            let size = (try? URL(fileURLWithPath: entry.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return FollowUpShelfRow(
                id: entry.id, path: entry.path, isPinned: entry.isPinned, size: Int64(size),
                tagNames: shelfStore.tags(forPath: entry.path).map(\.name),
                text: ocr.text(forPath: entry.path))
        }
        let tagPaths = tagFilter.map { Set(shelfStore.paths(tagged: $0)) }
        let visible = Set(FollowUpShelfModel.visible(rows, collection: smartFilter,
                                                     tagPaths: tagPaths, query: searchQuery).map(\.path))
        return entries.filter { visible.contains($0.path) }
    }

    /// OCR is expensive, so it is only prepared once the person has typed something. Reads already cached
    /// for unchanged files are reused by the store.
    private func prepareOCRIfSearching() {
        guard syncNotchTray, !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        ocr.prepare(paths: entries.map(\.path))
    }

    var body: some View {
        let items = shownEntries
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accentColor)
                if !expanded {
                    Text("Files")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                if !items.isEmpty {
                    Text(verbatim: "\(items.count)")
                        .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(accentColor.opacity(0.28)))
                }
                Spacer(minLength: 0)
                if expanded, syncNotchTray {
                    HStack(spacing: 3) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                        TextField("Search shelf", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 9.5, weight: .medium))
                            .frame(width: 110)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                if expanded, syncNotchTray {
                    Menu {
                        Button("All") { smartFilter = .all }
                        Divider()
                        Button("Duplicates") { smartFilter = .duplicates }
                        Button("Large Files") { smartFilter = .large }
                        Button("Recent") { smartFilter = .recent }
                    } label: {
                        Image(systemName: smartFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(smartFilter == .all ? .white.opacity(0.55) : accentColor)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(Text("Smart Collections"))
                    .accessibilityLabel(Text("Smart Collections"))
                }
                if expanded, syncNotchTray, !shelfStore.tagLibrary.isEmpty {
                    Menu {
                        Button("All Items") { tagFilter = nil }
                        Divider()
                        ForEach(shelfStore.tagLibrary.tags) { tag in
                            Button {
                                tagFilter = (tagFilter == tag.id ? nil : tag.id)
                            } label: {
                                Text(verbatim: tag.name)
                            }
                        }
                    } label: {
                        Image(systemName: tagFilter == nil ? "tag" : "tag.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(tagFilter == nil ? .white.opacity(0.55) : accentColor)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(Text("Tags"))
                }
                if expanded, !isFloatingBasket {
                    Button { ShelfBasketWindowController.shared.show() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Shelf Basket"))
                    .accessibilityLabel(Text("Shelf Basket"))
                }
                if syncNotchTray, shelfStore.canUndo {
                    Button { shelfStore.undoLastRemoval() } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Undo"))
                    .accessibilityLabel(Text("Undo"))
                }
                if !items.isEmpty {
                    Button {
                        if syncNotchTray { shelfStore.clear() } else { tray.clearUnpinned() }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: "Clear unpinned tray items"))
                }
                Button { pickFiles() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(accentColor.opacity(0.25)))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: "Add files to tray"))
            }

            if items.isEmpty {
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "tray.and.arrow.down" : "arrow.down.doc")
                        .font(.system(size: expanded ? 20 : 15, weight: .medium))
                        .foregroundStyle(isDropTargeted || expanded ? accentColor : .white.opacity(0.45))
                        .frame(width: expanded ? 42 : nil, height: expanded ? 34 : nil)
                        .background {
                            if expanded {
                                RoundedRectangle(cornerRadius: 9).fill(accentColor.opacity(isDropTargeted ? 0.22 : 0.10))
                            }
                        }
                    if isFiltering {
                        Text("No matches")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text(verbatim: isDropTargeted ? "Release\nto stage" : "Drop files\nor click +")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(expanded ? accentColor.opacity(isDropTargeted ? 0.12 : 0.035) : .clear)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        .foregroundStyle(isDropTargeted ? accentColor : .white.opacity(0.18))
                )
            } else {
                let trays = ShelfTrays.group(items, path: \.path)
                if expanded, trays.count > 1 {
                    // Phase 9.2 — trays: the same pills, split by what the file is, so a full shelf says
                    // what it holds instead of one undifferentiated row.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(trays, id: \.kind) { tray in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        Image(systemName: tray.kind.symbol)
                                        Text(verbatim: Self.trayTitle(tray.kind))
                                        Text(verbatim: "\(tray.items.count)")
                                            .monospacedDigit()
                                        Spacer(minLength: 0)
                                    }
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(Text(verbatim: Self.trayTitle(tray.kind)))
                                    .accessibilityValue(Text(verbatim: "\(tray.items.count)"))
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(tray.items) { item in trayPill(item) }
                                        }
                                        .overlay(ShelfTapeWheelBridge(enabled: tapeScrolling))
                                    }
                                    .frame(maxHeight: 58)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(items) { item in
                                trayPill(item)
                            }
                        }
                        .overlay(ShelfTapeWheelBridge(enabled: tapeScrolling))
                    }
                    .frame(maxHeight: expanded ? 68 : 58)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if expanded {
                        let picked = items.filter { selection.contains($0.id) }
                        Button("Quick Look") {
                            if let item = picked.first { ShelfCardQuickActions.quickLook(path: item.path) }
                        }
                        .disabled(picked.count != 1)
                        Button("Share") { ShelfActions.share(picked.map(\.url)) }
                            .disabled(picked.isEmpty)
                        Button("AirDrop") { ShelfActions.airDrop(picked.map(\.url)) }
                            .disabled(picked.isEmpty)
                    }
                    transformChip("Zip") { runTransform(.zip) }
                    if items.contains(where: { FileTransformPlan.canRemoveBackground(for: $0.url) }) {
                        transformChip("Resize") { runTransform(.resize) }
                        Menu {
                            ForEach(ImageTargetFormat.allCases, id: \.rawValue) { fmt in
                                Button(fmt.rawValue.uppercased()) { ShelfActions.convertImage(items.map(\.url), format: fmt, into: shelfStore) }
                            }
                        } label: {
                            Text("Convert")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(accentColor.opacity(isBusy ? 0.12 : 0.28)))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    transformChip("PDF") { runTransform(.pdf) }
                    if let statusText {
                        Text(verbatim: statusText)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }
                }
                .controlSize(.small)
            }
        }
        .foregroundStyle(.white)
        .onChange(of: items.map(\.id)) { _, ids in
            selection.formIntersection(ids)
            ocr.prune(keeping: entries.map(\.path))
        }
        .onChange(of: searchQuery) { _, _ in prepareOCRIfSearching() }
        .onAppear { prepareOCRIfSearching() }
    }

    private static func trayTitle(_ kind: ShelfTrayKind) -> String {
        switch kind {
        case .images: return String(localized: "Images")
        case .documents: return String(localized: "Documents")
        case .archives: return String(localized: "Archives")
        case .media: return String(localized: "Audio & Video")
        case .other: return String(localized: "Other Files")
        }
    }

    private func trayPill(_ item: TrayEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(nsImage: FolderIconResolver.resolve(item.path, size: expanded ? 32 : 20))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: expanded ? 28 : 18, height: expanded ? 28 : 18)
                Spacer(minLength: 0)
                Button { togglePin(item) } label: {
                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 8))
                        .foregroundStyle(item.isPinned ? accentColor : .white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.isPinned ? Text("Unpin") : Text("Pin"))
                Button { removeEntry(item) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Remove from Shelf"))
            }
            Text(verbatim: item.fileName)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if expanded, syncNotchTray {
                let tags = shelfStore.tags(forPath: item.path)
                if !tags.isEmpty {
                    Text(verbatim: tags.map(\.name).joined(separator: " · "))
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(accentColor.opacity(0.9))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: expanded ? 122 : 96, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(selection.contains(item.id) ? accentColor.opacity(0.35) : Color.white.opacity(0.09)))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .onTapGesture {
            if expanded { select(item) } else { NSWorkspace.shared.open(item.url) }
        }
        .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
        .accessibilityAction(named: Text("Open")) { NSWorkspace.shared.open(item.url) }
        .onDrag { FileDragItemProvider.make(for: item.url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Quick Look") { ShelfCardQuickActions.quickLook(path: item.path) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Share") { ShelfActions.share([item.url]) }
            Button("AirDrop") { ShelfActions.airDrop([item.url]) }
            Divider()
            Button(item.isPinned ? "Unpin" : "Pin") { togglePin(item) }
            if syncNotchTray {
                Divider()
                Menu("Tags") {
                    ForEach(shelfStore.tagLibrary.tags) { tag in
                        Button {
                            let assigned = shelfStore.tagLibrary.isAssigned(tag.id, toPath: item.path)
                            shelfStore.setTag(tag.id, on: item.path, assigned: !assigned)
                        } label: {
                            Text(verbatim: (shelfStore.tagLibrary.isAssigned(tag.id, toPath: item.path) ? "✓ " : "") + tag.name)
                        }
                    }
                    if !shelfStore.tagLibrary.isEmpty { Divider() }
                    Button("New Tag…") { promptNewTag(for: item) }
                }
            }
            Button("Remove from Shelf") { removeEntry(item) }
        }
    }

    /// One text field, in the same NSAlert shape as the other naming flows. A blank or duplicate name
    /// changes nothing (`addTag` refuses it).
    private func promptNewTag(for item: TrayEntry?) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Tags")
        alert.informativeText = String(localized: "Tag Name")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = String(localized: "Tag Name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let tag = shelfStore.addTag(named: field.stringValue) else { return }
        if let item { shelfStore.setTag(tag.id, on: item.path, assigned: true) }
    }

    private func select(_ item: TrayEntry) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift),
           let anchor = entries.firstIndex(where: { $0.id == selectionAnchor }),
           let end = entries.firstIndex(where: { $0.id == item.id }) {
            selection.formUnion(entries[min(anchor, end)...max(anchor, end)].map(\.id))
        } else {
            if flags.contains(.command) {
                if selection.remove(item.id) == nil { selection.insert(item.id) }
            } else {
                selection = [item.id]
            }
            selectionAnchor = item.id
        }
    }

    private func togglePin(_ entry: TrayEntry) {
        if syncNotchTray { shelfStore.togglePin(entry.path) }
        else if let uuid = UUID(uuidString: entry.id) { tray.togglePin(id: uuid) }
    }

    private func removeEntry(_ entry: TrayEntry) {
        if syncNotchTray { shelfStore.remove(entry.path) }
        else if let uuid = UUID(uuidString: entry.id) { tray.remove(id: uuid) }
    }

    private func transformChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(accentColor.opacity(isBusy ? 0.12 : 0.28)))
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            if !syncNotchTray { tray.add(urls: panel.urls) }
            shelfStore.stash(paths: panel.urls.map(\.path))
        }
    }

    private enum TransformKind { case zip, resize, pdf }

    private func runTransform(_ kind: TransformKind) {
        let urls = entries.map(\.url)
        guard !urls.isEmpty, !isBusy else { return }
        isBusy = true
        statusText = "Working…"
        Task {
            do {
                let output: URL = try await Task.detached(priority: .userInitiated) {
                    switch kind {
                    case .zip:
                        return try FileTransformEngine.zipFiles(urls)
                    case .resize:
                        guard let img = urls.first(where: { FileTransformPlan.canRemoveBackground(for: $0) }) else {
                            throw FileTransformEngine.TransformError.unreadableSource
                        }
                        return try FileTransformEngine.resizeImage(at: img)
                    case .pdf:
                        return try FileTransformEngine.mergePDFs(urls)
                    }
                }.value
                if !syncNotchTray { tray.add(urls: [output]) }
                shelfStore.stash(paths: [output.path])
                statusText = output.lastPathComponent
            } catch {
                statusText = "Failed"
                NSSound.beep()
            }
            isBusy = false
        }
    }
}

private func cardTitle(_ symbol: String, _ title: Text) -> some View {
    HStack(spacing: 5) {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
        title.font(.system(size: 11, weight: .semibold))
        Spacer(minLength: 0)
    }
    .foregroundStyle(.white.opacity(0.6))
}

private func smallButton(_ symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color.white.opacity(0.14)))
    }
    .buttonStyle(.plain)
}

private func chip(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(verbatim: title).font(.system(size: 9.5, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 5).padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.14)))
    }
    .buttonStyle(.plain)
}

// MARK: Focus & timers

struct NotchFocusCard: View {
    @ObservedObject var focus: FocusTimerController
    @ObservedObject var timer: CountdownTimerController

    private var phaseLabel: String {
        switch focus.model.phase {
        case .focus: return "FOCUS"
        case .shortBreak: return "BREAK"
        case .longBreak: return "REST"
        }
    }

    private var phaseSymbol: String {
        switch focus.model.phase {
        case .focus: return "bolt.fill"
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "moon.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "brain.head.profile").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("Focus").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: phaseSymbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(focus.model.isRunning ? .orange : .white.opacity(0.65))
                    .frame(width: 18, height: 16)
                    .background(Capsule().fill((focus.model.isRunning ? Color.orange : Color.white).opacity(0.16)))
                    .accessibilityLabel(Text(verbatim: phaseLabel))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: NotchLayoutSpec.clockText(Double(focus.model.remaining)))
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
                if timer.model.isRunning {
                    Text(verbatim: NotchLayoutSpec.clockText(Double(timer.model.remaining)))
                        .font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.cyan)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    transport
                    Spacer(minLength: 0)
                    cycleProgress
                }
                VStack(alignment: .leading, spacing: 4) {
                    transport
                    cycleProgress
                }
            }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    timerPresets
                }
                Menu {
                    timerPresets
                } label: {
                    Text("Timer").lineLimit(1)
                }
                .controlSize(.small)
            }
        }
        .foregroundStyle(.white)
    }

    private var transport: some View {
        HStack(spacing: 4) {
            smallButton(focus.model.isRunning ? "pause.fill" : "play.fill") { focus.toggle() }
            smallButton("forward.end.fill") { focus.skip() }
            smallButton("arrow.counterclockwise") { focus.reset() }
        }
    }

    private var cycleProgress: some View {
        HStack(spacing: 3) {
            ForEach(0..<FocusTimerModel.cycleLength, id: \.self) { index in
                Circle()
                    .fill(index < focus.model.completedInCycle ? Color.orange : Color.white.opacity(0.2))
                    .frame(width: 4, height: 4)
            }
        }
    }

    private var timerPresets: some View {
        ForEach([5, 15, 25], id: \.self) { minutes in
            chip("\(minutes)m") { timer.set(seconds: minutes * 60); timer.toggle() }
        }
    }
}

// MARK: Clipboard + quick note

struct NotchClipboardCard: View {
    @ObservedObject var clipboard: ClipboardMonitor
    @ObservedObject var tasks: TasksController
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("Clipboard").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 0)
                if clipboard.isRecording {
                    Text(verbatim: "\(clipboard.history.entries.count) clips")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            if !clipboard.isRecording {
                chip(String(localized: "Turn On Clipboard History")) { clipboard.setRecording(true) }
            } else if clipboard.history.entries.isEmpty {
                Text("Nothing copied yet").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            } else {
                ForEach(Array(clipboard.history.entries.prefix(3))) { entry in
                    Button { clipboard.copy(entry) } label: {
                        Text(verbatim: entry.text.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 11)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            TextField(String(localized: "Quick note"), text: $note, onCommit: {
                let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                tasks.add(text)
                note = ""
            })
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))
        }
        .foregroundStyle(.white)
    }
}

// MARK: System

struct NotchSystemCard: View {
    @ObservedObject var monitor: SystemMonitorController
    @ObservedObject private var keyGuard = KeyGuardService.shared
    @AppStorage(WeatherUnits.temperatureKey) private var tempUnit: TemperatureUnit = .celsius

    var body: some View {
        let snap = monitor.snapshot
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "gauge.medium").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("System").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                if let wx = WeatherPanelHost.service?.currentState,
                   wx.cityName != WeatherState.empty.cityName,
                   wx.conditionText != WeatherState.empty.conditionText {
                    HStack(spacing: 3) {
                        Image(systemName: wx.symbolName)
                            .font(.system(size: 10))
                            .foregroundStyle(.yellow)
                        Text(verbatim: WeatherUnits.degrees(wx.temperatureCelsius, tempUnit))
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                    .fixedSize()
                }
            }
            meter("cpu", Text("CPU"), snap.cpu)
            meter("memorychip", Text(verbatim: "RAM"), snap.memory.fraction)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    keysChip
                    chip("Shortcuts") {
                        ShortcutCheatSheetService.shared.toggle(pinned: true)
                    }
                }
                HStack(spacing: 6) {
                    keysChip
                    Button {
                        ShortcutCheatSheetService.shared.toggle(pinned: true)
                    } label: {
                        Image(systemName: "command")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 26, height: 20)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Shortcuts"))
                    .accessibilityLabel(Text("Shortcuts"))
                }
            }
        }
        .foregroundStyle(.white)
        .onAppear { monitor.acquire() }
        .onDisappear { monitor.release() }
    }

    private var keysChip: some View {
        chip(keyGuard.isVisualizerEnabled ? "Keys On" : "Keys") {
            if !keyGuard.isVisualizerEnabled, !KeyGuardService.hasPermission {
                KeyGuardService.requestPermission()
            }
            keyGuard.setVisualizer(!keyGuard.isVisualizerEnabled)
        }
    }

    private func meter(_ symbol: String, _ title: Text, _ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10))
                title.font(.system(size: 11))
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Text(verbatim: SystemMonitorFormat.percent(fraction))
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .fixedSize()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.15))
                    Capsule().fill(fraction > 0.85 ? Color.orange : Color.white).frame(width: geo.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 4)
        }
    }
}

/// Maps a vertical wheel or trackpad scroll over the shelf to sideways movement, like pulling a tape.
/// Clicks and horizontal swipes fall through untouched. The settings switch is the gate, and the
/// shipped fullscreen policy blocks the mapping while a fullscreen window is up.
private struct ShelfTapeWheelBridge: View {
    let enabled: Bool

    var body: some View {
        WheelScrollInterceptorRepresentable(resolve: { input, overflow in
            let context = FollowUpTapeModel.context(missionControl: MissionControlSession.shared.isOpen)
            guard let step = FollowUpTapeModel.step(enabled: enabled, context: context,
                                                    input: input, overflow: overflow) else { return .ignore }
            return .scrollStrip(by: step)
        })
    }
}

/// Phase 9.2 / Tear-Off — Floating Shelf Basket panel bound to the shared `ShelfStore` so files can
/// be dragged across Spaces and docked back into the notch shelf on close.
// INPUT-HYGIENE: INTERACTIVE
@MainActor
final class ShelfBasketWindowController: NSObject, NSWindowDelegate {
    static let shared = ShelfBasketWindowController()
    private var window: NSPanel?
    private let presenter = UUID()
    private(set) var handoff = PresenterHandoffStack()

    func show() {
        if window == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 220),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            w.title = String(localized: "Shelf Basket")
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.hidesOnDeactivate = false
            w.backgroundColor = NSColor(white: SideDeckGraphite.panel, alpha: 0.96)
            w.contentView = NSHostingView(rootView: VStack(spacing: 4) {
                HStack {
                    Spacer()
                    Button { [weak self] in self?.dockBack() } label: {
                        Label("Dock Back", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                DroppyFileTrayView(accentColor: .accentColor, expanded: true, isDropTargeted: false, isFloatingBasket: true)
            }
            .padding(8)
            .preferredColorScheme(.dark))
            w.setFrameAutosaveName("KatiKatiShelfBasket")
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        handoff.present(presenter, takeOver: true)
    }

    func hide() {
        window?.orderOut(nil)
        handoff.dismiss(presenter)
    }

    func dockBack() {
        hide()
        AppDelegate.shared?.openNotchPage(.shelf)
    }

    func windowWillClose(_ notification: Notification) {
        handoff.dismiss(presenter)
    }
}
