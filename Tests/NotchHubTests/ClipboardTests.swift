import AppKit
import Testing
@testable import NotchHub

@MainActor
struct ClipboardContentTests {
    func pasteboard() -> NSPasteboard { NSPasteboard(name: .init("test-\(UUID().uuidString)")) }

    func pngData() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test func sameImageCopiedTwiceIsOneEntry() throws {
        let a = pasteboard(), b = pasteboard()
        a.clearContents(); a.setData(pngData(), forType: .png)
        b.clearContents(); b.setData(pngData(), forType: .png)
        let first = try #require(ClipboardService.content(of: a))
        let second = try #require(ClipboardService.content(of: b))
        #expect(first == second)
    }

    @Test func finderCopyIsAFileNotItsName() throws {
        let pb = pasteboard()
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        pb.setString("Finder.app", forType: .string)
        #expect(ClipboardService.content(of: pb) == .files([url]))
    }

    @Test func plainTextStaysText() {
        let pb = pasteboard()
        pb.clearContents(); pb.setString("hello", forType: .string)
        #expect(ClipboardService.content(of: pb) == .text("hello"))
    }
}

@MainActor
struct ShelfTests {
    @Test func shelfFollowsAMovedFile() throws {
        let saved = UserDefaults.standard.object(forKey: SettingsKey.shelfBookmarks)
        defer { UserDefaults.standard.set(saved, forKey: SettingsKey.shelfBookmarks) }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = dir.appending(path: "a.txt"), moved = dir.appending(path: "b.txt")
        try Data("x".utf8).write(to: original)

        let store = AppShelfStore()
        store.clearShelf()
        store.addFiles([original])
        try FileManager.default.moveItem(at: original, to: moved)
        store.followMovedFiles()
        #expect(store.files.map(\.lastPathComponent) == ["b.txt"])

        try FileManager.default.removeItem(at: moved)
        store.followMovedFiles()
        #expect(store.files.isEmpty)
    }
}
