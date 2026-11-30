import SwiftUI

extension SettingsTab {
    var hueColor: Color { Color(red: hue.red, green: hue.green, blue: hue.blue) }
}

/// The Settings window's only navigation (macOS System Settings style): search first, then one row
/// per section with a hue-coloured icon. Icons-only when the window is narrow or the user collapses it.
struct SettingsSidebar: View {
    @ObservedObject var tabState: SettingsTabState
    let isCompact: Bool
    @Binding var forcedCompact: Bool
    /// Bumped by the shell (⌘F) to put the cursor in the search field.
    var focusSearch = 0

    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var isToggleHovered = false
    @State private var hoveredTab: SettingsTab?
    @State private var expandedGroups: Set<SettingsGroup> = [.system]
    @State private var showCompactSearch = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var results: [SettingsSearchIndex.Result] {
        SettingsSearchIndex.results(for: query)
    }

    var body: some View {
        VStack(spacing: 6) {
            topBar

            if !isCompact {
                searchField
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCompact {
                        ForEach(SettingsGroup.allCases) { group in
                            if isCompact {
                                compactGroup(group)
                            } else {
                                DisclosureGroup(isExpanded: Binding(
                                    get: { expandedGroups.contains(group) },
                                    set: { expanded in
                                        if expanded { expandedGroups.insert(group) }
                                        else { expandedGroups.remove(group) }
                                    }
                                )) {
                                    ForEach(group.tabs, id: \.self) { row($0) }
                                } label: {
                                    Text(group.title).font(.callout.weight(.semibold))
                                        .accessibilityAddTraits(.isHeader)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    } else {
                        searchResults
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
            }
        }
        .padding(.top, 0)
        .onChange(of: focusSearch) { _ in
            if isCompact { showCompactSearch = true } else { searchFocused = true }
        }
        .onChange(of: tabState.selected, initial: true) { _, tab in
            if let group = SettingsGroup.allCases.first(where: { $0.tabs.contains(tab) }) {
                expandedGroups.insert(group)
            }
        }
        .frame(width: isCompact ? SettingsMetrics.sidebarCollapsedWidth : SettingsMetrics.sidebarWidth)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private var topBar: some View {
        if isCompact {
            VStack(spacing: 4) {
                // Reserves top space for macOS traffic lights in fullSizeContentView
                Color.clear.frame(height: 32)
                toggleButton
                Button { showCompactSearch.toggle() } label: {
                    Image(systemName: "magnifyingglass").frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Search settings"))
                .popover(isPresented: $showCompactSearch, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 8) {
                        searchField
                        if !query.isEmpty {
                            ScrollView {
                                VStack(alignment: .leading) {
                                    searchResults
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 200)
                        }
                    }
                    .padding(12)
                    .frame(width: 280)
                    .onAppear { searchFocused = true }
                }
            }
            .padding(.top, 4)
        } else {
            HStack(spacing: 0) {
                // 72pt reserves safe clearance for the macOS window close/minimize/zoom buttons
                Spacer().frame(width: 72)
                Spacer()
                toggleButton
            }
            .padding(.trailing, 10)
            .frame(height: 38)
        }
    }

    private var toggleButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { forcedCompact.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isToggleHovered ? Color.primary : Color.secondary)
                .frame(width: 28, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isToggleHovered ? 0.09 : 0))
                )
        }
        .buttonStyle(.plain)
        .help(Text("Collapse or expand the sidebar"))
        .accessibilityLabel(Text("Toggle sidebar"))
        .onHover { isToggleHovered = $0 }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(searchFocused ? Color.accentColor : Color.secondary)

            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
                .onSubmit { if let first = results.first { open(first) } }
                .accessibilityLabel(Text("Search settings"))

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(Text("Clear search"))
                .accessibilityLabel(Text("Clear search"))
            } else {
                Text(verbatim: "⌘F")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(searchFocused ? 0.09 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searchFocused ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .padding(.horizontal, 10)
    }

    private func open(_ tab: SettingsTab) {
        tabState.findQuery = ""
        tabState.selected = tab
        showCompactSearch = false
    }

    private func open(_ result: SettingsSearchIndex.Result) {
        open(result.tab)
        if let section = result.section { tabState.subsections[result.tab] = section }
        tabState.findQuery = result.row ?? ""
    }

    @ViewBuilder
    private var searchResults: some View {
        let matches = results
        ForEach(matches) { result in
            Button { open(result) } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: result.tab.symbolName).foregroundStyle(.secondary).frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title).font(.callout)
                        if result.row != nil { Text(result.tab.title).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(result.title)
        }
        if matches.isEmpty {
            Text("No matching section").font(.callout).foregroundStyle(.secondary).padding(.top, 12)
        }
    }

    private func compactGroup(_ group: SettingsGroup) -> some View {
        Menu {
            ForEach(group.tabs, id: \.self) { tab in
                Button(tab.title) {
                    query = ""
                    open(tab)
                }
            }
        } label: {
            Image(systemName: group.tabs.first?.symbolName ?? "gearshape")
                .foregroundStyle(group.tabs.contains(tabState.selected) ? Color.accentColor : Color.primary)
                .frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(group.title)
        .accessibilityLabel(group.title)
    }

    private func row(_ tab: SettingsTab) -> some View {
        let selected = tabState.selected == tab
        let isPill = selected && !isCompact
        let isHovered = hoveredTab == tab && !selected

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) { open(tab) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(isPill ? AnyShapeStyle(Color.white.opacity(0.24)) : AnyShapeStyle(tab.hueColor.gradient))
                    )
                    .shadow(color: isPill ? tab.hueColor.opacity(0.35) : .clear, radius: 3, x: 0, y: 1)

                if !isCompact {
                    Text(tab.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .white : Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, isCompact ? 0 : 8)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: isCompact ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? tab.hueColor : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isPill ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.75)
            )
            .shadow(color: isPill ? tab.hueColor.opacity(0.32) : .clear, radius: 5, x: 0, y: 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(tab.title))
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { isHovered in
            if isHovered {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
    }
}
