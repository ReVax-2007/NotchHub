import AppKit
import MetricKit
import os

/// Crash, hang and resource reports from MetricKit, saved as JSON in Application Support so
/// they can be attached to an issue. macOS delivers them at most once a day, and after a crash
/// on the next launch. Nothing is sent anywhere.
final class Diagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Diagnostics()
    static let keep = 30
    private static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "diagnostics")

    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "NotchHub/diagnostics")
    }

    func start() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            save(payload.jsonRepresentation(), kind: "diagnostic", at: payload.timeStampEnd)
        }
    }

    private func save(_ json: Data, kind: String, at date: Date) {
        guard let folder = Self.folder else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try json.write(to: folder.appending(path: Self.fileName(kind: kind, at: date)))
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            for old in Self.toDelete(files, keep: Self.keep) {
                try? FileManager.default.removeItem(at: folder.appending(path: old))
            }
            Self.log.info("saved a \(kind, privacy: .public) report")
        } catch {
            Self.log.error("couldn't save a report: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// "diagnostic-2026-12-03T14.05.00.json": sorts by time, and has no colons for Finder.
    static func fileName(kind: String, at date: Date) -> String {
        let stamp = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
            .dateSeparator(.dash).timeSeparator(.colon))
        return "\(kind)-\(stamp.replacingOccurrences(of: ":", with: ".")).json"
    }

    /// The oldest report files beyond the newest `keep`.
    static func toDelete(_ files: [String], keep: Int) -> [String] {
        // Every name is "diagnostic-<time>", so newest first is a plain reverse sort.
        let reports = files.filter { $0.hasSuffix(".json") }.sorted(by: >)
        return Array(reports.dropFirst(keep))
    }

    static var reportCount: Int {
        guard let folder else { return 0 }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.count
    }

    @MainActor static func reveal() {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
