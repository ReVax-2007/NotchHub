import os
import AppKit
import SwiftUI

/// Services shared by every screen's notch.
@MainActor
final class AppServices {
    let usage = AIUsageService()
    let menuBar = MenuBarManager()
    let apps = AppShelfStore()
    let media = MediaService()
    let clipboard = ClipboardService()
    let system = SystemMonitor()
    let agents = AgentAlerts()
    let calendar = CalendarService()
    let timer = NotchTimer()
    let volume = VolumeWatcher()
    let lowBattery = LowBatteryWatch()

    /// Whether the collapsed notch grows ears: something needs a glance.
    var showsIndicators: Bool {
        NotchIndicators.visible(usage: usage, agents: agents, media: media, timer: timer, volume: volume,
                                lowBattery: lowBattery, calendar: calendar)
    }

    func start() {
        usage.start()
        clipboard.start()
        media.start()
        volume.start()
        lowBattery.start()
        calendar.start()  // for the Join button; reads nothing until calendar access is allowed
        // Ready the grid before the first hover, once macOS has laid the menu bar out.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await menuBar.refresh()
        }
    }
}

extension View {
    func withServices(_ s: AppServices) -> some View {
        environment(s.usage)
            .environment(s.menuBar)
            .environment(s.apps)
            .environment(s.media)
            .environment(s.clipboard)
            .environment(s.system)
            .environment(s.agents)
            .environment(s.calendar)
            .environment(s.timer)
            .environment(s.volume)
            .environment(s.lowBattery)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = AppServices()
    private var controllers: [NotchWindowController] = []
    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        services.start()
        Diagnostics.shared.start()
        AgentHookInstaller.repairIfStale()
        CodexNotifyInstaller.repairIfStale()
        rebuildNotches()
        syncHotKey()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncHotKey()
                self?.rebuildNotches()  // cheap when nothing changed: see below
            }
        }
        #if DEBUG
        installDebugHooks()
        #endif
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildNotches() }
        }
        if !UserDefaults.standard.bool(forKey: SettingsKey.setupShown) {
            UserDefaults.standard.set(true, forKey: SettingsKey.setupShown)
            showSetup()
        }
    }

    #if DEBUG
    /// Debug builds only: lets a script exercise menu bar moves without clicking.
    /// object = "<bundle id>|right" or "<bundle id>|left" or "<bundle id>|press".
    private func installDebugHooks() {
        DistributedNotificationCenter.default().addObserver(forName: .init("dev.notchhub.debug.menubar"), object: nil, queue: .main) { [weak self] note in
            if note.object as? String == "esc" {
                CGEvent(keyboardEventSource: nil, virtualKey: 0x35, keyDown: true)?.post(tap: .cghidEventTap)
                CGEvent(keyboardEventSource: nil, virtualKey: 0x35, keyDown: false)?.post(tap: .cghidEventTap)
                return
            }
            guard let parts = (note.object as? String)?.split(separator: "|"), parts.count >= 2 else { return }
            MainActor.assumeIsolated {
                guard let manager = self?.services.menuBar else { return }
                if parts[1] == "axpress", parts.count == 4, let pid = pid_t(parts[2]), let i = Int(parts[3]) { DebugAXDump.press(pid: pid, index: i); return }
                if parts[1] == "dragdivider", parts.count >= 3, let x = Double(parts[2]) { Task { await manager.debugDragDivider(to: x, slow: parts.count == 4) }; return }
                if parts[1] == "tuckall" { Task { await manager.tuckAllIntoNotch() }; return }
                if parts[1] == "ax" { DebugAXDump.run(to: parts.count == 3 ? String(parts[2]) : "/tmp/notchhub-ax.txt"); return }
                if parts[1] == "open" { self?.controllers.first?.expand(tab: .menuBar); return }
                if parts[1] == "hotkey" {
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0x31, keyDown: down)
                        e?.flags = [.maskControl, .maskAlternate]
                        e?.post(tap: .cghidEventTap)
                    }
                    return
                }
                if parts[1] == "key", parts.count == 3, let code = UInt16(parts[2]) {
                    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap) }
                    return
                }
                if parts[1] == "setup" { self?.showSetup(); return }
                if parts[1] == "settings" { self?.showSettings(); return }
                if parts[1] == "divider" { self?.services.menuBar.debugClickDivider(); return }
                if parts[1] == "show" || parts[1] == "hide" { self?.services.menuBar.setHiding(parts[1] == "hide"); return }
                if parts[1] == "state" {
                    let c = self?.controllers.first
                    let stateLine = "dump state expanded=\(c?.model.isExpanded ?? false) keyboard=\(c?.model.openedByKeyboard ?? false) key=\(NSApp.keyWindow != nil) typing=\(NSApp.keyWindow?.firstResponder is NSText) active=\(NSApp.isActive) text=[\((NSApp.keyWindow?.firstResponder as? NSText)?.string ?? "-")]"
                    Logger(subsystem: "dev.notchhub.NotchHub", category: "debug").notice("\(stateLine, privacy: .public)")
                    return
                }
                Task {
                    await manager.refresh()
                    if parts[1] == "dump" {
                        for item in manager.items {
                            let line = "dump \(NSRunningApplication(processIdentifier: item.pid)?.bundleIdentifier ?? "?") \(item.displayName) x=\(Int(item.frame.minX)) w=\(item.windowID.map(String.init) ?? "-") \(item.placement) movable=\(item.isMovable)"
                            Logger(subsystem: "dev.notchhub.NotchHub", category: "debug").notice("\(line, privacy: .public)")
                        }
                        return
                    }
                    guard let item = manager.items.first(where: {
                        NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == String(parts[0])
                    }) else { return }
                    if parts.count == 3, parts[2] == "tray", parts[1] != "key" { self?.controllers.first?.expand(tab: .menuBar) }
                    switch parts[1] {
                    case "press": await manager.press(item)
                    default: await manager.move(item, to: parts[1] == "left" ? .notch : parts[1] == "always" ? .alwaysHidden : .menuBar)
                    }
                }
            }
        }
    }
    #endif

    private func syncHotKey() {
        let enabled = UserDefaults.standard.object(forKey: SettingsKey.hotKeyEnabled) as? Bool ?? true
        guard enabled != (hotKey != nil) else { return }
        if enabled {
            hotKey = GlobalHotKey { [weak self] in self?.toggleTrayFromKeyboard() }
        } else {
            hotKey?.unregister()
            hotKey = nil
        }
    }

    /// Opens the tray on the display the pointer is on.
    private func toggleTrayFromKeyboard() {
        let mouse = NSEvent.mouseLocation
        (controllers.first { $0.screenFrame.contains(mouse) } ?? controllers.first)?.toggleFromKeyboard()
    }

    /// One notch per display; rebuilt whenever displays are added, removed or rearranged.
    /// One notch per chosen display. Displays whose identity and geometry haven't changed keep
    /// their panel, so waking, docking or a Dock change doesn't close an open tray.
    private func rebuildNotches() {
        var screens = NSScreen.screens
        if UserDefaults.standard.string(forKey: SettingsKey.notchDisplays) != "all" {
            let notched = screens.filter { NotchGeometry.forScreen($0).hasHardwareNotch }
            screens = notched.isEmpty ? Array(screens.prefix(1)) : notched  // lid closed: the main display
        }
        let wanted = screens.map { (key: NotchWindowController.key(for: $0), screen: $0) }
        var kept: [NotchWindowController] = []
        for controller in controllers {
            if wanted.contains(where: { $0.key == controller.screenKey }) { kept.append(controller) } else { controller.close() }
        }
        for entry in wanted where !kept.contains(where: { $0.screenKey == entry.key }) {
            kept.append(NotchWindowController(screen: entry.screen, services: services) { [weak self] in self?.showSettings() })
        }
        controllers = kept
    }

    private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView { [weak self] in self?.showSetup() }))
            window.title = "NotchHub Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            if !window.setFrameAutosaveName("NotchHubSettings") || !window.setFrameUsingName("NotchHubSettings") {
                window.center()
            }
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showSetup() {
        if setupWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView()))
            window.title = "NotchHub Setup"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            setupWindow = window
        }
        NSApp.activate()
        setupWindow?.makeKeyAndOrderFront(nil)
    }
}
