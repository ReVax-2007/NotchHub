import Foundation
import Testing
@testable import NotchHub

struct PinnedSiteAddressTests {
    @Test(arguments: [
        ("github.com", "https://github.com"),
        ("  www.youtube.com/feed/subscriptions ", "https://www.youtube.com/feed/subscriptions"),
        ("http://localhost:3000", "http://localhost:3000"),
        ("https://example.com/a?b=c", "https://example.com/a?b=c"),
    ])
    func acceptsWebAddresses(input: String, expected: String) {
        #expect(PinnedSite.url(from: input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "hello", "two words.com", "file:///etc/hosts", "javascript:alert(1)", "ftp://example.com"])
    func refusesEverythingElse(input: String) {
        #expect(PinnedSite.url(from: input) == nil)
    }

    @Test func titleIsTheHostWithoutWWW() throws {
        #expect(PinnedSite.defaultTitle(for: try #require(URL(string: "https://www.youtube.com/watch"))) == "youtube.com")
        #expect(PinnedSite.defaultTitle(for: try #require(URL(string: "https://mail.google.com"))) == "mail.google.com")
    }
}

@MainActor
struct PinnedSitesStoreTests {
    let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "PinnedSitesTests-\(UUID().uuidString)"))
    }

    @Test func pinsPersistAndDuplicatesAreIgnored() {
        let sites = PinnedSites(defaults: defaults)
        #expect(sites.add("github.com"))
        #expect(sites.add("https://github.com"))  // same address
        #expect(!sites.add("not a site"))
        #expect(sites.add("news.ycombinator.com", title: "HN"))
        let reloaded = PinnedSites(defaults: defaults)
        #expect(reloaded.sites.map(\.title) == ["github.com", "HN"])
    }

    @Test func renameMoveAndRemove() throws {
        let sites = PinnedSites(defaults: defaults)
        sites.add("a.com")
        sites.add("b.com")
        let a = try #require(sites.sites.first)
        sites.rename(a, to: "  Alpha ")
        sites.rename(a, to: "   ")  // blank names are ignored
        sites.move(a, by: 1)
        sites.move(a, by: 5)  // already last
        #expect(sites.sites.map(\.title) == ["b.com", "Alpha"])
        sites.remove(a)
        #expect(PinnedSites(defaults: defaults).sites.map(\.title) == ["b.com"])
    }
}

struct SiteIconCandidateTests {
    let page = URL(string: "https://example.com/")!

    @Test func prefersTouchIconsThenDeclaredIconsThenConventions() {
        let html = """
        <head>
        <link rel="icon" href="/static/fav-32.png" sizes="32x32">
        <LINK REL='apple-touch-icon' HREF='https://cdn.example.com/touch.png'>
        <link rel="mask-icon" href="/pinned.svg">
        <link rel="stylesheet" href="/style.css">
        <link rel="shortcut icon" href=data:image/png;base64,AAAA>
        </head>
        """
        #expect(SiteIcons.candidates(html, page) == [
            "https://cdn.example.com/touch.png",
            "https://example.com/static/fav-32.png",
            "https://example.com/apple-touch-icon.png",
            "https://example.com/favicon.ico",
        ])
    }

    @Test func largerDeclaredSizesComeFirst() {
        let html = """
        <link rel="shortcut icon" href="/favicon.ico">
        <link rel="icon" href="/fav-32.png" sizes="32x32">
        <link rel="icon" href="/fav-48.png" sizes="48x48">
        """
        #expect(SiteIcons.candidates(html, page).prefix(3) == [
            "https://example.com/fav-48.png", "https://example.com/fav-32.png", "https://example.com/favicon.ico",
        ])
    }

    @Test func withoutDeclaredIconsUsesTheUsualPaths() {
        #expect(SiteIcons.candidates("<html></html>", page) == [
            "https://example.com/apple-touch-icon.png", "https://example.com/favicon.ico",
        ])
    }
}

private enum SiteIcons {
    static func candidates(_ html: String, _ page: URL) -> [String] {
        PinnedSites.iconCandidates(html: html, page: page).map(\.absoluteString)
    }
}
