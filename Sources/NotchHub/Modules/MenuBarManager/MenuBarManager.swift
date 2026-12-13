import AppKit
import ApplicationServices
import OSLog
import ScreenCaptureKit

struct MenuBarItem: Identifiable {
    let id: String
    /// Stable across launches (the pid in `id` isn't): the app's bundle id and the item's name.
    var key: String = ""
    let pid: pid_t
    let appName: String
    let title: String
    let displayName: String
    /// Quartz global coordinates (origin top-left), as reported by Accessibility.
    let frame: CGRect
    let windowID: CGWindowID?
    let appIcon: NSImage?
    var image: NSImage?
    let placement: MenuBarPlacement
    /// Clock and Control Center are pinned by macOS and refuse to move.
    let isMovable: Bool
    /// Apple's Control Center modules: their app icon is meaningless, so they get a glyph.
    let isSystem: Bool

    var isTucked: Bool { placement != .visible }
    var section: MenuBarSection {
        switch placement {
        case .alwaysHidden: .alwaysHidden
        case .hidden, .behindNotch: .notch
        case .visible: .menuBar
        }
    }
}

/// Lists every app's status items, shows them in the notch and forwards clicks: Ice's job.
///
/// NotchHub owns one divider status item. Items left of it are the hidden section; while hiding,
/// the divider grows to 10,000pt and pushes them off-screen, so they only live in the notch.
@MainActor @Observable
final class MenuBarManager {
    // State below is written only by this type and its +Scanning and +Actions extensions:
    // `private(set)` can't span files, so it is internal. Views only read it.
    var items: [MenuBarItem] = []
    var isTrusted = AXIsProcessTrusted()
    var canCaptureScreen = CGPreflightScreenCaptureAccess()
    var isBusy = false
    private(set) var isHidingSection: Bool
    /// Shown in the tray when an action can't be done; cleared by the next action.
    var lastError: String?

    @ObservationIgnored var elements: [String: AXUIElement] = [:]
    @ObservationIgnored var windows: [StatusWindow] = []
    @ObservationIgnored var divider: NSStatusItem
    /// Left of the divider; items left of it stay hidden even while the hidden section is shown.
    @ObservationIgnored let alwaysHiddenDivider: NSStatusItem
    @ObservationIgnored var alwaysHiddenFrame: CGRect?
    @ObservationIgnored var alwaysHiddenWindowID: CGWindowID?
    /// The divider's own frame, read through Accessibility: on macOS 26 Control Center hosts the
    /// status item's window, so the local button window doesn't report where it really is.
    @ObservationIgnored var dividerFrame: CGRect?
    /// The divider's window keeps its id while its length changes; frames don't.
    @ObservationIgnored var dividerWindowID: CGWindowID?
    /// A scan queries every running app and captures every item, so it's shared and reused.
    @ObservationIgnored var scanTask: Task<Void, Never>?
    @ObservationIgnored var lastScan: Date?
    @ObservationIgnored var appsChanged = true
    /// A click is waiting for its menu to close; moves and other clicks wait their turn.
    @ObservationIgnored var isPressing = false
    @ObservationIgnored var rehideTask: Task<Void, Never>?
    @ObservationIgnored let dividerClick = ClickTarget()

    static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "menubar")
    static let systemBundles: Set<String> = ["com.apple.controlcenter", "com.apple.systemuiserver"]

    init() {
        isHidingSection = UserDefaults.standard.bool(forKey: SettingsKey.menuBarHiding)
        divider = Self.makeDivider()
        // Created second, so macOS places it left of everything: the section starts out empty.
        alwaysHiddenDivider = Self.makeDivider(name: Self.alwaysHiddenName, title: Self.alwaysHiddenTitle)
        dividerClick.action = { [weak self] in self?.setHiding(!(self?.isHidingSection ?? true)) }
        divider.button?.target = dividerClick
        divider.button?.action = #selector(ClickTarget.fire)
        applyHiding()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appsChanged = true }
            }
        }
    }

    nonisolated static let dividerName = "NotchHubDivider"
    nonisolated static let dividerTitle = "│"
    nonisolated static let alwaysHiddenName = "NotchHubAlwaysHidden"
    /// A different glyph so the scan can tell the two dividers apart.
    nonisolated static let alwaysHiddenTitle = "┊"

    static func makeDivider(name: String = dividerName, title: String = dividerTitle) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = name
        item.button?.title = title
        item.button?.appearsDisabled = true
        return item
    }

    var tuckableCount: Int { items.filter { $0.isMovable && $0.placement == .visible }.count }
    /// Tuck-all has run; after that, items left in the menu bar are the user's choice.
    var hasTuckedAll: Bool { UserDefaults.standard.bool(forKey: SettingsKey.menuBarTucked) }

    #if DEBUG
    func debugClickDivider() { divider.button?.performClick(nil) }
    #endif

    /// Also what clicking the divider does, as in Ice.
    func setHiding(_ hide: Bool) {
        isHidingSection = hide
        UserDefaults.standard.set(hide, forKey: SettingsKey.menuBarHiding)
        applyHiding()
        rehideTask?.cancel()
        let delay = UserDefaults.standard.double(forKey: SettingsKey.menuBarRehideAfter)
        guard !hide, delay > 0 else { return }
        rehideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.setHiding(true)
        }
    }

    func applyHiding() {
        divider.length = isHidingSection ? Self.hidingLength : NSStatusItem.variableLength
        alwaysHiddenDivider.length = Self.hidingLength
        // macOS 27 folds hidden items behind its own overflow arrow, and shows them all while
        // the arrow is expanded: it stays collapsed while hiding.
        if Self.usesMenuBarAgent { Self.setOverflow(expanded: !isHidingSection) }
    }

    func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt"  // kAXTrustedCheckOptionPrompt, a global var Swift 6 rejects
        isTrusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func requestScreenCapture() {
        canCaptureScreen = CGRequestScreenCaptureAccess()
    }


}

/// NSStatusItem buttons need an Objective-C target.
final class ClickTarget: NSObject {
    var action: () -> Void = {}
    @objc func fire() { action() }
}
