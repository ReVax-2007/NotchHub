import Foundation

enum AntigravityStatusParser {
    struct Status: Equatable {
        let plan: String?
        let windows: [UsageWindow]
    }

    struct InvalidPayload: Error {}

    /// Parses `GetUserStatus`: one quota per model, as `remainingFraction` plus `resetTime`.
    /// A model at zero omits `remainingFraction` entirely (proto3 default), so absent means empty.
    static func parse(_ data: Data) throws -> Status {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = root["userStatus"] as? [String: Any] else { throw InvalidPayload() }
        let plan = ((status["planStatus"] as? [String: Any])?["planInfo"] as? [String: Any])?["planName"] as? String
        let configs = ((status["cascadeModelConfigData"] as? [String: Any])?["clientModelConfigs"] as? [[String: Any]]) ?? []
        var seen = Set<String>()
        let windows = configs.compactMap { config -> UsageWindow? in
            // Disabled models report an empty quotaInfo; they have no quota rather than none left.
            guard config["disabled"] as? Bool != true,
                  let rawLabel = config["label"] as? String,
                  let quota = config["quotaInfo"] as? [String: Any], !quota.isEmpty else { return nil }
            // "Model (High)" / "Model (Low)" are effort levels sharing one quota.
            let label = rawLabel.replacing(#/\s*\([^)]*\)$/#, with: "")
            guard seen.insert(label).inserted else { return nil }
            let remaining = (quota["remainingFraction"] as? NSNumber)?.doubleValue ?? 0
            let used = min(max(1 - remaining, 0), 1)
            return UsageWindow(label: label, usedFraction: used,
                               resetsAt: (quota["resetTime"] as? String).flatMap(ISO8601.parse),
                               detail: String(format: "%.0f%% left", remaining * 100))
        }
        return Status(plan: plan, windows: windows.sorted { ($0.usedFraction ?? 0) > ($1.usedFraction ?? 0) })
    }
}

/// Antigravity keeps no quota on disk; its bundled language server answers `GetUserStatus` on a
/// random localhost port, guarded by a CSRF token passed on its command line. Both are read from
/// the running process, and the request never leaves 127.0.0.1.
actor AntigravityUsageProvider: UsageProvider {
    private struct Server { let pid: Int32; let token: String; let port: Int }
    /// Found once per language server process: `ps` and `lsof` run again only when it restarts.
    private var server: Server?

    func fetch(now: Date) async -> ProviderUsage {
        var usage = ProviderUsage(id: "antigravity", name: "Antigravity")
        if let cached = server, kill(cached.pid, 0) == 0,
           let status = await Self.status(port: cached.port, token: cached.token) {
            return Self.fill(usage, with: status)
        }
        server = nil
        guard let found = await Self.findLanguageServer() else {
            usage.state = .unavailable("Antigravity isn't running")
            return usage
        }
        for port in await Self.listeningPorts(pid: found.pid) {
            guard let status = await Self.status(port: port, token: found.token) else { continue }
            server = Server(pid: found.pid, token: found.token, port: port)
            return Self.fill(usage, with: status)
        }
        usage.state = .unavailable("Antigravity's language server didn't answer")
        return usage
    }

    private static func status(port: Int, token: String) async -> AntigravityStatusParser.Status? {
        guard let data = await requestStatus(port: port, token: token) else { return nil }
        return try? AntigravityStatusParser.parse(data)
    }

    private static func fill(_ usage: ProviderUsage, with status: AntigravityStatusParser.Status) -> ProviderUsage {
        var usage = usage
        usage.windows = status.windows
        usage.subtitle = status.plan.map { "\($0) plan" } ?? ""
        if status.windows.isEmpty { usage.state = .unavailable("No model quotas reported") }
        return usage
    }

    private static func findLanguageServer() async -> (pid: Int32, token: String)? {
        guard let out = await Shell.run("/bin/ps", ["-axww", "-o", "pid=,command="]) else { return nil }
        for line in out.split(separator: "\n") where line.contains("language_server") && line.contains("antigravity") {
            let parts = line.split(separator: " ")
            guard let pid = parts.first.flatMap({ Int32($0) }),
                  let flag = parts.firstIndex(of: "--csrf_token"), flag + 1 < parts.count else { continue }
            return (pid, String(parts[flag + 1]))
        }
        return nil
    }

    private static func listeningPorts(pid: Int32) async -> [Int] {
        guard let out = await Shell.run("/usr/sbin/lsof", ["-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:LISTEN", "-Fn"]) else { return [] }
        return out.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("n127.0.0.1:") || line.hasPrefix("n[::1]:") || line.hasPrefix("n*:") else { return nil }
            return line.split(separator: ":").last.flatMap { Int($0) }
        }
    }

    private static func requestStatus(port: Int, token: String) async -> Data? {
        guard let url = URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.httpBody = Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en"}}"#.utf8)
        guard let (data, response) = try? await LoopbackSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// The language server uses a self-signed certificate. Trust it only for the loopback address;
/// every other host goes through normal validation.
final class LoopbackSession: NSObject, URLSessionDelegate, @unchecked Sendable {
    static let shared: URLSession = URLSession(configuration: .ephemeral, delegate: LoopbackSession(), delegateQueue: nil)

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == "127.0.0.1",
              let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}

enum Shell {
    /// Runs a tool with fixed arguments (no shell) and returns stdout. The wait happens on a GCD
    /// thread, not one of Swift concurrency's few shared threads.
    static func run(_ path: String, _ args: [String]) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: runBlocking(path, args)) }
        }
    }

    /// Runs a tool for its effect and returns its exit status (-1 if it couldn't start).
    static func status(_ path: String, _ args: [String]) async -> Int32 {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = args
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return done.resume(returning: -1) }
                process.waitUntilExit()
                done.resume(returning: process.terminationStatus)
            }
        }
    }

    private static func runBlocking(_ path: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
