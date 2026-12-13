#if DEBUG
import AppKit
import ApplicationServices

/// Debug builds only: writes what Accessibility exposes about the menu bar, for working out
/// how macOS versions host status items. Triggered by the "x|ax" debug notification.
enum DebugAXDump {
    static func run(to path: String) {
        var out: [String] = ["trusted=\(AXIsProcessTrusted()) os=\(ProcessInfo.processInfo.operatingSystemVersionString)"]
        var pids: [(pid_t, String)] = NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0.bundleIdentifier ?? $0.localizedName ?? "?") }
        // Daemons such as MenuBarAgent aren't "running applications"; find them by name.
        for name in ["MenuBarAgent", "ControlCenter", "SystemUIServer", "WindowServer"] {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", name]
            let pipe = Pipe(); p.standardOutput = pipe
            try? p.run(); p.waitUntilExit()
            for line in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") {
                if let pid = pid_t(line), !pids.contains(where: { $0.0 == pid }) { pids.append((pid, name)) }
            }
        }
        for (pid, name) in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            for barAttr in ["AXExtrasMenuBar", "AXMenuBar"] {
                guard let bar: AXUIElement = value(app, barAttr) else { continue }
                let kids: [AXUIElement] = value(bar, kAXChildrenAttribute) ?? []
                if barAttr == "AXMenuBar" && name != "MenuBarAgent" { continue }
                out.append("== \(name) pid=\(pid) \(barAttr) children=\(kids.count) barAttrs=\(names(bar))")
                for (i, kid) in kids.enumerated() { out.append(describe(kid, index: i, depth: 1)) }
            }
            if name == "MenuBarAgent" {
                out.append("== MenuBarAgent app attrs=\(names(app))")
                let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
                out.append("   windows=\(windows.count)")
                let kids: [AXUIElement] = value(app, kAXChildrenAttribute) ?? []
                for (i, kid) in kids.enumerated() { out.append(describe(kid, index: i, depth: 1, recurse: 2)) }
            }
        }
        try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// Presses child `index` of `pid`'s extras menu bar ("x|axpress|<pid>|<index>").
    static func press(pid: pid_t, index: Int) {
        let app = AXUIElementCreateApplication(pid)
        guard let bar: AXUIElement = value(app, "AXExtrasMenuBar"),
              let kids: [AXUIElement] = value(bar, kAXChildrenAttribute), kids.indices.contains(index) else { return }
        let result = AXUIElementPerformAction(kids[index], kAXPressAction as CFString)
        NSLog("NotchHub debug axpress %d[%d] -> %d", pid, index, result.rawValue)
    }

    private static func describe(_ e: AXUIElement, index: Int, depth: Int, recurse: Int = 0) -> String {
        let pad = String(repeating: "  ", count: depth)
        var pid: pid_t = 0; AXUIElementGetPid(e, &pid)
        let role: String = value(e, kAXRoleAttribute) ?? "-"
        let sub: String = value(e, kAXSubroleAttribute) ?? "-"
        let title: String = value(e, kAXTitleAttribute) ?? ""
        let desc: String = value(e, kAXDescriptionAttribute) ?? ""
        let help: String = value(e, kAXHelpAttribute) ?? ""
        let ident: String = value(e, kAXIdentifierAttribute) ?? ""
        var actions: CFArray?; AXUIElementCopyActionNames(e, &actions)
        var line = "\(pad)[\(index)] pid=\(pid) role=\(role) sub=\(sub) title=\"\(title)\" desc=\"\(desc)\" help=\"\(help)\" id=\"\(ident)\" frame=\(frame(e)) actions=\((actions as? [String]) ?? []) attrs=\(names(e))"
        if recurse > 0, let kids: [AXUIElement] = value(e, kAXChildrenAttribute) {
            for (i, k) in kids.prefix(60).enumerated() { line += "\n" + describe(k, index: i, depth: depth + 1, recurse: recurse - 1) }
        }
        return line
    }

    private static func names(_ e: AXUIElement) -> [String] {
        var n: CFArray?; AXUIElementCopyAttributeNames(e, &n); return (n as? [String]) ?? []
    }

    private static func frame(_ e: AXUIElement) -> String {
        var p = CGPoint.zero, s = CGSize.zero
        if let v: AXValue = value(e, kAXPositionAttribute) { AXValueGetValue(v, .cgPoint, &p) }
        if let v: AXValue = value(e, kAXSizeAttribute) { AXValueGetValue(v, .cgSize, &s) }
        return "\(Int(p.x)),\(Int(p.y)) \(Int(s.width))x\(Int(s.height))"
    }

    private static func value<T>(_ e: AXUIElement, _ a: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success else { return nil }
        return v as? T
    }
}
#endif
