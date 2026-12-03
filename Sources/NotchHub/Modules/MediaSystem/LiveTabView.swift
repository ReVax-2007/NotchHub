import SwiftUI

struct LiveTabView: View {
    var body: some View {
        HStack(spacing: 10) {
            NowPlayingCard().frame(maxWidth: .infinity)
            ClipboardCard().frame(maxWidth: .infinity)
            TodayCard().frame(width: 178)
            SystemCard().frame(width: 164)
        }
    }
}

/// The next calendar event and a timer.
private struct TodayCard: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(NotchTimer.self) private var timer

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Today")
                event.frame(maxHeight: .infinity, alignment: .top)
                Divider().overlay(Color.white.opacity(0.08))
                timerRow
            }
        }
        .onAppear { calendar.start() }
        .onDisappear { calendar.stop() }
    }

    @ViewBuilder private var event: some View {
        switch calendar.access {
        case .notAsked, .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text(calendar.access == .notAsked ? "See your next meeting here, with a Join button."
                     : "Calendar access is off.")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                Button(calendar.access == .notAsked ? "Show Calendar" : "Open Settings…") { calendar.requestAccess() }
                    .controlSize(.small)
            }
        case .allowed:
            if let next = calendar.next {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    HStack(alignment: .top, spacing: 7) {
                        Capsule().fill(Color(nsColor: next.calendarColor ?? .systemBlue)).frame(width: 3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(next.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(2)
                            Text(CalendarMath.when(next, now: context.date))
                                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                            if let link = next.link {
                                Button { NSWorkspace.shared.open(link) } label: {
                                    Label("Join", systemImage: "video.fill").font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 8).frame(height: 20)
                                        .background(Capsule().fill(Color.white.opacity(0.14)))
                                }
                                .buttonStyle(PressScaleStyle()).padding(.top, 2)
                                .help(link.host() ?? "Join")
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture { calendar.open(next) }
                    .help("Show in Calendar")
                }
            } else {
                EmptyStateLabel(symbol: "calendar", text: "Nothing in the next 24 hours")
            }
        }
    }

    @ViewBuilder private var timerRow: some View {
        if timer.isRunning {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6) {
                    Image(systemName: "timer").foregroundStyle(UsageLevel.warning.color)
                    Text(NotchTimer.format(timer.remaining(at: context.date))).monospacedDigit()
                    Spacer(minLength: 0)
                    IconButton(symbol: "plus", label: "Add 5 minutes", size: 10) { timer.extend(by: 300) }
                    IconButton(symbol: "xmark", label: "Stop timer", size: 10) { timer.cancel() }
                }
                .font(.system(size: 12, weight: .semibold))
            }
        } else if typingLength {
            TimerLengthField(start: { timer.start(seconds: $0) }, close: { typingLength = false })
        } else {
            HStack(spacing: 4) {
                Image(systemName: "timer").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                ForEach(NotchTimer.presets, id: \.self) { minutes in
                    Button { timer.start(seconds: TimeInterval(minutes * 60)) } label: {
                        Text("\(minutes)").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .frame(maxWidth: .infinity).frame(height: 20)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("Start a \(minutes)-minute timer")
                }
                IconButton(symbol: "ellipsis", label: "Type a length", size: 10) { typingLength = true }
            }
        }
    }

    @State private var typingLength = false
}

/// Takes a typed timer length ("10", "1:30", "90s", "1h 30m"). Return starts it, Escape closes.
/// The last length typed is the placeholder, and Return on an empty field starts it again.
struct TimerLengthField: View {
    var start: (TimeInterval) -> Void
    var close: () -> Void
    @AppStorage(SettingsKey.timerLastLength) private var last = ""
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "timer").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
            TextField(last.isEmpty ? "25, 1:30, 2h" : last, text: $text)
                .textFieldStyle(.plain).font(.system(size: 11, weight: .medium).monospacedDigit())
                .padding(.horizontal, 8).frame(height: 20)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .overlay(Capsule().strokeBorder(invalid ? UsageLevel.critical.color : .clear))
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand(perform: close)
                .onChange(of: text) { invalid = false }
                .accessibilityLabel("Timer length")
                .help("Minutes, or a length like 1:30, 90s or 1h 30m")
            IconButton(symbol: "play.fill", label: "Start timer", size: 10, action: submit)
            IconButton(symbol: "xmark", label: "Cancel", size: 10, action: close)
        }
        .onAppear { focused = true }
    }

    private func submit() {
        let input = text.trimmingCharacters(in: .whitespaces).isEmpty ? last : text
        guard let seconds = NotchTimer.parse(input) else { invalid = true; return }
        last = input.trimmingCharacters(in: .whitespaces)
        start(seconds)
        close()
    }
}

private struct NowPlayingCard: View {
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

private struct ClipboardCard: View {
    @Environment(ClipboardService.self) private var clipboard
    @State private var showNotes = false
    @State private var query = ""

    var body: some View {
        @Bindable var clipboard = clipboard
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $showNotes) {
                    Text("Clipboard").tag(false)
                    Text("Notes").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)

                if showNotes {
                    TextEditor(text: $clipboard.scratchpad)
                        .font(.system(size: 12)).scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            if clipboard.scratchpad.isEmpty {
                                Text("Quick note — cleared when NotchHub quits")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.3)).padding(.leading, 5).allowsHitTesting(false)
                            }
                        }
                } else if clipboard.entries.isEmpty && clipboard.pinned.isEmpty {
                    EmptyStateLabel(symbol: "doc.on.clipboard", text: "Copied text and images show up here")
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                        TextField("Search clipboard", text: $query).textFieldStyle(.plain).font(.system(size: 11))
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                    let found = clipboard.search(query)
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(found.pinned) { ClipRow(entry: $0, isPinned: true) }
                            ForEach(found.recent) { ClipRow(entry: $0, isPinned: false) }
                            if found.pinned.isEmpty && found.recent.isEmpty {
                                Text("Nothing matches").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).padding(.top, 6)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let entry: ClipEntry
    let isPinned: Bool
    @Environment(ClipboardService.self) private var clipboard
    @State private var hovering = false

    var body: some View {
        Button { clipboard.copy(entry) } label: {
            HStack(spacing: 8) {
                switch entry.content {
                case .text(let s):
                    Text(s.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 11)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                case .image(let image, _, _, _):
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(height: 28)
                    Spacer()
                case .files(let urls):
                    Image(nsImage: NSWorkspace.shared.icon(forFile: urls[0].path)).resizable().frame(width: 18, height: 18)
                    Text(urls.count == 1 ? urls[0].lastPathComponent : "\(urls[0].lastPathComponent) + \(urls.count - 1) more")
                        .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .help("Copy again")
        .overlay(alignment: .topTrailing) {
            if isPinned {
                Image(systemName: "pin.fill").font(.system(size: 7)).foregroundStyle(.white.opacity(0.45)).padding(4)
                    .accessibilityLabel("Pinned")
            }
        }
        .contextMenu {
            if isPinned {
                Button("Unpin") { clipboard.unpin(entry) }
            } else {
                if ClipPins.canPin(entry.content) { Button("Pin") { clipboard.pin(entry) } }
                Button("Remove") { clipboard.remove(entry) }
            }
        }
    }
}

private struct SystemCard: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                SectionLabel(text: "System")
                metric("CPU", value: "\(Int(system.cpu * 100))%", fraction: system.cpu)
                metric("Memory", value: ByteFormat.memory(system.memoryUsed),
                       fraction: Double(system.memoryUsed) / Double(max(system.memoryTotal, 1)))
                HStack(spacing: 8) {
                    Label(ByteFormat.rate(system.download), systemImage: "arrow.down")
                    Label(ByteFormat.rate(system.upload), systemImage: "arrow.up")
                }
                .labelStyle(TightLabel())
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                ForEach(system.devices.prefix(2)) { device in
                    HStack(spacing: 5) {
                        Image(systemName: device.symbol).frame(width: 14)
                        Text(device.name).lineLimit(1).truncationMode(.tail).foregroundStyle(.white.opacity(0.6))
                        Spacer(minLength: 2)
                        Text("\(device.percent)%").monospacedDigit()
                            .foregroundStyle(device.percent <= 20 ? UsageLevel.critical.color : .white.opacity(0.85))
                    }
                    .font(.system(size: 10))
                    .help(device.name)
                }
                Spacer(minLength: 0)
                if let battery = system.battery { batteryView(battery) }
            }
        }
        .onAppear { system.start() }
        .onDisappear { system.stop() }
    }

    private func metric(_ name: String, value: String, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.white.opacity(0.9))
            }
            .font(.system(size: 10.5))
            MeterBar(fraction: fraction)
        }
    }

    private func batteryView(_ b: BatteryStatus) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: b.isCharging ? "battery.100percent.bolt" : b.percent > 50 ? "battery.75percent" : b.percent > 20 ? "battery.25percent" : "battery.0percent")
                    .foregroundStyle(b.percent <= 20 && !b.isOnAC ? UsageLevel.critical.color : .white.opacity(0.8))
                Text("\(b.percent)%").monospacedDigit().foregroundStyle(.white)
                if let w = b.watts, abs(w) >= 0.1 { Text(String(format: "%.1f W", abs(w))).monospacedDigit().foregroundStyle(.white.opacity(0.55)) }
            }
            .font(.system(size: 11, weight: .medium))
            Text(batteryDetail(b)).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func batteryDetail(_ b: BatteryStatus) -> String {
        guard let m = b.minutesRemaining else { return b.isOnAC ? (b.isCharging ? "Charging" : "On power adapter") : "Estimating…" }
        let time = "\(m / 60)h \(String(format: "%02d", m % 60))m"
        return b.isCharging ? "\(time) to full" : "\(time) left"
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon.font(.system(size: 8, weight: .bold)); configuration.title }
    }
}
