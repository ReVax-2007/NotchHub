import SwiftUI

struct MenuBarTabView: View {
    let collapse: () -> Void
    var focusSearch = false
    @Environment(MenuBarManager.self) private var manager
    @State private var query = ""
    @State private var selected: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        Group {
            if !manager.isTrusted {
                Card {
                    VStack(spacing: 10) {
                        EmptyStateLabel(symbol: "lock.shield",
                                        text: "NotchHub needs Accessibility access to collect your menu bar items here.")
                        Button("Grant Accessibility Access") { manager.requestAccessibility() }
                            .controlSize(.small)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    toolbar
                    if let error = manager.lastError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(UsageLevel.warning.color)
                            Text(error).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                            Spacer()
                            IconButton(symbol: "xmark", label: "Dismiss", size: 10) { manager.lastError = nil }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(UsageLevel.warning.color.opacity(0.12)))
                    }
                    ScrollViewReader { scroller in
                        ScrollView(showsIndicators: false) {
                            MenuBarGrid(items: filtered, selected: selected) { item in
                                press(item)
                            } move: { item, section in
                                Task { await manager.move(item, to: section) }
                            }
                            .padding(.vertical, 6)
                        }
                        .onChange(of: selected) { _, id in
                            if let id { withAnimation(.easeOut(duration: 0.15)) { scroller.scrollTo(id) } }
                        }
                    }
                    // Fade rows into the edges instead of cutting them off.
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                                 .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                }
            }
        }
        .task { await manager.refreshIfNeeded() }
    }

    private func press(_ item: MenuBarItem) {
        collapse()
        Task { await manager.press(item) }
    }

    /// Arrow keys move the highlight; typing selects the top match, so Return opens it.
    private func navigate(_ direction: GridNavigation.Direction) -> KeyPress.Result {
        let sections = MenuBarGrid.sections(filtered).map { $0.items.map(\.id) }
        selected = GridNavigation.step(sections, from: selected, direction, columns: MenuBarGrid.columnCount)
        return .handled
    }

    private var filtered: [MenuBarItem] {
        guard !query.isEmpty else { return manager.items }
        return manager.items.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) || $0.appName.localizedCaseInsensitiveContains(query)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 12))
                    .focused($searchFocused)
                    .onAppear { if focusSearch { searchFocused = true } }
                    .onChange(of: query) { _, _ in selected = MenuBarGrid.sections(filtered).first?.items.first?.id }
                    .onSubmit {
                        if let item = filtered.first(where: { $0.id == selected }) ?? (query.isEmpty ? nil : filtered.first) { press(item) }
                    }
                    .onKeyPress(.leftArrow) { navigate(.left) }
                    .onKeyPress(.rightArrow) { navigate(.right) }
                    .onKeyPress(.upArrow) { navigate(.up) }
                    .onKeyPress(.downArrow) { navigate(.down) }
            }
            .padding(.horizontal, 10).frame(width: 220, height: 28)
            .background(Capsule().fill(Color.white.opacity(0.07)))

            Spacer()

            if manager.isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Moving… keep the mouse still").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
            }
            if !manager.hasTuckedAll, manager.tuckableCount > 0 {
                PillButton(title: manager.isBusy ? "Tucking…" : "Tuck \(manager.tuckableCount) into notch",
                           symbol: "arrow.up.to.line", prominent: true) {
                    Task { await manager.tuckAllIntoNotch() }
                }
                .disabled(manager.isBusy)
                .help("Hide every menu bar item except Control Center and the clock. Right-click an item to keep it in the menu bar.")
            }
            PillButton(title: manager.isHidingSection ? "Hidden" : "Showing",
                       symbol: manager.isHidingSection ? "eye.slash" : "eye") {
                manager.setHiding(!manager.isHidingSection)
            }
            .help(manager.isHidingSection ? "Show hidden items in the menu bar" : "Hide them again")
            // macOS 27 has no item windows to capture, so app icons stand in.
            if !manager.canCaptureScreen, !MenuBarManager.usesMenuBarAgent {
                IconButton(symbol: "photo", label: "Show real menu bar icons (needs Screen Recording)") { manager.requestScreenCapture() }
            }
            LayoutsMenu()
            IconButton(symbol: "arrow.clockwise", label: "Rescan menu bar") { Task { await manager.refresh() } }
        }
    }
}

/// Save the current arrangement under a name, and switch back to it later.
private struct LayoutsMenu: View {
    @Environment(MenuBarManager.self) private var manager
    @State private var layouts = MenuBarLayouts.load()

    var body: some View {
        Menu {
            if layouts.isEmpty {
                Text("No saved layouts")
            }
            ForEach(layouts.keys.sorted(), id: \.self) { name in
                Button(name) { Task { await manager.apply(layout: name) } }
            }
            Divider()
            Button("Save Current Layout…") { save() }
            if !layouts.isEmpty {
                Menu("Delete") {
                    ForEach(layouts.keys.sorted(), id: \.self) { name in
                        Button(name) {
                            layouts[name] = nil
                            MenuBarLayouts.save(layouts)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "square.stack.3d.up").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(manager.isBusy)
        .help("Saved menu bar layouts")
        .accessibilityLabel("Menu bar layouts")
        .onAppear { layouts = MenuBarLayouts.load() }
    }

    private func save() {
        let alert = NSAlert()
        alert.messageText = "Save Menu Bar Layout"
        alert.informativeText = "Saves which items are in the menu bar, in the notch and always hidden. Choose it later to put them back."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Layout name, like Presenting"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        layouts[name] = MenuBarLayouts.snapshot(manager.items)
        MenuBarLayouts.save(layouts)
    }
}

/// Menu bar items as an app grid: tucked-away items first, then what's still in the bar.
struct MenuBarGrid: View {
    let items: [MenuBarItem]
    var selected: String? = nil
    let press: (MenuBarItem) -> Void
    let move: (MenuBarItem, MenuBarSection) -> Void

    private static let minimumTile: CGFloat = 78, spacing: CGFloat = 8
    private let columns = [GridItem(.adaptive(minimum: minimumTile, maximum: 90), spacing: spacing)]
    /// Tiles per row in the tray: the adaptive grid fits as many minimum-width tiles as it can.
    static let columnCount = Int((NotchViewModel.expandedSize.width - 72 + spacing) / (minimumTile + spacing))

    /// The grid's sections in display order, empty ones left out.
    static func sections(_ items: [MenuBarItem]) -> [(title: String, items: [MenuBarItem])] {
        [("In the notch", MenuBarSection.notch), ("In the menu bar", .menuBar), ("Always hidden", .alwaysHidden)]
            .map { title, section in (title, items.filter { $0.section == section }) }
            .filter { !$0.items.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.sections(items), id: \.title) { section($0.title, $0.items) }
            if items.isEmpty {
                EmptyStateLabel(symbol: "menubar.rectangle", text: "No menu bar items found").frame(height: 120)
            }
        }
    }

    private func section(_ title: String, _ items: [MenuBarItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "\(title) · \(items.count)")
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    MenuBarItemTile(item: item, isSelected: item.id == selected) { press(item) } move: { move(item, $0) }
                        .id(item.id)
                }
            }
        }
    }
}

private struct MenuBarItemTile: View {
    let item: MenuBarItem
    var isSelected = false
    let press: () -> Void
    let move: (MenuBarSection) -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            VStack(spacing: 6) {
                logo
                    .frame(width: 40, height: 40)
                    .scaleEffect(hovering ? 1.08 : 1)
                    .overlay(alignment: .topTrailing) {
                        if item.placement == .behindNotch {
                            Circle().fill(UsageLevel.warning.color).frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color.black, lineWidth: 1.5)).offset(x: 2, y: -2)
                        }
                    }
                Text(item.displayName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(hovering ? 1 : 0.78))
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.vertical, 8).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(hovering || isSelected ? 0.08 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(isSelected ? 0.35 : 0), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .help("\(item.title.isEmpty ? item.appName : item.title)\(item.placement == .behindNotch ? " — behind the camera notch" : "")")
        .accessibilityLabel(item.displayName)
        .accessibilityActions {
            if item.isMovable {
                if item.section != .menuBar { Button("Keep in Menu Bar") { move(.menuBar) } }
                if item.section != .notch { Button("Tuck into Notch") { move(.notch) } }
                if MenuBarManager.supportsAlwaysHidden, item.section != .alwaysHidden { Button("Always Hide") { move(.alwaysHidden) } }
            }
        }
        .contextMenu {
            if item.isMovable {
                if item.section != .menuBar { Button("Keep in Menu Bar") { move(.menuBar) } }
                if item.section != .notch { Button("Tuck into Notch") { move(.notch) } }
                if MenuBarManager.supportsAlwaysHidden, item.section != .alwaysHidden { Button("Always Hide") { move(.alwaysHidden) } }
            } else {
                Text("macOS keeps this item in the menu bar")
            }
        }
    }

    /// Third-party items show their app's icon; Apple's modules show their real glyph when
    /// Screen Recording is allowed, else a matching SF Symbol.
    @ViewBuilder private var logo: some View {
        if !item.isSystem, let icon = item.appIcon {
            Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.1))
                if let image = item.image {
                    Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(7)
                } else {
                    Image(systemName: MenuBarNaming.symbol(forSystemTitle: item.title))
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                }
            }
        }
    }
}
