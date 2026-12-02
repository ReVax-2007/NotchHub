import Foundation
import Testing
@testable import NotchHub

struct AgentHookInstallerTests {
    let command = AgentHookInstaller.command(for: "/Applications/NotchHub.app/Contents/MacOS/NotchHub")

    func tempSettings(_ json: String?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "settings.json")
        if let json { try Data(json.utf8).write(to: url) }
        return url
    }

    func object(_ url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test func installKeepsOtherSettingsAndHooksAndIsIdempotent() throws {
        let url = try tempSettings(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#)
        try AgentHookInstaller.install(at: url, command: command)
        try AgentHookInstaller.install(at: url, command: command)
        let settings = try object(url)
        #expect(settings["model"] as? String == "opus")
        let hooks = try #require(settings["hooks"] as? [String: Any])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)  // the user's hook plus ours, once
        #expect(AgentHookInstaller.status(at: url, command: command) == .installed)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("notchhub-backup").path))
    }

    @Test func uninstallRemovesOnlyOurs() throws {
        let url = try tempSettings(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#)
        try AgentHookInstaller.install(at: url, command: command)
        try AgentHookInstaller.uninstall(at: url)
        let hooks = try #require(try object(url)["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["Stop"])
        #expect((hooks["Stop"] as? [[String: Any]])?.count == 1)
        #expect(!AgentHookInstaller.isInstalled(at: url))
    }

    @Test func createsTheFileWhenMissing() throws {
        let url = try tempSettings(nil)
        try AgentHookInstaller.install(at: url, command: command)
        #expect(AgentHookInstaller.status(at: url, command: command) == .installed)
    }

    @Test func refusesToRewriteInvalidJSON() throws {
        let url = try tempSettings("{ // comment\n}")
        #expect(throws: AgentHookInstaller.Failure.self) { try AgentHookInstaller.install(at: url, command: command) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "{ // comment\n}")
    }

    @Test func movedAppMakesHooksStale() throws {
        let url = try tempSettings(nil)
        try AgentHookInstaller.install(at: url, command: command)
        #expect(AgentHookInstaller.status(at: url, command: command) == .installed)
        let moved = "\"/Users/me/Downloads/NotchHub.app/Contents/MacOS/NotchHub\" --agent-hook"
        #expect(AgentHookInstaller.status(at: url, command: moved) == .stale)
        #expect(AgentHookInstaller.status(at: try tempSettings("{}"), command: command) == .notInstalled)
    }
}

@MainActor
struct AgentAlertLifecycleTests {
    let terminal = "com.example.not-frontmost"

    func event(_ name: String, _ session: String, type: String? = nil, message: String = "") -> [String: String] {
        var info = ["event": name, "session": session, "cwd": "/x/proj", "bundle": terminal, "message": message]
        info["type"] = type
        return info
    }

    @Test func idleReminderKeepsAFinishedSessionGreen() {
        UserDefaults.standard.set(false, forKey: SettingsKey.agentAlertSound)
        let alerts = AgentAlerts()
        alerts.receive(event("Stop", "a"))
        alerts.receive(event("Notification", "a", type: "idle_prompt", message: "Claude is waiting for your input"))
        #expect(alerts.alerts.map(\.kind) == [.finished])
    }

    @Test func permissionPromptIsABell() {
        UserDefaults.standard.set(false, forKey: SettingsKey.agentAlertSound)
        let alerts = AgentAlerts()
        alerts.receive(event("Notification", "a", type: "permission_prompt", message: "Claude needs your permission"))
        #expect(alerts.alerts.first?.kind == .needsInput)
    }

    @Test func onlyThatSessionClears() {
        UserDefaults.standard.set(false, forKey: SettingsKey.agentAlertSound)
        let alerts = AgentAlerts()
        alerts.receive(event("Notification", "a", type: "permission_prompt"))
        alerts.receive(event("Notification", "b", type: "permission_prompt"))
        alerts.receive(event("UserPromptSubmit", "a"))
        alerts.receive(event("SessionEnd", "missing"))
        #expect(alerts.alerts.map(\.id) == ["b"])
        alerts.receive(event("SessionEnd", "b"))
        #expect(alerts.alerts.isEmpty)
    }

    @Test func oldAlertsExpire() {
        UserDefaults.standard.set(false, forKey: SettingsKey.agentAlertSound)
        let alerts = AgentAlerts()
        alerts.receive(event("Notification", "a", type: "permission_prompt"))
        alerts.receive(event("Stop", "b"))
        alerts.prune(now: .now + 31 * 60)
        #expect(alerts.alerts.map(\.id) == ["a"])
        alerts.prune(now: .now + 2 * 3600 + 1)
        #expect(alerts.alerts.isEmpty)
    }

    @Test func hookDoesNothingOnceTheAppIsGone() throws {
        let missing = AgentHookInstaller.command(for: "/nonexistent/It's NotchHub.app/Contents/MacOS/NotchHub")
        #expect(missing.contains(AgentHookRelay.argument))
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", missing]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
    }
}
