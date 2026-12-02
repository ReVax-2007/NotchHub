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
    private let columns = [GridItem(.adaptive(minimum: 46, maximum: 52), spacing: 6)]

    var body: some View {
        Card {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Pinned")
                    grid(store.pinnedEntries)
                    SectionLabel(text: "Running · ⌘-click to quit").padding(.top, 4)
                    grid(store.runningEntries)
                }
            }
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
