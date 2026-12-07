import SwiftUI

struct NowPlayingCard: View {
    @Environment(MediaService.self) private var media

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    SectionLabel(text: "Now Playing")
                    if media.sources.count > 1 || (media.nowPlaying == nil && !media.sources.isEmpty) {
                        sourceMenu
                    } else if let app = media.nowPlaying?.player.flatMap(PlayerApp.find) {
                        sourceLabel(app)
                    }
                    Spacer()
                    outputMenu
                }
                if let playing = media.nowPlaying {
                    HStack(spacing: 10) {
                        Group {
                            if let art = playing.artwork {
                                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.white.opacity(0.4))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white.opacity(0.06))
                            }
                        }
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playing.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Text(playing.artist.isEmpty ? playing.album : playing.artist)
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            Waveform(isPlaying: playing.isPlaying).frame(height: 14).padding(.top, 4)
                        }
                    }
                    if playing.duration != nil {
                        PlaybackProgress(playing: playing, seek: media.seek(to:))
                    }
                    HStack(spacing: 6) {
                        Spacer()
                        IconButton(symbol: "backward.fill", label: "Previous", size: 12) { media.previous() }
                        IconButton(symbol: playing.isPlaying ? "pause.fill" : "play.fill",
                                   label: playing.isPlaying ? "Pause" : "Play", size: 16) { media.togglePlayPause() }
                        IconButton(symbol: "forward.fill", label: "Next", size: 12) { media.next() }
                        Spacer()
                    }
                } else {
                    EmptyStateLabel(symbol: "music.note", text: "Nothing playing")
                }
            }
        }
    }

    private func sourceLabel(_ app: PlayerApp) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: app.icon).resizable().frame(width: 13, height: 13)
            Text(app.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
    }

    /// Several apps have a session (a paused video and Spotify, say): pick which one plays.
    private var sourceMenu: some View {
        Menu {
            ForEach(media.sources, id: \.self) { source in
                let name = PlayerApp.find(source.app)?.name ?? source.app
                Button {
                    media.play(source)
                } label: {
                    if source.app == media.nowPlaying?.player { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                if let app = media.nowPlaying?.player.flatMap(PlayerApp.find) {
                    sourceLabel(app)
                } else {
                    Text("\(media.sources.count) paused").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Choose which app plays")
        .accessibilityLabel("Playing from")
    }

    private var outputMenu: some View {
        Menu {
            ForEach(media.outputs) { output in
                Button {
                    media.selectOutput(output)
                } label: {
                    if output.id == media.currentOutput { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                }
            }
        } label: {
            let current = media.outputs.first { $0.id == media.currentOutput }
            Image(systemName: current?.isBluetooth == true ? "airpodspro" : "hifispeaker")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Audio output")
        .accessibilityLabel("Audio output")
    }
}

/// Elapsed and total time with a bar, ticking once a second while playing. Click or drag the
/// bar to jump; while dragging, the time shows where you'll land.
private struct PlaybackProgress: View {
    let playing: NowPlaying
    let seek: (TimeInterval) -> Void
    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let duration = playing.duration ?? 0
            let position = dragFraction.map { $0 * duration } ?? playing.position(at: context.date) ?? 0
            let active = hovering || dragFraction != nil
            HStack(spacing: 8) {
                Text(PlaybackTime.format(position))
                GeometryReader { proxy in
                    let width = max(proxy.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Color.white.opacity(active ? 1 : 0.8))
                            .frame(width: duration > 0 ? width * min(position / duration, 1) : 0)
                    }
                    .frame(height: active ? 5 : 3)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())  // the whole 14 pt strip takes clicks, not just the line
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragFraction = min(max($0.location.x / width, 0), 1) }
                        .onEnded { value in
                            seek(min(max(value.location.x / width, 0), 1) * duration)
                            dragFraction = nil
                        })
                }
                .frame(height: 14)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: active)
                Text(PlaybackTime.format(duration))
            }
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(PlaybackTime.format(position)) of \(PlaybackTime.format(duration))")
            .accessibilityAdjustableAction { direction in
                let step: TimeInterval = direction == .increment ? 10 : -10
                seek((playing.position(at: Date()) ?? 0) + step)
            }
        }
    }
}

/// The app behind a bundle id, for the Now Playing label. Browsers' installed web apps (YouTube
/// Music as a Chrome app) have their own bundle ids, so they show under their own name.
struct PlayerApp {
    let name: String
    let icon: NSImage

    @MainActor private static var cache: [String: PlayerApp?] = [:]

    @MainActor static func find(_ bundleID: String) -> PlayerApp? {
        if let cached = cache[bundleID] { return cached }
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { url in
            PlayerApp(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                      icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        cache[bundleID] = app
        return app
    }
}
