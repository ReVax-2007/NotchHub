import Foundation
import Security
import os

/// Reads the response of Anthropic's `GET /api/oauth/usage`: one object per limit window, each
/// with `utilization` (percent of the limit used) and `resets_at`. Windows the account doesn't
/// have are null or missing.
enum ClaudeLimitsParser {
    private static let windows: [(key: String, label: String)] = [
        ("five_hour", "Session"), ("seven_day", "Weekly"),
        ("seven_day_opus", "Opus weekly"), ("seven_day_sonnet", "Sonnet weekly"),
    ]

    /// Nil when the answer lists no limits (some team and enterprise plans) or isn't JSON.
    static func windows(from data: Data) -> [UsageWindow]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let result: [UsageWindow] = windows.compactMap { key, label in
            guard let window = object[key] as? [String: Any],
                  let percent = (window["utilization"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (window["resets_at"] as? String).flatMap(parseDate)
            return UsageWindow(label: label, usedFraction: min(max(percent / 100, 0), 1), resetsAt: resets,
                               detail: "\(Int(percent.rounded()))% of your plan's limit")
        }
        return result.isEmpty ? nil : result
    }

    /// The API sends microseconds, which ISO8601DateFormatter rejects: keep milliseconds.
    private static func parseDate(_ string: String) -> Date? {
        let trimmed = string.replacing(#/(\.\d{3})\d+/#) { $0.output.1 }
        return ISO8601.parse(trimmed)
    }
}

/// Claude Code's own sign-in, from the keychain item it keeps ("Claude Code-credentials", with a
/// suffix when it runs with a custom config folder), or from `~/.claude/.credentials.json`
/// where it keeps the sign-in in a file instead.
/// NotchHub never refreshes the token: a refresh rotates Claude Code's sign-in and could log it
/// out. An expired token just means falling back to the local estimate until Claude Code renews it.
///
/// The secret is read through `/usr/bin/security`, the tool Claude Code itself uses to write the
/// item, so the item's access list already allows it. Reading it directly would put NotchHub's
/// own build on that list, and macOS pins a build without an Apple team ID by its exact code
/// hash: every rebuild would then ask for the keychain again. Only the installed app reads it at
/// all; tests run outside an app bundle and never touch it.
enum ClaudeCredentials {
    static let service = "Claude Code-credentials"
    static let tool = "/usr/bin/security"

    enum Failure: Error, Equatable { case denied, unavailable }

    /// Every stored copy: keychain copies newest first, then the credentials file.
    static func stored() -> Result<[Data], Failure> {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return .failure(.unavailable) }
        var result: [Data] = []
        for item in keychainItems() {
            switch read(service: item.service, account: item.account) {
            case .success(let data): result.append(data)
            case .failure(.denied): return .failure(.denied)
            case .failure(.unavailable): continue  // e.g. right after wake, when the keychain is still locked
            }
        }
        if let file = try? Data(contentsOf: credentialsFile) { result.append(file) }
        if result.isEmpty { ClaudeLimitsClient.log.notice("no Claude Code sign-in in the keychain or \(credentialsFile.path, privacy: .public)") }
        return result.isEmpty ? .failure(.unavailable) : .success(result)
    }

    static var credentialsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/.credentials.json")
    }

    /// Claude Code's keychain items, newest first. Attributes only: listing needs no keychain access.
    private static func keychainItems() -> [(service: String, account: String)] {
        let listQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true,
        ]
        var listed: CFTypeRef?
        let listStatus = SecItemCopyMatching(listQuery as CFDictionary, &listed)
        guard listStatus == errSecSuccess, let items = listed as? [[String: Any]] else {
            ClaudeLimitsClient.log.notice("keychain list failed: \(listStatus, privacy: .public)")
            return []
        }
        let found = items
            .filter { isCredentialsService($0[kSecAttrService as String] as? String) }
            .sorted { ($0[kSecAttrModificationDate as String] as? Date ?? .distantPast) > ($1[kSecAttrModificationDate as String] as? Date ?? .distantPast) }
            .compactMap { item -> (String, String)? in
                guard let service = item[kSecAttrService as String] as? String,
                      let account = item[kSecAttrAccount as String] as? String else { return nil }
                return (service, account)
            }
        ClaudeLimitsClient.log.notice("found \(found.count, privacy: .public) Claude Code keychain items: \(found.map(\.0).joined(separator: ", "), privacy: .public)")
        return found
    }

    /// "Claude Code-credentials", or that name with a suffix ("Claude Code-credentials-1a2b3c4d").
    static func isCredentialsService(_ name: String?) -> Bool {
        guard let name else { return false }
        return name == service || name.hasPrefix(service + "-")
    }

    /// One copy's secret, through `security find-generic-password -w`. Nothing it prints is logged.
    private static func read(service: String, account: String) -> Result<Data, Failure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["find-generic-password", "-s", service, "-a", account, "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            ClaudeLimitsClient.log.notice("keychain tool didn't start")
            return .failure(.unavailable)
        }
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            ClaudeLimitsClient.log.notice("keychain read failed: \(process.terminationStatus, privacy: .public)")
            return .failure(failure(forExitStatus: process.terminationStatus))
        }
        return secret(fromToolOutput: printed).map(Result.success) ?? .failure(.unavailable)
    }

    /// `security` exits with the low byte of the keychain error: 128 is errSecUserCanceled
    /// (-128) and 51 is errSecAuthFailed (-25293), both a refusal. Anything else may pass.
    static func failure(forExitStatus status: Int32) -> Failure {
        status == 128 || status == 51 ? .denied : .unavailable
    }

    /// `-w` prints the secret followed by a newline, or as hex when it isn't plain text.
    static func secret(fromToolOutput output: Data) -> Data? {
        var text = String(decoding: output, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if text.first == "{" { return Data(text.utf8) }
        guard text.count.isMultiple(of: 2), text.allSatisfy(\.isHexDigit) else { return Data(text.utf8) }
        var bytes = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    /// The access token of the copy that expires last, if it's still valid for another minute.
    static func token(from credentials: [Data], now: Date) -> String? {
        credentials.compactMap { data -> (token: String, expires: Date)? in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let oauth = object["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String,
                  let expiresMs = (oauth["expiresAt"] as? NSNumber)?.doubleValue else { return nil }
            return (token, Date(timeIntervalSince1970: expiresMs / 1000))
        }
        .filter { $0.expires > now + 60 }
        .max { $0.expires < $1.expires }?.token
    }
}

/// When to ask Anthropic again and which answer to show. Only successes are kept: a failed
/// request leaves the last good answer on screen for a while instead of replacing it.
struct LimitsSchedule {
    static let reuseFor: TimeInterval = 5 * 60
    /// How long a good answer may stand in while requests fail.
    static let keepFor: TimeInterval = 30 * 60

    enum Outcome: Equatable {
        case success([UsageWindow])
        /// Offline, timed out, or still waiting for keychain access: try again on the next refresh.
        case transient
        /// Anthropic answered with an error (rate limited, signed out): wait the usual interval.
        case rejected
    }

    private(set) var lastGood: (date: Date, windows: [UsageWindow])?
    private var nextAttempt = Date.distantPast

    func isDue(_ now: Date) -> Bool { now >= nextAttempt }

    mutating func record(_ outcome: Outcome, at now: Date) {
        switch outcome {
        case .success(let windows):
            lastGood = (now, windows)
            nextAttempt = now + Self.reuseFor
        case .transient: nextAttempt = now
        case .rejected: nextAttempt = now + Self.reuseFor
        }
    }

    func current(_ now: Date) -> (date: Date, windows: [UsageWindow])? {
        guard let lastGood, now.timeIntervalSince(lastGood.date) < Self.keepFor else { return nil }
        return lastGood
    }
}

/// Asks Anthropic for the signed-in account's limits, at most every five minutes.
actor ClaudeLimitsClient {
    static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "limits")
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    private var token: String?
    private var schedule = LimitsSchedule()
    /// The keychain read in progress. It blocks until macOS's prompt is answered, which can take
    /// hours, so it runs on its own thread and refreshes don't wait for it.
    private var credentialRead: Task<Result<[Data], ClaudeCredentials.Failure>, Never>?
    private let session = URLSession(configuration: .ephemeral)

    /// The latest good answer and when it came. Nil when turned off, declined, signed out, or
    /// failing for longer than `LimitsSchedule.keepFor`: the caller falls back to its estimate.
    func limits(now: Date) async -> (date: Date, windows: [UsageWindow])? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: SettingsKey.claudeServerLimits) as? Bool ?? true,
              !defaults.bool(forKey: SettingsKey.claudeKeychainDenied) else {
            ClaudeLimitsStatus.report(defaults.bool(forKey: SettingsKey.claudeKeychainDenied) ? .keychainDenied : .off)
            return nil
        }
        if schedule.isDue(now) {
            schedule.record(await fetch(now: now), at: now)
        }
        return schedule.current(now)
    }

    private func fetch(now: Date) async -> LimitsSchedule.Outcome {
        if token == nil {
            let read = credentialRead ?? Task {
                await withCheckedContinuation { done in
                    DispatchQueue.global(qos: .utility).async { done.resume(returning: ClaudeCredentials.stored()) }
                }
            }
            credentialRead = read
            guard let result = await Waiting.value(of: read, timeout: .seconds(2)) else {
                Self.log.notice("waiting for keychain access")
                ClaudeLimitsStatus.report(.waitingForKeychain)
                return .transient
            }
            credentialRead = nil
            switch result {
            case .success(let credentials):
                token = ClaudeCredentials.token(from: credentials, now: now)
                if token == nil { Self.log.notice("no unexpired token in \(credentials.count, privacy: .public) keychain copies") }
            case .failure(.denied):
                UserDefaults.standard.set(true, forKey: SettingsKey.claudeKeychainDenied)
                ClaudeLimitsStatus.report(.keychainDenied)
                return .rejected
            case .failure(.unavailable):
                ClaudeLimitsStatus.report(.signedOut)
                return .transient
            }
        }
        // An expired token is renewed by Claude Code, not by NotchHub: read the keychain again later.
        guard let token else {
            ClaudeLimitsStatus.report(.signedOut)
            return .rejected
        }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 10)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do {
            let (body, response) = try await session.data(for: request)
            (data, status) = (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            Self.log.notice("usage request failed: \(error.localizedDescription, privacy: .public)")
            ClaudeLimitsStatus.report(.offline(since: schedule.current(now)?.date))
            return .transient
        }
        Self.log.notice("usage request answered \(status, privacy: .public)")
        guard status == 200 else {
            Self.log.notice("usage error body: \(String(decoding: data.prefix(300), as: UTF8.self), privacy: .public)")
            if status == 401 { self.token = nil }  // expired or rotated: read the keychain again next time
            ClaudeLimitsStatus.report(status == 401 || status == 403 ? .signedOut : .rejected(status))
            return .rejected
        }
        guard let windows = ClaudeLimitsParser.windows(from: data) else {
            ClaudeLimitsStatus.report(.noLimits)
            return .rejected
        }
        ClaudeLimitsStatus.report(.checked(now))
        return .success(windows)
    }
}

/// What the last limits check found, for Settings and the setup checklist.
@MainActor @Observable
final class ClaudeLimitsStatus {
    static let shared = ClaudeLimitsStatus()

    enum State: Equatable {
        case notChecked, off, checked(Date), waitingForKeychain, keychainDenied, signedOut, noLimits
        case offline(since: Date?)
        case rejected(Int)
    }

    private(set) var state: State = .notChecked

    nonisolated static func report(_ state: State) {
        Task { @MainActor in shared.state = state }
    }

    var isWorking: Bool { if case .checked = state { true } else { false } }

    /// One line for Settings. `.checked` is shown with a live relative time by the view.
    var message: String {
        switch state {
        case .notChecked: "Not checked yet."
        case .off: "Off. The rings show an estimate from your transcripts."
        case .checked(let date): "Checked at \(date.formatted(date: .omitted, time: .shortened))."
        case .waitingForKeychain: "Waiting for keychain access: if macOS shows a prompt for \"security\", choose Always Allow."
        case .keychainDenied: "Keychain access was declined. Turn this off and on to be asked again."
        case .signedOut: "Claude Code isn't signed in, or its sign-in has expired. Using Claude Code renews it."
        case .noLimits: "Anthropic lists no limits for this plan, so the rings show an estimate."
        case .offline(let since):
            since.map { "Offline. Showing limits from \($0.formatted(date: .omitted, time: .shortened))." } ?? "Offline. Showing an estimate."
        case .rejected(429): "Anthropic is limiting requests. Trying again in five minutes."
        case .rejected(let code): "Anthropic answered with error \(code). Trying again in five minutes."
        }
    }
}

enum Waiting {
    /// The task's result if it finishes within `timeout`, else nil. The task keeps running either
    /// way, so a later call can pick up its result.
    static func value<T: Sendable>(of task: Task<T, Never>, timeout: Duration) async -> T? {
        let claimed = OSAllocatedUnfairLock(initialState: false)
        func claim() -> Bool { claimed.withLock { done in defer { done = true }; return !done } }
        return await withCheckedContinuation { (result: CheckedContinuation<T?, Never>) in
            Task { let value = await task.value; if claim() { result.resume(returning: value) } }
            Task { try? await Task.sleep(for: timeout); if claim() { result.resume(returning: nil) } }
        }
    }
}
