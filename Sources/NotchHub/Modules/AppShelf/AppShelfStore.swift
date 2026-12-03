import AppKit

struct AppEntry: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let bundleURL: URL?
    let running: NSRunningApplication?
    let isPinned: Bool

    var isActive: Bool { running?.isActive ?? false }
}

/// Pinned apps and sites, running GUI apps and the file shelf. Pins and shelf survive relaunches.
@MainActor @Observable
final class AppShelfStore {
    let sites = PinnedSites()
    private(set) var running: [NSRunningApplication] = []
    private(set) var pinnedIDs: [String]
    private(set) var files: [URL] = []

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Each shelf file's bookmark from when it was added: it still finds the file after a move,
    /// where a bookmark made later from the old path would not.
    @ObservationIgnored private var bookmarks: [URL: Data] = [:]

    init() {
        pinnedIDs = UserDefaults.standard.stringArray(forKey: SettingsKey.pinnedApps)
            ?? ["com.apple.finder", "com.apple.Terminal", "com.apple.Safari"]
        let shelf = Self.loadShelf()
        files = shelf.map(\.url)
        bookmarks = Dictionary(shelf.map { ($0.url, $0.bookmark) }, uniquingKeysWith: { first, _ in first })
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    private func refreshRunning() {
        running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    // MARK: Apps

    var pinnedEntries: [AppEntry] {
        pinnedIDs.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return AppEntry(id: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                            icon: NSWorkspace.shared.icon(forFile: url.path), bundleURL: url,
                            running: running.first { $0.bundleIdentifier == id }, isPinned: true)
        }
    }

    var runningEntries: [AppEntry] {
        running.filter { app in !pinnedIDs.contains { $0 == app.bundleIdentifier } }.map { app in
            AppEntry(id: app.bundleIdentifier ?? "pid-\(app.processIdentifier)", name: app.localizedName ?? "App",
                     icon: app.icon ?? NSWorkspace.shared.icon(for: .application), bundleURL: app.bundleURL,
                     running: app, isPinned: false)
        }
    }

    func open(_ entry: AppEntry) {
        if let app = entry.running {
            app.activate()
        } else if let url = entry.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func quit(_ entry: AppEntry) {
        entry.running?.terminate()
    }

    func togglePin(_ entry: AppEntry) {
        guard let id = entry.running?.bundleIdentifier ?? (entry.isPinned ? entry.id : nil) else { return }
        if let i = pinnedIDs.firstIndex(of: id) { pinnedIDs.remove(at: i) } else { pinnedIDs.append(id) }
        UserDefaults.standard.set(pinnedIDs, forKey: SettingsKey.pinnedApps)
    }

    // MARK: File shelf

    func addFiles(_ urls: [URL]) {
        for url in urls where !files.contains(url) {
            files.append(url)
            bookmarks[url] = try? url.bookmarkData()
        }
        saveShelf()
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        saveShelf()
    }

    func clearShelf() {
        files.removeAll()
        saveShelf()
    }

    func airDrop(_ urls: [URL]) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
    }

    func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    /// Zips the files next to the first one, the way Finder's Compress does, and puts the archive
    /// on the shelf.
    func compress(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let archive = Self.archiveURL(for: urls) { FileManager.default.fileExists(atPath: $0.path) }
        Task {
            guard await Self.zip(urls, to: archive) else { return }
            addFiles([archive])
            NSWorkspace.shared.activateFileViewerSelecting([archive])
        }
    }

    /// "Report.pdf" → "Report.zip", several files → "Archive.zip", then "Archive 2.zip" and so on
    /// when that name is taken.
    static func archiveURL(for urls: [URL], exists: (URL) -> Bool) -> URL {
        let folder = urls[0].deletingLastPathComponent()
        let base = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "Archive"
        var candidate = folder.appending(path: "\(base).zip")
        var n = 2
        while exists(candidate) {
            candidate = folder.appending(path: "\(base) \(n).zip")
            n += 1
        }
        return candidate
    }

    private static func zip(_ urls: [URL], to archive: URL) async -> Bool {
        if urls.count == 1 {
            return await Shell.status("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, archive.path]) == 0
        }
        // ditto takes one source: gather the files (APFS clones, so no real copying) in a folder
        // and zip its contents, which puts them at the top of the archive as Finder does.
        let staging = FileManager.default.temporaryDirectory.appending(path: "NotchHub-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for url in urls { try FileManager.default.copyItem(at: url, to: staging.appending(path: url.lastPathComponent)) }
        } catch { return false }
        return await Shell.status("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", staging.path, archive.path]) == 0
    }

    /// Points shelf entries at where their files are now; drops ones that were deleted.
    func followMovedFiles() {
        var changed = false
        files = files.compactMap { url in
            guard let bookmark = bookmarks[url] else { return url }
            var stale = false
            guard let current = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: current.path) else { changed = true; return nil }
            if current != url {
                bookmarks[current] = stale ? (try? current.bookmarkData()) ?? bookmark : bookmark
                changed = true
            }
            return current
        }
        if changed { saveShelf() }
    }

    /// Bookmarks rather than paths, so a stashed file that gets moved or renamed is still found.
    private func saveShelf() {
        let data = files.compactMap { bookmarks[$0] ?? (try? $0.bookmarkData()) }
        UserDefaults.standard.set(data, forKey: SettingsKey.shelfBookmarks)
    }

    private static func loadShelf() -> [(url: URL, bookmark: Data)] {
        let data = UserDefaults.standard.array(forKey: SettingsKey.shelfBookmarks) as? [Data] ?? []
        return data.compactMap { bookmark in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return (url, bookmark)
        }
    }
}
