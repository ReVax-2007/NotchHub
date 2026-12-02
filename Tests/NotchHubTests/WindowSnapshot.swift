import AppKit
import SwiftUI
import Testing
@testable import NotchHub

/// Renders the Setup and Settings windows to PNGs for visual review. Opt-in, like SnapshotRender:
/// `NOTCHHUB_SNAPSHOT_DIR=/some/dir scripts/test.sh --filter WindowSnapshot`
@MainActor
struct WindowSnapshot {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"] != nil))
    func renderWindows() async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"]!)
        _ = NSApplication.shared
        try await render(SetupView(), to: dir.appending(path: "setup.png"))
        try await render(SettingsView(), to: dir.appending(path: "settings.png"))
    }

    /// Forms and tab views need a real window to lay out, unlike ImageRenderer's content.
    private func render(_ view: some View, to url: URL) async throws {
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled]
        window.appearance = NSAppearance(named: .darkAqua)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(600))
        let content = try #require(window.contentView)
        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
