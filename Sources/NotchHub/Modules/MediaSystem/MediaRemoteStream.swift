import AppKit
import os

/// An app with a media session, playing or paused.
struct PlayerSource: Equatable, Hashable {
    /// The app people know (a browser rather than its helper process).
    var app: String
    /// The bundle id commands go to.
    var send: String
}

/// One report from the bridge: whatever the system's Now Playing shows, from any app (Music,
/// Spotify, YouTube in a browser, podcasts, video players).
struct NowPlayingSnapshot: Equatable {
    var bundleID: String?
    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool
    var duration: TimeInterval?
    var elapsed: TimeInterval?
    /// When `elapsed` was measured.
    var timestamp: Date?
    var rate: Double
    /// Present only on the first report of a track.
    var artwork: Data?
    /// Every app with a session, including this one.
    var sources: [PlayerSource] = []

    init(bundleID: String?, title: String, artist: String = "", album: String = "", isPlaying: Bool,
         duration: TimeInterval? = nil, elapsed: TimeInterval? = nil, timestamp: Date? = nil,
         rate: Double = 1, artwork: Data? = nil) {
        (self.bundleID, self.title, self.artist, self.album, self.isPlaying) = (bundleID, title, artist, album, isPlaying)
        (self.duration, self.elapsed, self.timestamp, self.rate, self.artwork) = (duration, elapsed, timestamp, rate, artwork)
    }

    /// Parses one line of the bridge's output. nil for anything that isn't a report.
    init?(jsonLine: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: jsonLine)) as? [String: Any],
              json["error"] == nil else { return nil }
        let number = { (key: String) in (json[key] as? NSNumber)?.doubleValue }
        self.init(bundleID: json["bundle"] as? String,
                  title: json["title"] as? String ?? "",
                  artist: json["artist"] as? String ?? "",
                  album: json["album"] as? String ?? "",
                  isPlaying: (json["playing"] as? NSNumber)?.boolValue ?? false,
                  duration: number("duration").flatMap { $0 > 0 ? $0 : nil },
                  elapsed: number("elapsedtime"),
                  timestamp: number("timestamp").map(Date.init(timeIntervalSince1970:)),
                  rate: number("playbackrate") ?? 1,
                  artwork: (json["artwork"] as? String).flatMap { Data(base64Encoded: $0) })
        sources = (json["sources"] as? [[String: String]] ?? []).compactMap { entry in
            guard let app = entry["app"], let send = entry["send"] else { return nil }
            return PlayerSource(app: app, send: send)
        }
    }
}

/// Reads the system's Now Playing through MediaRemote. Since macOS 15.4 MediaRemote answers
/// only Apple's own processes, so the reading happens in a small library (NowPlayingBridge)
/// loaded into /usr/bin/perl, which streams JSON lines back and takes commands on stdin. The
/// bridge exits when its stdin closes, so it never outlives the app.
@MainActor
final class MediaRemoteStream {
    private static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "media")

    private let onSnapshot: (NowPlayingSnapshot?) -> Void
    private let onUnavailable: () -> Void
    private var process: Process?
    private var input: FileHandle?
    private var quickFailures = 0

    /// `onSnapshot` gets every report, including ones with no title when nothing plays. `onUnavailable` is called once if the
    /// bridge can't run, so the caller can fall back.
    init(onSnapshot: @escaping (NowPlayingSnapshot?) -> Void, onUnavailable: @escaping () -> Void) {
        self.onSnapshot = onSnapshot
        self.onUnavailable = onUnavailable
    }

    /// In the app: Contents/Frameworks. From `swift run`: next to the executable.
    static var libraryURL: URL? {
        let name = "libNowPlayingBridge.dylib"
        let candidates = [Bundle.main.privateFrameworksURL?.appending(path: name),
                          Bundle.main.executableURL?.deletingLastPathComponent().appending(path: name)]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated static let perlScript = """
    use DynaLoader;
    my $h = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
    my $s = DynaLoader::dl_find_symbol($h, "notchhub_now_playing_stream") or die DynaLoader::dl_error();
    DynaLoader::dl_install_xsub("main::stream", $s);
    main::stream();
    """

    func start() {
        guard process == nil else { return }
        guard let library = Self.libraryURL else {
            Self.log.info("now playing bridge not found; using Music and Spotify only")
            return onUnavailable()
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.perlScript, library.path]
        let output = Pipe(), input = Pipe()
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice

        let reader = LineReader()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let snapshots = reader.append(data).compactMap(NowPlayingSnapshot.init(jsonLine:))
            guard let last = snapshots.last else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(last) }
            }
        }
        let started = Date()
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.ended(after: Date().timeIntervalSince(started)) }
            }
        }
        do {
            try process.run()
            self.process = process
            self.input = input.fileHandleForWriting
        } catch {
            Self.log.error("now playing bridge failed to start: \(error.localizedDescription, privacy: .public)")
            onUnavailable()
        }
    }

    /// MediaRemote commands go through the bridge too, so they reach whichever app is playing.
    func send(_ command: MediaRemote.Command) {
        guard input != nil else { return MediaRemote.send(command) }
        write("\(command.rawValue)")
    }

    /// Jumps the playing app to a position, in seconds.
    func seek(to seconds: TimeInterval) {
        write(String(format: "seek %.3f", seconds))
    }

    /// Starts that app's session, which makes it the one now playing.
    func play(_ source: PlayerSource) {
        // Bundle ids are letters, digits, dots and dashes; anything else can't be one.
        guard source.send.allSatisfy({ $0.isLetter || $0.isNumber || ".-_".contains($0) }) else { return }
        write("play \(source.send)")
    }

    private func write(_ line: String) {
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    private func receive(_ snapshot: NowPlayingSnapshot) {
        quickFailures = 0
        onSnapshot(snapshot)  // an empty title still lists paused sessions
    }

    /// Restarts after a crash; gives up after three failures in a row that each lasted under
    /// ten seconds, which means it can't work on this system.
    private func ended(after duration: TimeInterval) {
        process = nil
        input = nil
        quickFailures = duration < 10 ? quickFailures + 1 : 0
        if quickFailures >= 3 {
            Self.log.error("now playing bridge keeps exiting; using Music and Spotify only")
            return onUnavailable()
        }
        Self.log.info("now playing bridge exited after \(Int(duration))s; restarting")
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(quickFailures) * 2 + 1) { [weak self] in
            MainActor.assumeIsolated { self?.start() }
        }
    }
}

/// Splits a byte stream into lines. Used only from the pipe's handler queue, one call at a time.
final class LineReader: @unchecked Sendable {
    private var buffer = Data()

    func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(Data(buffer[buffer.startIndex..<newline]))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        return lines
    }
}
