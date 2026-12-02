import Foundation

/// Codex CLI runs one `notify` program after each turn, with a JSON description of the turn as
/// its last argument. NotchHub's command forwards that to the app, then runs whatever command was
/// there before (kept inline, so removing NotchHub's restores it exactly).
enum CodexNotifyInstaller {
    static var configURL: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/config.toml") }
    static let marker = "notchhub-notify"

    enum Failure: LocalizedError {
        case unsupported, noExecutable
        var errorDescription: String? {
            switch self {
            case .unsupported: "Codex's notify setting is written in a form NotchHub can't safely edit, so it left ~/.codex/config.toml alone."
            case .noExecutable: "Couldn't find NotchHub's own executable."
            }
        }
    }

    enum Status { case notInstalled, installed, stale }

    /// `sh -c script notchhub-notify <previous command…> <json>`: the relay gets the JSON (the
    /// last argument), then the previous command runs with exactly the arguments it would have had.
    static func command(executable: String, previous: [String]) -> [String] {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        let script = #"for j; do :; done; test -x \#(quoted) && \#(quoted) \#(AgentHookRelay.argument) codex "$j"; [ $# -gt 1 ] && exec "$@"; exit 0"#
        return ["/bin/sh", "-c", script, marker] + previous
    }

    static func status(at url: URL = configURL, executable: String? = Bundle.main.executablePath) -> Status {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let line = try? notifyLine(in: text), let array = line.array, isOurs(array) else { return .notInstalled }
        guard let executable else { return .stale }
        return array == command(executable: executable, previous: previous(of: array)) ? .installed : .stale
    }

    static func repairIfStale() {
        guard status() == .stale else { return }
        try? install()
    }

    static func install(at url: URL = configURL, executable: String? = Bundle.main.executablePath) throws {
        guard let executable else { throw Failure.noExecutable }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let line = try notifyLine(in: text)
        let previous = line.array.map { isOurs($0) ? Self.previous(of: $0) : $0 } ?? []
        try write(replacing: line, in: text, with: command(executable: executable, previous: previous), to: url)
    }

    static func uninstall(at url: URL = configURL) throws {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let line = try notifyLine(in: text)
        guard let array = line.array, isOurs(array) else { return }
        let previous = previous(of: array)
        try write(replacing: line, in: text, with: previous.isEmpty ? nil : previous, to: url)
    }

    // MARK: Editing

    private struct Line {
        /// Where the `notify = …` line is, or where to insert one (before the first table).
        let range: Range<String.Index>
        let exists: Bool
        let array: [String]?
    }

    private static func isOurs(_ array: [String]) -> Bool {
        array.count >= 4 && array[0] == "/bin/sh" && array[1] == "-c" && array[3] == marker
    }

    private static func previous(of ours: [String]) -> [String] { Array(ours.dropFirst(4)) }

    /// Finds a top-level, single-line `notify = [ "…", … ]`. Anything else named notify (a
    /// multi-line array, literal strings) is refused rather than guessed at.
    private static func notifyLine(in text: String) throws -> Line {
        var index = text.startIndex
        var firstTable: String.Index?
        while index < text.endIndex {
            let end = text[index...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
            let line = text[index..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") { firstTable = index; break }
            if line.hasPrefix("notify"), let equals = line.firstIndex(of: "="),
               line[..<equals].trimmingCharacters(in: .whitespaces) == "notify" {
                let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                guard let array = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String] else {
                    throw Failure.unsupported
                }
                return Line(range: index..<end, exists: true, array: array)
            }
            index = end
        }
        let insertAt = firstTable ?? text.endIndex
        return Line(range: insertAt..<insertAt, exists: false, array: nil)
    }

    private static func write(replacing line: Line, in text: String, with array: [String]?, to url: URL) throws {
        var replacement = ""
        if let array {
            let data = try JSONSerialization.data(withJSONObject: array, options: [.withoutEscapingSlashes])
            replacement = "notify = " + String(decoding: data, as: UTF8.self) + "\n"
            if !line.exists, line.range.lowerBound != text.startIndex, line.range.lowerBound == text.endIndex,
               !text.hasSuffix("\n") {
                replacement = "\n" + replacement
            }
        }
        var updated = text
        updated.replaceSubrange(line.range, with: replacement)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("notchhub-backup")
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: url, to: backup)
        }
        try updated.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Codex's turn summary, as passed to the notify program.
enum CodexTurnEvent {
    static func info(fromJSON text: String) -> [String: String]? {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              json["type"] as? String == "agent-turn-complete" else { return nil }
        var info: [String: String] = ["event": "Stop", "agent": "Codex"]
        info["session"] = "codex:" + ((json["thread-id"] as? String) ?? (json["turn-id"] as? String) ?? "turn")
        info["cwd"] = json["cwd"] as? String
        if let message = json["last-assistant-message"] as? String {
            let firstLine = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            info["message"] = firstLine.count > 140 ? String(firstLine.prefix(139)) + "…" : firstLine
        }
        return info
    }
}
