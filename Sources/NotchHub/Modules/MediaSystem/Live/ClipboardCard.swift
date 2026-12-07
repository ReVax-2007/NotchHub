import SwiftUI

struct ClipboardCard: View {
    @Environment(ClipboardService.self) private var clipboard
    @State private var showNotes = false
    @State private var query = ""

    var body: some View {
        @Bindable var clipboard = clipboard
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $showNotes) {
                    Text("Clipboard").tag(false)
                    Text("Notes").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)

                if showNotes {
                    TextEditor(text: $clipboard.scratchpad)
                        .font(.system(size: 12)).scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            if clipboard.scratchpad.isEmpty {
                                Text("Quick note — cleared when NotchHub quits")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.3)).padding(.leading, 5).allowsHitTesting(false)
                            }
                        }
                } else if clipboard.entries.isEmpty && clipboard.pinned.isEmpty {
                    EmptyStateLabel(symbol: "doc.on.clipboard", text: "Copied text and images show up here")
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                        TextField("Search clipboard", text: $query).textFieldStyle(.plain).font(.system(size: 11))
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                    let found = clipboard.search(query)
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(found.pinned) { ClipRow(entry: $0, isPinned: true) }
                            ForEach(found.recent) { ClipRow(entry: $0, isPinned: false) }
                            if found.pinned.isEmpty && found.recent.isEmpty {
                                Text("Nothing matches").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).padding(.top, 6)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let entry: ClipEntry
    let isPinned: Bool
    @Environment(ClipboardService.self) private var clipboard
    @State private var hovering = false

    var body: some View {
        Button { clipboard.copy(entry) } label: {
            HStack(spacing: 8) {
                switch entry.content {
                case .text(let s):
                    Text(s.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 11)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                case .image(let image, _, _, _):
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(height: 28)
                    Spacer()
                case .files(let urls):
                    Image(nsImage: NSWorkspace.shared.icon(forFile: urls[0].path)).resizable().frame(width: 18, height: 18)
                    Text(urls.count == 1 ? urls[0].lastPathComponent : "\(urls[0].lastPathComponent) + \(urls.count - 1) more")
                        .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .help("Copy again")
        .overlay(alignment: .topTrailing) {
            if isPinned {
                Image(systemName: "pin.fill").font(.system(size: 7)).foregroundStyle(.white.opacity(0.45)).padding(4)
                    .accessibilityLabel("Pinned")
            }
        }
        .contextMenu {
            if isPinned {
                Button("Unpin") { clipboard.unpin(entry) }
            } else {
                if ClipPins.canPin(entry.content) { Button("Pin") { clipboard.pin(entry) } }
                Button("Remove") { clipboard.remove(entry) }
            }
        }
    }
}
