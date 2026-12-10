import ServiceManagement
import SwiftUI

struct SettingsView: View {
    /// Opens the setup checklist window.
    var openSetup: () -> Void = {}

    var body: some View {
        TabView {
            GeneralSettings(openSetup: openSetup).tabItem { Label("General", systemImage: "gearshape") }
            NotchSettings().tabItem { Label("Notch", systemImage: "rectangle.topthird.inset.filled") }
            ClaudeSettings().tabItem { Label("Claude Code", systemImage: "gauge.with.dots.needle.50percent") }
            AlertSettings().tabItem { Label("Alerts", systemImage: "bell") }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    let openSetup: () -> Void
    @AppStorage(SettingsKey.hotKeyEnabled) private var hotKeyEnabled = true
    @AppStorage(SettingsKey.volumeInNotch) private var volumeInNotch = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                Toggle("Open the tray with \(GlobalHotKey.description)", isOn: $hotKeyEnabled)
                Toggle("Show volume changes in the notch", isOn: $volumeInNotch)
                if let loginError {
                    Text(loginError).foregroundStyle(.red)
                }
            } footer: {
                Text("The shortcut opens the Menu Bar tab with search ready. Esc, the shortcut again, or a click elsewhere closes it.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Permissions and features") {
                    Button("Setup Checklist…", action: openSetup)
                }
            }
            Section {
                LabeledContent("Crash and hang reports") {
                    Button("Show in Finder") { Diagnostics.reveal() }
                }
            } footer: {
                Text("\(Diagnostics.reportCount == 0 ? "None so far" : "\(Diagnostics.reportCount) saved"). macOS hands these to NotchHub at most once a day; they stay on this Mac. Attach one to an issue if something went wrong.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Uninstall NotchHub…") { Uninstaller.confirmAndRun() }
                    Spacer()
                    Button("Quit NotchHub", role: .destructive) { NSApp.terminate(nil) }
                }
            } footer: {
                Text("Uninstall removes NotchHub's hooks, login item, settings and permissions, then moves it to the Trash.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            loginError = SMAppService.mainApp.status == .requiresApproval
                ? "Allow NotchHub in System Settings → General → Login Items." : nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct NotchSettings: View {
    @AppStorage(SettingsKey.hoverDelay) private var hoverDelay = 0.15
    @AppStorage(SettingsKey.notchDisplays) private var notchDisplays = "notched"
    @AppStorage(SettingsKey.menuBarRehideAfter) private var rehideAfter = 0.0

    var body: some View {
        Form {
            Section {
                Picker("Show on", selection: $notchDisplays) {
                    Text("Built-in display").tag("notched")
                    Text("All displays").tag("all")
                }
                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: $hoverDelay, in: 0...0.6, step: 0.05)
                        Text("\(Int(hoverDelay * 1000)) ms").monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
            }
            Section("Menu bar") {
                Picker("After showing hidden items, hide them again", selection: $rehideAfter) {
                    Text("Never").tag(0.0)
                    Text("After 10 seconds").tag(10.0)
                    Text("After 30 seconds").tag(30.0)
                    Text("After 1 minute").tag(60.0)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ClaudeSettings: View {
    @AppStorage(SettingsKey.claudeSessionBudget) private var sessionBudget = 0
    @AppStorage(SettingsKey.claudeWeeklyBudget) private var weeklyBudget = 0
    @AppStorage(SettingsKey.claudeServerLimits) private var serverLimits = true
    @AppStorage(SettingsKey.claudeKeychainDenied) private var keychainDenied = false
    @State private var limits = ClaudeLimitsStatus.shared

    var body: some View {
        Form {
            Section {
                Toggle("Read my plan's limits from Anthropic", isOn: Binding(get: { serverLimits && !keychainDenied }, set: {
                    serverLimits = $0
                    keychainDenied = false  // turning it back on asks for the keychain again
                }))
                LabeledContent("Status") {
                    statusText.foregroundStyle(limits.isWorking ? Color.secondary : Color.orange)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("NotchHub uses Claude Code's sign-in from your keychain to ask api.anthropic.com for your plan's real session and weekly limits, at most every five minutes. It never refreshes the sign-in. It reads it through macOS's own security tool, which Claude Code already allows, so there's no keychain prompt.")
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("5-hour session budget (tokens)", value: $sessionBudget, format: .number)
                TextField("Weekly budget (tokens)", value: $weeklyBudget, format: .number)
            } header: {
                Text("Estimate")
            } footer: {
                Text("Used when limits are off or Anthropic doesn't answer: the rings compare your transcripts against these budgets. Leave 0 to compare against your busiest recent session.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var statusText: some View {
        if case .checked(let date) = limits.state {
            Text("Checked \(date, style: .relative) ago")
        } else {
            Text(limits.message)
        }
    }
}

private struct AlertSettings: View {
    @AppStorage(SettingsKey.agentAlertSound) private var alertSound = true
    @AppStorage(SettingsKey.limitNotifications) private var limitNotifications = true
    @State private var hooksInstalled = AgentHookInstaller.isInstalled
    @State private var hookError: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Alerts from Claude Code hooks") {
                    Button(hooksInstalled ? "Remove" : "Install") { toggleHooks() }
                }
                Toggle("Play a sound", isOn: $alertSound)
                if let hookError {
                    Text(hookError).foregroundStyle(.red)
                }
            } footer: {
                Text("Shows a bell in the notch when Claude Code needs you and a check when it finishes. Install adds NotchHub's hooks to ~/.claude/settings.json, keeps your other hooks, and saves a backup beside it. If NotchHub is deleted, the hooks do nothing.")
                    .foregroundStyle(.secondary)
            }
            CodexAlertSection()
            Section {
                Toggle("Notify at 80% and 95% of a limit", isOn: $limitNotifications)
            } footer: {
                Text("One notification per level for each session, weekly or model window, from your plan's real limits. Estimates don't notify.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { hooksInstalled = AgentHookInstaller.isInstalled }
    }

    private func toggleHooks() {
        do {
            try hooksInstalled ? AgentHookInstaller.uninstall() : AgentHookInstaller.install()
            hookError = nil
        } catch {
            hookError = error.localizedDescription
        }
        hooksInstalled = AgentHookInstaller.isInstalled
    }
}

private struct CodexAlertSection: View {
    @State private var status = CodexNotifyInstaller.status()
    @State private var error: String?

    var body: some View {
        Section {
            LabeledContent("Alerts when a Codex turn finishes") {
                Button(status == .installed ? "Remove" : "Install") { toggle() }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        } footer: {
            Text("Sets Codex's notify command in ~/.codex/config.toml. Codex allows only one, so an existing command keeps running after NotchHub's, and Remove puts it back. A backup is saved beside the file.")
                .foregroundStyle(.secondary)
        }
        .onAppear { status = CodexNotifyInstaller.status() }
    }

    private func toggle() {
        do {
            try status == .installed ? CodexNotifyInstaller.uninstall() : CodexNotifyInstaller.install()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        status = CodexNotifyInstaller.status()
    }
}
