import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.hoverDelay) private var hoverDelay = 0.15
    @AppStorage(SettingsKey.claudeSessionBudget) private var sessionBudget = 0
    @AppStorage(SettingsKey.claudeWeeklyBudget) private var weeklyBudget = 0
    @AppStorage(SettingsKey.claudeServerLimits) private var serverLimits = true
    @AppStorage(SettingsKey.claudeKeychainDenied) private var keychainDenied = false
    @AppStorage(SettingsKey.agentAlertSound) private var alertSound = true
    @AppStorage(SettingsKey.hotKeyEnabled) private var hotKeyEnabled = true
    @AppStorage(SettingsKey.notchDisplays) private var notchDisplays = "notched"
    @AppStorage(SettingsKey.menuBarRehideAfter) private var rehideAfter = 0.0
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var hooksInstalled = AgentHookInstaller.isInstalled
    @State private var hookError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                Toggle("Open the tray with \(GlobalHotKey.description)", isOn: $hotKeyEnabled)
                if let loginError {
                    Text(loginError).foregroundStyle(.red)
                }
            } header: {
                Text("General")
            } footer: {
                Text("The shortcut opens the Menu Bar tab with search ready. Esc, the shortcut again, or a click elsewhere closes it.")
                    .foregroundStyle(.secondary)
            }
            Section("Notch") {
                Picker("Show on", selection: $notchDisplays) {
                    Text("Built-in display").tag("notched")
                    Text("All displays").tag("all")
                }
                Picker("After showing hidden items, hide them again", selection: $rehideAfter) {
                    Text("Never").tag(0.0)
                    Text("After 10 seconds").tag(10.0)
                    Text("After 30 seconds").tag(30.0)
                    Text("After 1 minute").tag(60.0)
                }
                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: $hoverDelay, in: 0...0.6, step: 0.05)
                        Text("\(Int(hoverDelay * 1000)) ms").monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
            }
            Section {
                TextField("5-hour session budget (tokens)", value: $sessionBudget, format: .number)
                Toggle("Read my plan's limits from Anthropic", isOn: Binding(get: { serverLimits && !keychainDenied }, set: {
                    serverLimits = $0
                    keychainDenied = false  // turning it back on asks for the keychain again
                }))
                TextField("Weekly budget (tokens)", value: $weeklyBudget, format: .number)
            } header: {
                Text("Claude Code")
            } footer: {
                Text("With limits on, NotchHub uses Claude Code's sign-in from your keychain to ask api.anthropic.com for your plan's real session and weekly limits, at most every five minutes. macOS asks once for keychain access. With it off, or if Anthropic doesn't answer, the rings are an estimate from your transcripts. Budgets apply to the estimate; leave 0 to compare against your busiest recent session.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Alerts from Claude Code hooks") {
                    Button(hooksInstalled ? "Remove" : "Install") { toggleHooks() }
                }
                Toggle("Play a sound", isOn: $alertSound)
                if let hookError {
                    Text(hookError).foregroundStyle(.red)
                }
            } header: {
                Text("Agent alerts")
            } footer: {
                Text("Shows a bell in the notch when Claude Code needs you and a check when it finishes. Install adds NotchHub's Notification, Stop and UserPromptSubmit hooks to ~/.claude/settings.json, keeps your other hooks, and saves a backup beside it.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Quit NotchHub", role: .destructive) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .onAppear { hooksInstalled = AgentHookInstaller.isInstalled }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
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
