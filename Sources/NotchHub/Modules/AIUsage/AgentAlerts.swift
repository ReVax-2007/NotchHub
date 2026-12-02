import AppKit
import Darwin
import Observation
import os

/// "Claude needs you" and "Claude finished", pushed by Claude Code's own hooks instead of
/// guessed from transcript timestamps. The hook runs this app's binary with `--agent-hook`
/// (see `AgentHookRelay`), which hands the event over a private socket (`AgentEventSocket`).
@MainActor @Observable
final class AgentAlerts {
    struct Alert: Identifiable, Equatable {
        enum Kind { case needsInput, finished }
        let id: String  // Claude Code session id: one alert per session
        let kind: Kind
        let project: String
        let message: String
        /// The app Claude Code runs in (terminal, editor or the Claude app), to jump back to it.
        let appBundleID: String?
        let date: Date
    }

    private(set) var alerts: [Alert] = []
    private static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "agents")

    /// A session killed while waiting never sends another event, so alerts don't live forever.
    static let lifetimes: [Alert.Kind: TimeInterval] = [.needsInput: 2 * 3600, .finished: 30 * 60]

    @ObservationIgnored private let socket = AgentEventSocket()
    @ObservationIgnored private var pruneTimer: Timer?

    init() {
        socket.start { [weak self] info in self?.receive(info) }
        // Switching to an app means its finished sessions have been seen. Bells stay: with two
        // sessions in one terminal, the one in the other tab may still be waiting.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                self?.alerts.removeAll { $0.kind == .finished && $0.appBundleID != nil && $0.appBundleID == bundleID }
            }
        }
    }

    var mostUrgent: Alert? {
        alerts.first { $0.kind == .needsInput } ?? alerts.first
    }

    func open(_ alert: Alert) {
        alerts.removeAll { $0.id == alert.id }
        guard let bundleID = alert.appBundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        app.activate()
    }

    func dismissAll() { alerts.removeAll() }

    func prune(now: Date = .now) {
        alerts.removeAll { now.timeIntervalSince($0.date) > Self.lifetimes[$0.kind, default: 0] }
        if alerts.isEmpty { pruneTimer?.invalidate(); pruneTimer = nil }
    }

    func receive(_ info: [String: String]) {
        guard let session = info["session"], let event = info["event"] else { return }
        let existing = alerts.first { $0.id == session }
        let kind: Alert.Kind
        switch event {
        case "Notification":
            // Claude Code's reminder that a finished session is idle isn't a new request.
            let idle = info["type"] == "idle_prompt" || (info["message"] ?? "").localizedCaseInsensitiveContains("waiting for your input")
            if idle, existing?.kind == .finished { return }
            kind = idle ? .finished : .needsInput
        case "Stop":
            kind = .finished
        case "UserPromptSubmit", "SessionEnd":
            alerts.removeAll { $0.id == session }  // back in that session, or it's gone
            return
        default:
            return
        }
        let bundleID = info["bundle"].flatMap { $0.isEmpty ? nil : $0 }
        // Looking at that app already: a "finished" adds nothing. A bell still shows, since the
        // session may be in a tab you aren't looking at.
        if kind == .finished, let bundleID, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID { return }

        let agent = info["agent"] ?? "Claude Code"
        var project = info["cwd"].map { URL(fileURLWithPath: $0).lastPathComponent } ?? agent
        if info["agent"] != nil, project != agent { project += " · \(agent)" }
        let message = info["message"].flatMap { $0.isEmpty ? nil : $0 }
            ?? (kind == .finished ? "Finished" : "Waiting for you")
        alerts.removeAll { $0.id == session }
        alerts.insert(Alert(id: session, kind: kind, project: project, message: message,
                            appBundleID: bundleID, date: .now), at: 0)
        Self.log.notice("agent alert: \(event, privacy: .public) in \(project, privacy: .public)")
        if pruneTimer == nil {
            pruneTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.prune() }
            }
        }
        if UserDefaults.standard.object(forKey: SettingsKey.agentAlertSound) as? Bool ?? true {
            NSSound(named: kind == .needsInput ? "Glass" : "Tink")?.play()
        }
    }
}

/// What the hook command does: runs as a short-lived process, never starts the app.
enum AgentHookRelay {
    static let argument = "--agent-hook"

    static func run() -> Never {
        let args = Array(CommandLine.arguments.dropFirst(2))
        // Codex's notify: `--agent-hook codex <json>`, nothing on stdin.
        if args.first == "codex" {
            if var info = args.last.flatMap(CodexTurnEvent.info(fromJSON:)) {
                info["bundle"] = ProcessInfo.processInfo.environment["__CFBundleIdentifier"]
                if let data = try? JSONSerialization.data(withJSONObject: info) { AgentEventSocket.send(data) }
            }
            exit(0)
        }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        var info: [String: String] = [:]
        info["event"] = json["hook_event_name"] as? String
        info["session"] = json["session_id"] as? String
        info["cwd"] = json["cwd"] as? String
        info["message"] = json["message"] as? String
        info["type"] = json["notification_type"] as? String
        // macOS sets this for processes started from an app, so it names the terminal or editor.
        info["bundle"] = ProcessInfo.processInfo.environment["__CFBundleIdentifier"]
        if let data = try? JSONSerialization.data(withJSONObject: info) { AgentEventSocket.send(data) }
        exit(0)
    }
}

/// A Unix socket in NotchHub's own Application Support folder (only this user can reach it). The
/// app accepts a connection only from its own executable, so other processes can neither read
/// the events nor fake one.
final class AgentEventSocket: @unchecked Sendable {
    static var path: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/NotchHub/agent.sock").path
    }

    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "dev.notchhub.agent-socket")

    func start(onEvent: @escaping @MainActor ([String: String]) -> Void) {
        let path = Self.path
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = Self.address(path) else { return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else { close(fd); return }
        let ownExecutable = Bundle.main.executablePath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            guard let ownExecutable, Self.peerExecutable(client) == ownExecutable else { return }
            var timeout = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while data.count < 64 * 1024 {
                let n = read(client, &buffer, buffer.count)
                guard n > 0 else { break }
                data.append(buffer, count: n)
            }
            guard let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { onEvent(info) } }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    /// From the relay process. Does nothing when NotchHub isn't running.
    static func send(_ data: Data) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = address(path) else { return }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return }
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        // Stay alive until the app has checked who we are (it closes the connection when done):
        // a peer that has already exited can't be identified, so its event would be dropped.
        shutdown(fd, SHUT_WR)
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var byte: UInt8 = 0
        _ = read(fd, &byte, 1)
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    /// The executable of the process on the other end of `fd`.
    private static func peerExecutable(_ fd: Int32) -> String? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}

/// Adds or removes NotchHub's entries in `~/.claude/settings.json`, leaving everything else alone.
enum AgentHookInstaller {
    static let events = ["Notification", "Stop", "UserPromptSubmit", "SessionEnd"]
    static var settingsURL: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json") }

    static var command: String? { Bundle.main.executablePath.map(command(for:)) }

    /// Claude Code runs hooks through `sh`. If NotchHub has been deleted, the hook does nothing
    /// and succeeds, rather than Claude Code reporting a failing hook after every turn.
    static func command(for executable: String) -> String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        return "test -x \(quoted) && \(quoted) \(AgentHookRelay.argument); exit 0"
    }

    enum Failure: LocalizedError {
        case unreadable, noExecutable
        var errorDescription: String? {
            switch self {
            case .unreadable: "~/.claude/settings.json isn't plain JSON, so NotchHub left it alone."
            case .noExecutable: "Couldn't find NotchHub's own executable."
            }
        }
    }

    enum Status { case notInstalled, installed, stale }

    static var isInstalled: Bool { status() == .installed }

    static func isInstalled(at url: URL) -> Bool { status(at: url) == .installed }

    /// `stale`: some of our hooks are there, but they point at another copy of the app or miss
    /// an event added since. Claude Code only logs a failing hook, so this would go unnoticed.
    static func status(at url: URL = settingsURL, command: String? = command) -> Status {
        guard let settings = try? read(url) else { return .notInstalled }
        let ours = events.flatMap { groups(settings, $0) }.filter(isOurs)
        guard !ours.isEmpty else { return .notInstalled }
        let current = events.allSatisfy { event in
            groups(settings, event).contains { isOurs($0) && commands($0).contains { $0 == command } }
        }
        return current ? .installed : .stale
    }

    /// At launch: rewrite hooks the user already installed if they've gone stale.
    static func repairIfStale() {
        guard status() == .stale else { return }
        try? install()
    }

    static func install(at url: URL = settingsURL, command: String? = command) throws {
        guard let command else { throw Failure.noExecutable }
        var settings = try read(url)
        try backup(url)
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var list = (hooks[event] as? [[String: Any]] ?? []).filter { !isOurs($0) }
            list.append(["hooks": [["type": "command", "command": command]]])
            hooks[event] = list
        }
        settings["hooks"] = hooks
        try write(settings, to: url)
    }

    static func uninstall(at url: URL = settingsURL) throws {
        var settings = try read(url)
        guard var hooks = settings["hooks"] as? [String: Any] else { return }
        try backup(url)
        for event in events {
            let list = (hooks[event] as? [[String: Any]] ?? []).filter { !isOurs($0) }
            hooks[event] = list.isEmpty ? nil : list
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        try write(settings, to: url)
    }

    private static func groups(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    private static func commands(_ group: [String: Any]) -> [String] {
        (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
    }

    private static func isOurs(_ group: [String: Any]) -> Bool {
        commands(group).contains { $0.contains(AgentHookRelay.argument) && $0.contains("NotchHub") }
    }

    private static func read(_ url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url) else { return [:] }  // no file yet
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable }
        return object
    }

    private static func backup(_ url: URL) throws {
        let backup = url.appendingPathExtension("notchhub-backup")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: backup)
        try FileManager.default.copyItem(at: url, to: backup)
    }

    private static func write(_ settings: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }
}
