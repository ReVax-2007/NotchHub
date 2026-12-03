import SwiftUI
import UniformTypeIdentifiers

struct AppsTabView: View {
    @Environment(AppShelfStore.self) private var store

    var body: some View {
        HStack(spacing: 10) {
            AppGridCard().frame(maxWidth: .infinity)
            FileShelfCard().frame(width: 260)
        }
        .onAppear { store.followMovedFiles() }
    }
}

private struct AppGridCard: View {
    @Environment(AppShelfStore.self) private var store
    @State private var linkTargeted = false
    private let columns = [GridItem(.adaptive(minimum: 46, maximum: 52), spacing: 6)]

    var body: some View {
        Card {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Pinned")
                    grid(store.pinnedEntries)
                    SectionLabel(text: "Sites · drag a link here to pin it").padding(.top, 4)
                    SiteGrid(sites: store.sites, columns: columns)
                    SectionLabel(text: "Running · ⌘-click to quit").padding(.top, 4)
                    grid(store.runningEntries)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(linkTargeted ? 0.35 : 0)))
        // Links dragged from a browser's address bar or a page. Files dropped here still go to the shelf.
        .onDrop(of: [.url], isTargeted: $linkTargeted) { providers in
            for provider in providers where provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if url.isFileURL { store.addFiles([url]) } else { store.sites.add(url.absoluteString) }
                    }
                }
            }
            return true
        }
    }

    private func grid(_ entries: [AppEntry]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                AppTile(entry: entry) {
                    if NSEvent.modifierFlags.contains(.command) { store.quit(entry) } else { store.open(entry) }
                }
                .contextMenu {
                    Button(entry.isPinned ? "Unpin" : "Pin") { store.togglePin(entry) }
                    if entry.running != nil { Button("Quit") { store.quit(entry) } }
                }
            }
        }
    }
}

/// Pinned websites: a click opens the site in the default browser.
private struct SiteGrid: View {
    let sites: PinnedSites
    let columns: [GridItem]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(sites.sites) { site in
                SiteTile(site: site, icon: sites.icon(for: site)) { sites.open(site) }
                    .contextMenu {
                        Button("Open") { sites.open(site) }
                        Button("Copy Link") { sites.copyLink(site) }
                        Button("Rename…") { SitePrompt.rename(site, in: sites) }
                        Divider()
                        Button("Move Left") { sites.move(site, by: -1) }
                        Button("Move Right") { sites.move(site, by: 1) }
                        Divider()
                        Button("Unpin") { sites.remove(site) }
                    }
            }
            AddSiteTile { SitePrompt.add(to: sites) }
        }
    }
}

private struct SiteTile: View {
    let site: PinnedSite
    let icon: NSImage?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else {
                        // Until the icon arrives, or for sites without one: the name's first letter.
                        Text(site.title.prefix(1).uppercased())
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Monogram.color(for: site.title))
                    }
                }
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .scaleEffect(hovering ? 1.06 : 1)
                Text(site.title).font(.system(size: 8.5)).lineLimit(1).foregroundStyle(.white.opacity(0.7))
            }
            .frame(width: 46, height: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.08 : 0)))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("\(site.title)\n\(site.url.absoluteString)")
        .accessibilityLabel("\(site.title), website")
    }
}

private struct AddSiteTile: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 0.9 : 0.45))
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(.white.opacity(hovering ? 0.5 : 0.2)))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .help("Pin a website")
        .accessibilityLabel("Pin a website")
    }
}

enum Monogram {
    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red]

    /// The same name always gets the same colour.
    static func color(for name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count].opacity(0.85)
    }
}

/// Small AppKit prompts, like the menu bar layout's Save prompt.
@MainActor
enum SitePrompt {
    static func add(to sites: PinnedSites) {
        let address = field("Address, like github.com", width: 280)
        let name = field("Name (optional)", width: 280)
        // A link on the clipboard is usually the one you want.
        if let copied = NSPasteboard.general.string(forType: .string), PinnedSite.url(from: copied) != nil {
            address.stringValue = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let stack = NSStackView(views: [address, name])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: 56)
        var message = "Opens in your default browser from the Apps tab."
        while true {
            let alert = NSAlert()
            alert.messageText = "Pin a Website"
            alert.informativeText = message
            alert.accessoryView = stack
            alert.addButton(withTitle: "Pin")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = address
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if sites.add(address.stringValue, title: name.stringValue) { return }
            message = "“\(address.stringValue)” isn't a web address. Try something like github.com or https://example.com/page."
        }
    }

    static func rename(_ site: PinnedSite, in sites: PinnedSites) {
        let name = field("Name", width: 240)
        name.stringValue = site.title
        let alert = NSAlert()
        alert.messageText = "Rename \(site.title)"
        alert.accessoryView = name
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        sites.rename(site, to: name.stringValue)
    }

    private static func field(_ placeholder: String, width: CGFloat) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        field.placeholderString = placeholder
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }
}

private struct AppTile: View {
    let entry: AppEntry
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(nsImage: entry.icon).resizable().frame(width: 34, height: 34)
                    .scaleEffect(hovering ? 1.06 : 1)
                Circle()
                    .fill(entry.isActive ? Color.white : Color.white.opacity(entry.running != nil ? 0.45 : 0))
                    .frame(width: 4, height: 4)
            }
            .frame(width: 46, height: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.08 : 0)))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(entry.name)
        .accessibilityLabel("\(entry.name)\(entry.running != nil ? ", running" : "")")
    }
}

/// Temporary holding tray: drop files in, drag them out to any app, or AirDrop them.
private struct FileShelfCard: View {
    @Environment(AppShelfStore.self) private var store
    @State private var targeted = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel(text: "Shelf · \(store.files.count)")
                    Spacer()
                    if !store.files.isEmpty {
                        IconButton(symbol: "airplayaudio", label: "AirDrop all", size: 11) { store.airDrop(store.files) }
                        IconButton(symbol: "archivebox", label: "Compress all", size: 11) { store.compress(store.files) }
                        IconButton(symbol: "xmark", label: "Clear shelf", size: 11) { store.clearShelf() }
                    }
                }
                if store.files.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 20))
                        Text("Drop files here, or drag them to the top of the screen")
                            .font(.system(size: 11)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white.opacity(targeted ? 0.9 : 0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.white.opacity(targeted ? 0.6 : 0.2)))
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], spacing: 6) {
                            ForEach(store.files, id: \.self) { FileTile(url: $0) }
                        }
                    }
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(targeted ? 0.35 : 0)))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadFileURLs(providers) { store.addFiles($0) }
            return true
        }
    }
}

private struct FileTile: View {
    let url: URL
    @Environment(AppShelfStore.self) private var store
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
            Text(url.lastPathComponent).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.white.opacity(0.8))
        }
        .frame(width: 64, height: 58)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0.04)))
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .help(url.path)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("AirDrop") { store.airDrop([url]) }
            Button("Compress") { store.compress([url]) }
            Button("Copy Path") { store.copyPaths([url]) }
            Divider()
            Button("Remove from Shelf") { store.remove(url) }
        }
    }
}
