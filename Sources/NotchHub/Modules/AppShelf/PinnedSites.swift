import AppKit

struct PinnedSite: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: URL
    var title: String

    /// "github.com", "www.youtube.com/feed" or a full address, as people type them. Only web
    /// addresses: anything else (file:, javascript:, other schemes) is refused.
    static func url(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let withScheme = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), host.contains(".") || host == "localhost"
        else { return nil }
        return url
    }

    /// "www.youtube.com" → "youtube.com".
    static func defaultTitle(for url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Websites pinned in the Apps tab, with their icons. Icons come from the sites themselves, once
/// per site, and are kept in Application Support.
@MainActor @Observable
final class PinnedSites {
    private(set) var sites: [PinnedSite]
    /// Keyed by host; a missing key means not loaded yet, nil means the site has no usable icon.
    private(set) var icons: [String: NSImage?] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var loading: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sites = defaults.data(forKey: SettingsKey.pinnedSites)
            .flatMap { try? JSONDecoder().decode([PinnedSite].self, from: $0) } ?? []
    }

    /// Returns false when the address isn't a web address.
    @discardableResult
    func add(_ input: String, title: String = "") -> Bool {
        guard let url = PinnedSite.url(from: input) else { return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sites.contains(where: { $0.url == url }) {
            sites.append(PinnedSite(url: url, title: name.isEmpty ? PinnedSite.defaultTitle(for: url) : name))
            save()
        }
        return true
    }

    func remove(_ site: PinnedSite) {
        sites.removeAll { $0.id == site.id }
        save()
    }

    func rename(_ site: PinnedSite, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = sites.firstIndex(where: { $0.id == site.id }) else { return }
        sites[i].title = name
        save()
    }

    func move(_ site: PinnedSite, by offset: Int) {
        guard let i = sites.firstIndex(where: { $0.id == site.id }) else { return }
        let j = min(max(i + offset, 0), sites.count - 1)
        guard i != j else { return }
        sites.swapAt(i, j)
        save()
    }

    func open(_ site: PinnedSite) {
        NSWorkspace.shared.open(site.url)
    }

    func copyLink(_ site: PinnedSite) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(site.url.absoluteString, forType: .string)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(sites), forKey: SettingsKey.pinnedSites)
    }

    // MARK: Icons

    func icon(for site: PinnedSite) -> NSImage? {
        guard let host = site.url.host() else { return nil }
        if let cached = icons[host] { return cached }
        loadIcon(host: host, page: site.url)
        return nil
    }

    private func loadIcon(host: String, page: URL) {
        guard !loading.contains(host) else { return }
        loading.insert(host)
        let file = Self.iconFolder?.appending(path: host)
        Task {
            var data = file.flatMap { try? Data(contentsOf: $0) }
            if data == nil, let fetched = await Self.fetchIcon(page: page) {
                data = fetched
                if let file {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fetched.write(to: file)
                }
            }
            icons[host] = data.flatMap(NSImage.init(data:))
            loading.remove(host)
        }
    }

    private static var iconFolder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "NotchHub/site-icons")
    }

    /// The icons the page declares, then the conventional locations. The first that decodes wins.
    nonisolated private static func fetchIcon(page: URL) async -> Data? {
        let root = URL(string: "/", relativeTo: page)?.absoluteURL ?? page
        let html = await fetch(root, limit: 256 * 1024).map { String(decoding: $0, as: UTF8.self) } ?? ""
        for candidate in iconCandidates(html: html, page: root) {
            if let data = await fetch(candidate, limit: 1024 * 1024), NSImage(data: data) != nil { return data }
        }
        return nil
    }

    nonisolated private static func fetch(_ url: URL, limit: Int) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Mozilla/5.0 (Macintosh) NotchHub", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { return nil }
        return data
    }

    /// Icon links in a page: apple-touch-icons first (usually 180 px), then other icons, each
    /// group largest declared `sizes` first. Then /apple-touch-icon.png and /favicon.ico. SVG
    /// icons are skipped: NSImage draws few of them correctly.
    nonisolated static func iconCandidates(html: String, page: URL) -> [URL] {
        var touch: [(url: URL, size: Int)] = [], plain: [(url: URL, size: Int)] = []
        let tags = html.matches(of: /<link\b[^>]*>/.ignoresCase()).map { String($0.output) }
        for tag in tags {
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attribute("href", in: tag), !href.lowercased().hasSuffix(".svg"),
                  !href.hasPrefix("data:"), let url = URL(string: href, relativeTo: page)?.absoluteURL,
                  url.scheme == "https" || url.scheme == "http" else { continue }
            // "48x48", or "16x16 32x32" for a multi-size .ico: the largest counts.
            let size = (attribute("sizes", in: tag) ?? "").split(separator: " ")
                .compactMap { $0.lowercased().split(separator: "x").first.flatMap { Int($0) } }.max() ?? 0
            if rel.contains("apple-touch-icon") { touch.append((url, size)) } else { plain.append((url, size)) }
        }
        // Swift's sort is stable, so equal sizes keep the page's order.
        let declared = [touch, plain].flatMap { $0.sorted { $0.size > $1.size }.map(\.url) }
        let fallbacks = ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: $0, relativeTo: page)?.absoluteURL }
        var seen = Set<URL>()
        return (declared + fallbacks).filter { seen.insert($0).inserted }
    }

    nonisolated private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = try? Regex(#"\b\#(name)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#).ignoresCase()
        guard let pattern, let match = tag.firstMatch(of: pattern) else { return nil }
        return (1...3).lazy.compactMap { match.output[$0].substring.map(String.init) }.first
    }
}
