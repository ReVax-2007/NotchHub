import AppKit

// Claude Code hook: forward the event and exit without starting the app.
if CommandLine.arguments.dropFirst().first == AgentHookRelay.argument { AgentHookRelay.run() }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // no Dock icon; Info.plist also sets LSUIElement
    app.mainMenu = EditMenu.mainMenu()  // copy and paste in text fields
    app.run()
}
