import AppKit
import Foundation
import Testing
@testable import NotchHub

struct LimitThresholdTests {
    let reset = Date(timeIntervalSince1970: 2_000_000)
    func usage(_ fraction: Double, estimate: Bool = false, resetsAt: Date? = nil) -> ProviderUsage {
        var u = ProviderUsage(id: "claude", name: "Claude Code")
        u.windows = [UsageWindow(label: "Session", usedFraction: fraction, resetsAt: resetsAt ?? reset)]
        u.isEstimate = estimate
        return u
    }

    @Test func notifiesOncePerLevelPerWindow() {
        var seen = Set<String>()
        #expect(LimitThresholds.crossings(in: [usage(0.5)], notified: seen).new.isEmpty)
        let first = LimitThresholds.crossings(in: [usage(0.82)], notified: seen)
        #expect(first.new.map(\.level) == [0.8])
        seen = first.seen
        #expect(LimitThresholds.crossings(in: [usage(0.9)], notified: seen).new.isEmpty)
        let second = LimitThresholds.crossings(in: [usage(0.96)], notified: seen)
        #expect(second.new.map(\.level) == [0.95])
        // The next window (new reset time) starts over.
        #expect(LimitThresholds.crossings(in: [usage(0.85, resetsAt: reset + 18000)], notified: second.seen).new.count == 1)
    }

    @Test func jumpingPast95NotifiesOnceAndEstimatesNever() {
        let jump = LimitThresholds.crossings(in: [usage(0.97)], notified: [])
        #expect(jump.new.map(\.level) == [0.95])
        #expect(LimitThresholds.crossings(in: [usage(0.85)], notified: jump.seen).new.isEmpty)
        #expect(LimitThresholds.crossings(in: [usage(0.99, estimate: true)], notified: []).new.isEmpty)
    }
}

@MainActor
struct UsageHistoryTests {
    @Test func recordsEveryTenMinutesAndKeepsAWeek() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let history = UsageHistory(file: file)
        var u = ProviderUsage(id: "codex", name: "Codex")
        let start = Date(timeIntervalSince1970: 1_000_000)
        for minute in stride(from: 0, through: 30, by: 5) {
            u.windows = [UsageWindow(label: "5h", usedFraction: Double(minute) / 100, resetsAt: nil)]
            history.record(u, at: start + Double(minute) * 60)
        }
        #expect(history.points(provider: "codex", window: "5h").map(\.fraction) == [0, 0.1, 0.2, 0.3])
        history.record(u, at: start + UsageHistory.span + 3600)
        #expect(history.points(provider: "codex", window: "5h").count == 1)
        #expect(UsageHistory(file: file).points(provider: "codex", window: "5h").count == 1)  // saved
        u.isEstimate = true
        history.record(u, at: start + UsageHistory.span * 2)
        #expect(history.points(provider: "codex", window: "5h").count == 1)
    }
}

struct CodexNotifyTests {
    let app = "/Applications/NotchHub.app/Contents/MacOS/NotchHub"

    func config(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "codex-\(UUID())/config.toml")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func chainsTheExistingCommandAndRestoresIt() throws {
        let original = """
        notify = ["/opt/Other Tool/bin/tool", "turn-ended"]
        model = "gpt"

        [desktop]
        x = 1
        """
        let url = try config(original)
        try CodexNotifyInstaller.install(at: url, executable: app)
        #expect(CodexNotifyInstaller.status(at: url, executable: app) == .installed)
        #expect(CodexNotifyInstaller.status(at: url, executable: "/elsewhere/NotchHub") == .stale)
        let installed = try String(contentsOf: url, encoding: .utf8)
        #expect(installed.contains(#""/opt/Other Tool/bin/tool","turn-ended"]"#))
        #expect(installed.contains("[desktop]\nx = 1"))
        try CodexNotifyInstaller.install(at: url, executable: app)  // again: still one previous command
        #expect(try String(contentsOf: url, encoding: .utf8) == installed)
        try CodexNotifyInstaller.uninstall(at: url)
        let restored = try String(contentsOf: url, encoding: .utf8)
        #expect(restored.contains(#"notify = ["/opt/Other Tool/bin/tool","turn-ended"]"#))
        #expect(restored.contains("model = \"gpt\"\n\n[desktop]"))
    }

    @Test func insertsBeforeTheFirstTableAndRemovesCleanly() throws {
        let url = try config("model = \"gpt\"\n[desktop]\nx = 1\n")
        try CodexNotifyInstaller.install(at: url, executable: app)
        let text = try String(contentsOf: url, encoding: .utf8)
        let notify = try #require(text.range(of: "notify = "))
        #expect(notify.lowerBound < text.range(of: "[desktop]")!.lowerBound)
        try CodexNotifyInstaller.uninstall(at: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "model = \"gpt\"\n[desktop]\nx = 1\n")
    }

    @Test func refusesFormsItCannotParse() throws {
        let url = try config("notify = [\n  \"a\",\n]\n")
        #expect(throws: CodexNotifyInstaller.Failure.self) { try CodexNotifyInstaller.install(at: url, executable: app) }
    }

    @Test func commandPassesTheJSONToThePreviousCommand() throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "notify-\(UUID()).txt")
        defer { try? FileManager.default.removeItem(at: out) }
        let previous = ["/bin/sh", "-c", "printf %s \"$1\" > '\(out.path)'", "prev"]
        let command = CodexNotifyInstaller.command(executable: "/nonexistent/NotchHub", previous: previous)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst()) + [#"{"type":"agent-turn-complete"}"#]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(try String(contentsOf: out, encoding: .utf8) == #"{"type":"agent-turn-complete"}"#)
    }

    @Test func readsTheTurnSummary() throws {
        let json = #"{"type":"agent-turn-complete","thread-id":"t1","cwd":"/Users/me/app","last-assistant-message":"Done.\nMore"}"#
        let info = try #require(CodexTurnEvent.info(fromJSON: json))
        #expect(info["session"] == "codex:t1" && info["event"] == "Stop" && info["message"] == "Done.")
        #expect(CodexTurnEvent.info(fromJSON: #"{"type":"other"}"#) == nil)
    }
}

struct MenuBarLayoutsTests {
    func item(_ key: String, _ placement: MenuBarPlacement, movable: Bool = true) -> MenuBarItem {
        MenuBarItem(id: key, key: key, pid: 1, appName: key, title: key, displayName: key, frame: .zero,
                    windowID: nil, appIcon: nil, image: nil, placement: placement, isMovable: movable, isSystem: false)
    }

    @Test func movesOnlyWhatDiffers() {
        let items = [item("a", .visible), item("b", .hidden), item("c", .visible), item("clock", .visible, movable: false)]
        let layout: MenuBarLayouts.Layout = ["a": .notch, "b": .notch, "c": .alwaysHidden, "clock": .notch, "gone": .menuBar]
        let moves = MenuBarLayouts.moves(to: layout, from: items)
        #expect(moves.map(\.key) == ["a", "c"])
        #expect(moves.map(\.section) == [.notch, .alwaysHidden])
        #expect(MenuBarLayouts.snapshot(items) == ["a": .menuBar, "b": .notch, "c": .menuBar])
    }

    @Test func savesAndLoads() throws {
        let defaults = try #require(UserDefaults(suiteName: "layouts-\(UUID())"))
        MenuBarLayouts.save(["Presenting": ["a": .notch]], defaults)
        #expect(MenuBarLayouts.load(defaults) == ["Presenting": ["a": .notch]])
    }
}

@MainActor
struct ShelfAndClipboardTests {
    @Test func archiveNamesFollowFinder() {
        let pdf = URL(fileURLWithPath: "/tmp/x/Report.pdf")
        #expect(AppShelfStore.archiveURL(for: [pdf]) { _ in false }.lastPathComponent == "Report.zip")
        let taken: Set<String> = ["/tmp/x/Archive.zip", "/tmp/x/Archive 2.zip"]
        let many = AppShelfStore.archiveURL(for: [pdf, URL(fileURLWithPath: "/tmp/x/b.txt")]) { taken.contains($0.path) }
        #expect(many.lastPathComponent == "Archive 3.zip")
    }

    @Test func pinsSurviveARestartWithoutImages() {
        let file = FileManager.default.temporaryDirectory.appending(path: "pins-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let clipboard = ClipboardService(pinsFile: file)
        clipboard.pin(ClipEntry(content: .text("ssh deploy@host"), copiedAt: .now))
        clipboard.pin(ClipEntry(content: .files([URL(fileURLWithPath: "/tmp/a.txt")]), copiedAt: .now))
        clipboard.pin(ClipEntry(content: .image(NSImage(), data: Data(), type: .png, digest: "d"), copiedAt: .now))
        let reloaded = ClipboardService(pinsFile: file)
        #expect(reloaded.pinned.map(\.content) == [.files([URL(fileURLWithPath: "/tmp/a.txt")]), .text("ssh deploy@host")])
        #expect(reloaded.search("deploy").pinned.count == 1)
        #expect(reloaded.search("a.txt").pinned.count == 1)
        #expect(reloaded.search("nothing").pinned.isEmpty)
    }
}

@MainActor
struct EditMenuTests {
    /// Without these, ⌘V and friends do nothing in NotchHub's text fields.
    @Test func hasTheStandardEditingShortcuts() throws {
        let edit = try #require(EditMenu.mainMenu().item(withTitle: "Edit")?.submenu)
        let shortcuts = Dictionary(uniqueKeysWithValues: edit.items.compactMap { item in
            item.action.map { (NSStringFromSelector($0), item.keyEquivalent) }
        })
        #expect(shortcuts["cut:"] == "x" && shortcuts["copy:"] == "c" && shortcuts["paste:"] == "v")
        #expect(shortcuts["selectAll:"] == "a" && shortcuts["undo:"] == "z" && shortcuts["redo:"] == "Z")
    }

    /// ⌘V is matched by the menu, which then sends paste: to the key window's text field.
    /// (A test process has no key window, so the paste itself is checked by hand.)
    @Test func commandVIsHandled() throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                  timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "v", charactersIgnoringModifiers: "v",
                                                  isARepeat: false, keyCode: 9))
        #expect(EditMenu.mainMenu().performKeyEquivalent(with: event))
    }
}

struct DiagnosticsTests {
    @Test func fileNamesSortByTimeWithoutColons() {
        let date = Date(timeIntervalSince1970: 1_796_300_000)
        let name = Diagnostics.fileName(kind: "diagnostic", at: date)
        #expect(name.hasPrefix("diagnostic-2026-") && name.hasSuffix(".json") && !name.contains(":"))
    }

    @Test func keepsOnlyTheNewest() {
        let files = ["diagnostic-2026-12-01T10.00.00.json", "diagnostic-2026-12-03T10.00.00.json",
                     "diagnostic-2026-12-02T10.00.00.json", ".DS_Store"]
        #expect(Diagnostics.toDelete(files, keep: 2) == ["diagnostic-2026-12-01T10.00.00.json"])
        #expect(Diagnostics.toDelete(files, keep: 5).isEmpty)
    }
}
