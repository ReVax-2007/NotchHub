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

/// Claude Code's own sign-in, from the keychain item it keeps ("Claude Code-credentials").
/// NotchHub never refreshes the token: a refresh rotates Claude Code's sign-in and could log it
/// out. An expired token just means falling back to the local estimate until Claude Code renews it.
enum ClaudeCredentials {
    static let service = "Claude Code-credentials"

    enum Failure: Error { case denied, unavailable }

    /// Every stored copy, newest first. The first read shows macOS's keychain prompt.
    static func stored() -> Result<[Data], Failure> {
        let listQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true,
        ]
        var listed: CFTypeRef?
        let listStatus = SecItemCopyMatching(listQuery as CFDictionary, &listed)
        guard listStatus == errSecSuccess, let items = listed as? [[String: Any]] else {
            ClaudeLimitsClient.log.notice("keychain list failed: \(listStatus, privacy: .public)")
            return .failure(.unavailable)
        }
        let accounts = items
            .sorted { ($0[kSecAttrModificationDate as String] as? Date ?? .distantPast) > ($1[kSecAttrModificationDate as String] as? Date ?? .distantPast) }
            .compactMap { $0[kSecAttrAccount as String] as? String }

        var result: [Data] = []
        for account in accounts {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecMatchLimit as String: kSecMatchLimitOne,
                kSecReturnData as String: true,
            ]
            var data: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &data)
            if status != errSecSuccess { ClaudeLimitsClient.log.notice("keychain read failed: \(status, privacy: .public)") }
            switch status {
            case errSecSuccess: if let data = data as? Data { result.append(data) }
            case errSecUserCanceled, errSecAuthFailed: return .failure(.denied)
            default: continue  // e.g. right after wake, when macOS can't show the prompt yet
            }
        }
        return result.isEmpty ? .failure(.unavailable) : .success(result)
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

/// Asks Anthropic for the signed-in account's limits, at most every five minutes.
actor ClaudeLimitsClient {
    static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "limits")
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let reuseFor: TimeInterval = 5 * 60

    private var token: String?
    private var last: (date: Date, windows: [UsageWindow]?)?
    private let session = URLSession(configuration: .ephemeral)

    /// Nil when turned off, declined, signed out or unreachable: the caller falls back to its estimate.
    func limits(now: Date) async -> [UsageWindow]? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: SettingsKey.claudeServerLimits) as? Bool ?? true,
              !defaults.bool(forKey: SettingsKey.claudeKeychainDenied) else { return nil }
        if let last, now.timeIntervalSince(last.date) < Self.reuseFor { return last.windows }

        let windows = await fetch(now: now)
        last = (now, windows)
        return windows
    }

    private func fetch(now: Date) async -> [UsageWindow]? {
        if token == nil {
            switch ClaudeCredentials.stored() {
            case .success(let credentials):
                token = ClaudeCredentials.token(from: credentials, now: now)
                if token == nil { Self.log.notice("no unexpired token in \(credentials.count, privacy: .public) keychain copies") }
            case .failure(.denied):
                UserDefaults.standard.set(true, forKey: SettingsKey.claudeKeychainDenied)
                return nil
            case .failure(.unavailable): return nil
            }
        }
        guard let token else { return nil }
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
            return nil
        }
        Self.log.notice("usage request answered \(status, privacy: .public)")
        if status != 200 { Self.log.notice("usage error body: \(String(decoding: data.prefix(300), as: UTF8.self), privacy: .public)") }
        if status == 401 { self.token = nil }  // expired or rotated: read the keychain again next time
        return status == 200 ? ClaudeLimitsParser.windows(from: data) : nil
    }
}
