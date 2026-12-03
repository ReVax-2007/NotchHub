import AppKit
import CoreAudio

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool
    var artwork: NSImage?
    /// Bundle id of the app playing, when known.
    var player: String?
    var duration: TimeInterval?
    /// Position at `timestamp`; moves on at `rate` while playing.
    var elapsed: TimeInterval?
    var timestamp: Date?
    var rate: Double = 1

    /// Where playback is at `date`, clamped to the track.
    func position(at date: Date) -> TimeInterval? {
        guard let elapsed else { return nil }
        let moved = isPlaying ? date.timeIntervalSince(timestamp ?? date) * rate : 0
        let position = max(elapsed + moved, 0)
        return duration.map { min(position, $0) } ?? position
    }
}

struct AudioOutput: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let isBluetooth: Bool
}

/// Now Playing for whatever app is playing (Music, Spotify, YouTube in a browser, podcasts,
/// video players), from the system's Now Playing through `MediaRemoteStream`.
///
/// If that can't run, it falls back to Music and Spotify's own change notifications, with
/// AppleScript for the first read at launch, artwork and controls, always off the main thread.
@MainActor @Observable
final class MediaService {
    private(set) var nowPlaying: NowPlaying?
    /// Apps with a media session, from the system feed. Two or more give the card a source menu.
    private(set) var sources: [PlayerSource] = []
    private(set) var outputs: [AudioOutput] = []
    private(set) var currentOutput: AudioDeviceID = 0
    var isPlaying: Bool { nowPlaying?.isPlaying == true }

    @ObservationIgnored private var started = false
    /// The system feed, while it works. nil once it has given up.
    @ObservationIgnored private var stream: MediaRemoteStream?
    /// The track whose artwork is loaded or loading.
    @ObservationIgnored private var trackKey: String?
    private static let scripts = DispatchQueue(label: "dev.notchhub.media-scripts")

    func start() {
        guard !started else { return }
        started = true
        let stream = MediaRemoteStream(onSnapshot: { [weak self] in self?.apply($0) },
                                       onUnavailable: { [weak self] in self?.useScriptedPlayers() })
        self.stream = stream
        stream.start()
        AudioOutputs.observeChanges { [weak self] in
            MainActor.assumeIsolated { self?.refreshOutputs() }
        }
        refreshOutputs()
    }

    /// The fallback: Music and Spotify only.
    private func useScriptedPlayers() {
        stream = nil
        // Counted so the AppleScript path can be deleted once the bridge has proven itself.
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: SettingsKey.mediaFallbacks) + 1, forKey: SettingsKey.mediaFallbacks)
        for player in ScriptedPlayer.allCases {
            DistributedNotificationCenter.default().addObserver(forName: player.changeNotification, object: nil, queue: .main) { [weak self] note in
                let info = PlayerUpdate(note.userInfo ?? [:])
                MainActor.assumeIsolated { self?.apply(info, from: player) }
            }
        }
        // A crashed or force-quit player never sends "Stopped".
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self, bundleID != nil, self.nowPlaying?.player == bundleID { self.nowPlaying = nil }
            }
        }
        readRunningPlayers()
    }

    private func refreshOutputs() {
        outputs = AudioOutputs.all()
        currentOutput = AudioOutputs.defaultOutput()
    }

    /// A report from the system feed; nil or an empty title when nothing is playing.
    func apply(_ snapshot: NowPlayingSnapshot?) {
        sources = snapshot?.sources ?? []
        guard let snapshot, !snapshot.title.isEmpty else {
            nowPlaying = nil
            trackKey = nil
            return
        }
        let key = "\(snapshot.bundleID ?? ""):\(snapshot.title)|\(snapshot.artist)|\(snapshot.album)"
        let sameTrack = key == trackKey
        let artwork = snapshot.artwork.flatMap(NSImage.init(data:)) ?? (sameTrack ? nowPlaying?.artwork : nil)
        nowPlaying = NowPlaying(title: snapshot.title, artist: snapshot.artist, album: snapshot.album,
                                isPlaying: snapshot.isPlaying, artwork: artwork, player: snapshot.bundleID,
                                duration: snapshot.duration, elapsed: snapshot.elapsed,
                                timestamp: snapshot.timestamp, rate: snapshot.rate)
        if !sameTrack {
            trackKey = key
            // Some players publish no artwork to the system; Music and Spotify can be asked.
            if artwork == nil, let player = snapshot.bundleID.flatMap(ScriptedPlayer.init(rawValue:)) {
                loadArtwork(from: player, for: key)
            }
        }
    }

    func apply(_ update: PlayerUpdate, from player: ScriptedPlayer) {
        guard update.state != "Stopped", !update.title.isEmpty else {
            if nowPlaying?.player == player.rawValue { nowPlaying = nil }
            return
        }
        // A paused player doesn't take over from one that's playing.
        if let current = nowPlaying, current.player != player.rawValue, current.isPlaying, update.state != "Playing" { return }
        // Title, artist and album rather than the track id: the launch read has no id, so ids
        // would make the first notification look like a new track and reload the artwork.
        let key = "\(player.rawValue):\(update.title)|\(update.artist)|\(update.album)"
        let sameTrack = key == trackKey
        nowPlaying = NowPlaying(title: update.title, artist: update.artist, album: update.album,
                                isPlaying: update.state == "Playing",
                                artwork: sameTrack ? nowPlaying?.artwork : nil, player: player.rawValue)
        if !sameTrack {
            trackKey = key
            loadArtwork(from: player, for: key)
        }
    }

    /// Players only broadcast on change, so ask the running ones once at launch.
    private func readRunningPlayers() {
        let running = ScriptedPlayer.allCases.filter(\.isRunning)
        Self.scripts.async {
            for player in running {
                guard let update = player.query() else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(update, from: player) } }
                return
            }
        }
    }

    private func loadArtwork(from player: ScriptedPlayer, for key: String) {
        guard player.isRunning else { return }  // scripting a closed player would launch it
        Self.scripts.async {
            switch player {
            case .music:
                let data = player.musicArtworkData()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self.setArtwork(data.flatMap(NSImage.init(data:)), for: key) }
                }
            case .spotify:
                // Spotify only exposes a web address for artwork: NotchHub's one network request.
                guard let url = player.spotifyArtworkURL() else { return }
                Task { @MainActor in
                    let data = try? await URLSession.shared.data(from: url).0
                    self.setArtwork(data.flatMap(NSImage.init(data:)), for: key)
                }
            }
        }
    }

    private func setArtwork(_ image: NSImage?, for key: String) {
        guard key == trackKey, let image else { return }
        nowPlaying?.artwork = image
    }

    // MARK: Controls

    func togglePlayPause() { send(.togglePlayPause) }
    func next() { send(.next) }
    func previous() { send(.previous) }

    /// Switches Now Playing to another app's session by starting it.
    func play(_ source: PlayerSource) {
        stream?.play(source)
    }

    /// Moves the playhead. The bar jumps straight away; the app's next report confirms it.
    func seek(to seconds: TimeInterval) {
        guard var playing = nowPlaying, let duration = playing.duration else { return }
        let target = min(max(seconds, 0), duration)
        playing.elapsed = target
        playing.timestamp = Date()
        nowPlaying = playing
        if let stream {
            stream.seek(to: target)
        } else if let bundle = playing.player, let player = ScriptedPlayer(rawValue: bundle) {
            Self.scripts.async { player.seek(to: target) }
        }
    }

    /// The player's change notification updates the state afterwards.
    private func send(_ command: MediaRemote.Command) {
        if let stream {
            stream.send(command)
        } else if let bundle = nowPlaying?.player, let player = ScriptedPlayer(rawValue: bundle) {
            Self.scripts.async { player.run(command) }
        } else {
            MediaRemote.send(command)
        }
    }

    func selectOutput(_ output: AudioOutput) {
        AudioOutputs.setDefaultOutput(output.id)
        currentOutput = AudioOutputs.defaultOutput()
    }
}

/// The fields Music's `com.apple.Music.playerInfo` and Spotify's
/// `com.spotify.client.PlaybackStateChanged` notifications carry.
struct PlayerUpdate: Sendable, Equatable {
    var title: String
    var artist: String
    var album: String
    /// "Playing", "Paused" or "Stopped".
    var state: String
    var trackID: String?

    init(title: String, artist: String, album: String, state: String, trackID: String?) {
        (self.title, self.artist, self.album, self.state, self.trackID) = (title, artist, album, state, trackID)
    }

    init(_ info: [AnyHashable: Any]) {
        self.init(title: info["Name"] as? String ?? "", artist: info["Artist"] as? String ?? "",
                  album: info["Album"] as? String ?? "", state: info["Player State"] as? String ?? "",
                  trackID: (info["Track ID"] as? String) ?? (info["PersistentID"] as? NSNumber)?.stringValue)
    }
}

// MARK: - MediaRemote (private framework, loaded at runtime)

enum MediaRemote {
    enum Command: UInt32 {
        case togglePlayPause = 2, next = 4, previous = 5
    }

    private typealias SendFn = @convention(c) (UInt32, CFDictionary?) -> Bool

    /// dlopen handles are never written after loading.
    nonisolated(unsafe) private static let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    static func send(_ command: Command) {
        guard let fn: SendFn = symbol("MRMediaRemoteSendCommand") else { return }
        _ = fn(command.rawValue, nil)
    }
}

// MARK: - AppleScript fallback

enum ScriptedPlayer: String, CaseIterable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var appName: String { self == .spotify ? "Spotify" : "Music" }

    var changeNotification: Notification.Name {
        Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }

    /// Never script a player that isn't running: `tell application` would launch it.
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }

    /// The current track, in the same shape as the change notifications. Call off the main thread.
    func query() -> PlayerUpdate? {
        let source = """
        tell application "\(appName)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & (player state as string)
        end tell
        """
        guard let out = run(source)?.stringValue, !out.isEmpty else { return nil }
        let parts = out.components(separatedBy: "\n")
        guard parts.count >= 4 else { return nil }
        return PlayerUpdate(title: parts[0], artist: parts[1], album: parts[2], state: parts[3].capitalized, trackID: nil)
    }

    func spotifyArtworkURL() -> URL? {
        run(#"tell application "Spotify" to return artwork url of current track"#)?.stringValue.flatMap(URL.init(string:))
    }

    func musicArtworkData() -> Data? {
        run(#"tell application "Music" to return data of artwork 1 of current track"#)?.data
    }

    func run(_ command: MediaRemote.Command) {
        let verb = switch command {
        case .togglePlayPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        }
        _ = run("tell application \"\(appName)\" to \(verb)")
    }

    func seek(to seconds: TimeInterval) {
        _ = run("tell application \"\(appName)\" to set player position to \(seconds)")
    }

    @discardableResult
    private func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error)
    }
}

// MARK: - CoreAudio output devices

enum AudioOutputs {
    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func all() -> [AudioOutput] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            var nameAddr = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &name) == noErr,
                  let deviceName = name?.takeRetainedValue() as String? else { return nil }
            var transportAddr = address(kAudioDevicePropertyTransportType)
            var transport: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(id, &transportAddr, 0, nil, &transportSize, &transport)
            return AudioOutput(id: id, name: deviceName,
                               isBluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
        }
    }

    /// Calls `onChange` on the main queue when devices come and go or the default output changes.
    static func observeChanges(_ onChange: @escaping @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { _, _ in onChange() }
        }
    }

    static func defaultOutput() -> AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func setDefaultOutput(_ id: AudioDeviceID) {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &device)
    }
}
