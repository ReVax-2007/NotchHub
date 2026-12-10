import ApplicationServices
import EventKit
import ServiceManagement
import SwiftUI

/// Everything NotchHub needs from macOS and Claude Code, with a live status and a button for each.
/// Opens once on first launch, then from Settings.
struct SetupView: View {
    @State private var items: [SetupItem] = SetupItem.current()
    @State private var limits = ClaudeLimitsStatus.shared
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up NotchHub").font(.title2.weight(.semibold))
                Text("Each feature works on its own: skip anything you don't use. Statuses update as you go.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(items) { item in
                    row(item)
                    if item.id != items.last?.id { Divider() }
                }
                Divider()
                limitsRow
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
            HStack {
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onReceive(tick) { _ in items = SetupItem.current() }
    }

    private func row(_ item: SetupItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(done: item.isDone)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium))
                Text(item.isDone ? item.doneDetail : item.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !item.isDone, let action = item.action {
                Button(action.label) {
                    action.run()
                    items = SetupItem.current()
                }
            }
        }
        .padding(12)
    }

    private var limitsRow: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(done: limits.isWorking)
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude plan limits").font(.body.weight(.medium))
                Text(limits.message).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

private struct StatusIcon: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17))
            .foregroundStyle(done ? Color.green : Color.secondary)
            .accessibilityLabel(done ? "Done" : "Not done")
    }
}

struct SetupItem: Identifiable {
    struct Action {
        let label: String
        let run: () -> Void
    }

    let id: String
    let title: String
    let detail: String
    let doneDetail: String
    let isDone: Bool
    let action: Action?

    @MainActor static func current() -> [SetupItem] {
        let automation = Automation.status()
        return [
            SetupItem(id: "ax", title: "Accessibility",
                      detail: "Lists, opens and moves menu bar items, and lets Esc close the tray from anywhere.",
                      doneDetail: "Allowed.", isDone: AXIsProcessTrusted(),
                      action: Action(label: "Allow…") {
                          _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                          PrivacyPane.open("Privacy_Accessibility")
                      }),
            SetupItem(id: "screen", title: "Screen Recording",
                      detail: "Shows real pictures of menu bar items instead of app icons.",
                      doneDetail: "Allowed.", isDone: CGPreflightScreenCaptureAccess(),
                      action: Action(label: "Allow…") {
                          _ = CGRequestScreenCaptureAccess()
                          PrivacyPane.open("Privacy_ScreenCapture")
                      }),
            SetupItem(id: "automation", title: "Music and Spotify",
                      detail: automation.detail, doneDetail: "Allowed.", isDone: automation.isAllowed,
                      action: automation.action),
            SetupItem(id: "calendar", title: "Calendar",
                      detail: "Shows your next seven days on the Calendar page, with a Join button for Zoom, Meet and Teams.",
                      doneDetail: "Allowed.", isDone: CalendarService.currentAccess == .allowed,
                      action: Action(label: CalendarService.currentAccess == .notAsked ? "Allow…" : "Open Settings…") {
                          if CalendarService.currentAccess == .notAsked {
                              Task { _ = try? await EKEventStore().requestFullAccessToEvents() }
                          } else {
                              PrivacyPane.open("Privacy_Calendars")
                          }
                      }),
            SetupItem(id: "google", title: "Google Calendar",
                      detail: "Sign in to Google once in System Settings → Internet Accounts, with Calendars on. macOS keeps your Google calendars in sync, and they appear here with Join for Meet. NotchHub never sees your Google password.",
                      doneDetail: "Connected.", isDone: CalendarService.googleConnected,
                      action: Action(label: "Add Google Account…") { CalendarService.openInternetAccounts() }),
            SetupItem(id: "hooks", title: "Claude Code alerts",
                      detail: "A bell in the notch when Claude Code needs you, a check when it finishes. Adds hooks to ~/.claude/settings.json.",
                      doneDetail: "Installed.", isDone: AgentHookInstaller.isInstalled,
                      action: Action(label: "Install") { try? AgentHookInstaller.install() }),
            SetupItem(id: "login", title: "Open at login",
                      detail: "Starts NotchHub when you log in.",
                      doneDetail: "On.", isDone: SMAppService.mainApp.status == .enabled,
                      action: Action(label: "Turn On") { try? SMAppService.mainApp.register() }),
        ]
    }
}

enum PrivacyPane {
    static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Apple Events permission for the players NotchHub scripts. macOS asks the first time NotchHub
/// talks to a player; this reports where that stands without asking.
enum Automation {
    static let players = ["com.apple.Music", "com.spotify.client"]

    struct Status {
        let isAllowed: Bool
        let detail: String
        let action: SetupItem.Action?
    }

    static func status() -> Status {
        let results = players.map { permission(for: $0, ask: false) }
        if results.contains(noErr) {
            return Status(isAllowed: true, detail: "", action: nil)
        }
        if results.contains(OSStatus(errAEEventNotPermitted)) {
            return Status(isAllowed: false, detail: "Declined, so Now Playing can't read the track or send play and pause.",
                          action: SetupItem.Action(label: "Open Settings…") { PrivacyPane.open("Privacy_Automation") })
        }
        let running = players.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        guard let player = running.first else {
            return Status(isAllowed: false, detail: "Now Playing asks the first time Music or Spotify plays.", action: nil)
        }
        return Status(isAllowed: false, detail: "Lets Now Playing read the current track and send play, pause and skip.",
                      action: SetupItem.Action(label: "Allow…") {
                          // Asking blocks until the prompt is answered.
                          DispatchQueue.global(qos: .userInitiated).async { _ = permission(for: player, ask: true) }
                      })
    }

    static func permission(for bundleID: String, ask: Bool) -> OSStatus {
        var target = AEAddressDesc()
        let created = bundleID.withCString { AECreateDesc(typeApplicationBundleID, $0, strlen($0), &target) }
        guard created == noErr else { return OSStatus(created) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask)
    }
}

/// Settings → Uninstall: removes what NotchHub added outside its own bundle, then moves the app
/// to the Trash. The Trash keeps it recoverable.
@MainActor
enum Uninstaller {
    static func confirmAndRun() {
        let alert = NSAlert()
        alert.messageText = "Uninstall NotchHub?"
        alert.informativeText = """
        This removes NotchHub's Claude Code hooks, its login item, its settings and privacy permissions, \
        and its folder in Application Support, then moves NotchHub to the Trash. \
        Hidden menu bar items come back when it quits.
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if AgentHookInstaller.status() != .notInstalled { try? AgentHookInstaller.uninstall() }
        if CodexNotifyInstaller.status() != .notInstalled { try? CodexNotifyInstaller.uninstall() }
        try? SMAppService.mainApp.unregister()
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: support.appending(path: "NotchHub"))
        }
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "All", id]
            try? reset.run()
            reset.waitUntilExit()
        }
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
