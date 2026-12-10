import SwiftUI
import UniformTypeIdentifiers

/// The morphing container: a black notch that grows into the tray. Fills the fixed-size panel;
/// everything outside the shape is transparent and click-through.
struct NotchRootView: View {
    @Bindable var model: NotchViewModel
    @Environment(AIUsageService.self) private var usage
    @Environment(AppShelfStore.self) private var shelf
    @Environment(AgentAlerts.self) private var agents
    @Environment(MediaService.self) private var media
    @Environment(NotchTimer.self) private var timer
    @Environment(VolumeWatcher.self) private var volume
    @Environment(LowBatteryWatch.self) private var lowBattery
    @Environment(CalendarService.self) private var calendar
    @State private var dropTargeted = false

    private var shapeSize: CGSize {
        model.isExpanded ? NotchViewModel.expandedSize
            : model.collapsedSize(showsIndicators: NotchIndicators.visible(usage: usage, agents: agents, media: media, timer: timer,
                                                                           volume: volume, lowBattery: lowBattery, calendar: calendar))
    }

    var body: some View {
        let expanded = model.isExpanded
        let shape = NotchShape(topRadius: expanded ? 18 : 6, bottomRadius: expanded ? 34 : 12)

        ZStack(alignment: .top) {
            if expanded {
                ExpandedNotchView(model: model)
                    // Content grows down out of the notch, then settles.
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.86, anchor: .top).combined(with: .opacity)
                            .animation(.spring(response: 0.36, dampingFraction: 0.8).delay(0.04)),
                        removal: .scale(scale: 0.92, anchor: .top).combined(with: .opacity)
                            .animation(.easeIn(duration: 0.1))))
            } else {
                CollapsedNotchView(geometry: model.geometry)
                    .transition(.opacity)
            }
        }
        .frame(width: shapeSize.width, height: shapeSize.height)
        .clipShape(shape)
        // The housing sits behind the clipped content so its shadow isn't clipped with it.
        .background(
            shape.fill(Color.black)
                .overlay(shape.stroke(Color.white.opacity(expanded ? 0.12 : 0), lineWidth: 1))
                .shadow(color: .black.opacity(expanded ? 0.55 : 0), radius: 24, y: 12)
        )
        .contentShape(shape)
        .onTapGesture { if !expanded { model.expand(!agents.alerts.isEmpty ? .usage : calendar.joinable != nil ? .calendar : media.isPlaying || timer.isRunning || lowBattery.showing != nil ? .live : nil) } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadFileURLs(providers) { shelf.addFiles($0) }
            model.select(.apps, animated: false)
            return true
        }
        .offset(x: model.horizontalOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }
}

func loadFileURLs(_ providers: [NSItemProvider], into handler: @escaping @MainActor ([URL]) -> Void) {
    for provider in providers where provider.canLoadObject(ofClass: URL.self) {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.isFileURL else { return }
            Task { @MainActor in handler([url]) }
        }
    }
}

/// When the collapsed notch grows ears. Shared by the view and the window's hit area.
@MainActor
enum NotchIndicators {
    static func visible(usage: AIUsageService, agents: AgentAlerts, media: MediaService, timer: NotchTimer, volume: VolumeWatcher,
                        lowBattery: LowBatteryWatch, calendar: CalendarService) -> Bool {
        !usage.attentionItems.isEmpty || !agents.alerts.isEmpty || media.isPlaying || timer.isRunning || volume.isShowing
            || lowBattery.showing != nil || calendar.joinable != nil
    }
}

/// Collapsed: blends into the hardware notch. When something needs a glance (a meeting about to
/// start, a device running low, an agent, a limit, music, a timer, a volume change), small ears
/// appear on either side. A meeting's Join button always takes the left ear, so it stays put to click.
private struct CollapsedNotchView: View {
    let geometry: NotchGeometry
    @Environment(AIUsageService.self) private var usage
    @Environment(AgentAlerts.self) private var agents
    @Environment(MediaService.self) private var media
    @Environment(NotchTimer.self) private var timer
    @Environment(VolumeWatcher.self) private var volume
    @Environment(LowBatteryWatch.self) private var lowBattery
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        let items = usage.attentionItems
        if NotchIndicators.visible(usage: usage, agents: agents, media: media, timer: timer, volume: volume,
                                   lowBattery: lowBattery, calendar: calendar) {
            HStack(spacing: 0) {
                Group {
                    if let meeting = calendar.joinable {
                        JoinEar(meeting: meeting) { calendar.join(meeting) }
                    } else if let device = lowBattery.showing {
                        Image(systemName: device.symbol).font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(UsageLevel.critical.color)
                    } else if volume.isShowing {
                        Image(systemName: volume.symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    } else if let alert = agents.mostUrgent {
                        AlertBadge(alert: alert, count: agents.alerts.count)
                    } else if media.isPlaying {
                        ArtworkThumb(image: media.nowPlaying?.artwork)
                    } else if !items.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(items) { StatusDot(usage: $0) }
                        }
                    } else if timer.isRunning {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(NotchTimer.short(timer.remaining(at: context.date)))
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                .frame(width: NotchViewModel.earWidth)
                Spacer(minLength: geometry.notchRect.width)
                let peak = items.map(\.peakFraction).max() ?? 0
                ZStack {
                    if let meeting = calendar.joinable {
                        TimelineView(.periodic(from: .now, by: 5)) { context in
                            Text(CalendarMath.joinLabel(meeting, now: context.date))
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(UsageLevel.calm.color).fixedSize()
                        }
                    } else if let device = lowBattery.showing {
                        Text("\(device.percent)%").font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(UsageLevel.critical.color).fixedSize()
                    } else if volume.isShowing {
                        EarRing(fraction: volume.muted ? 0 : Double(volume.level), color: .white)
                    } else if timer.isRunning {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            EarRing(fraction: timer.fraction(at: context.date), color: UsageLevel.warning.color)
                        }
                    } else if media.isPlaying {
                        Waveform(isPlaying: true, bars: 4).frame(width: 16, height: 12)
                    } else if !items.isEmpty {
                        EarRing(fraction: peak, color: UsageLevel(peak).color)
                    }
                }
                .frame(width: 12, height: 12)
                .frame(width: NotchViewModel.earWidth)
            }
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(([calendar.joinable.map { "\($0.title) is starting, Join" },
                                  lowBattery.showing.map { "\($0.name) battery low, \($0.percent) percent" },
                                  volume.isShowing ? "Volume \(volume.muted ? 0 : Int(volume.level * 100)) percent" : nil]
                + agents.alerts.map { "\($0.project): \($0.message)" }
                + [media.isPlaying ? media.nowPlaying.map { "Playing \($0.title)" } : nil]
                + [timer.isRunning ? "Timer, \(NotchTimer.format(timer.remaining(at: .now))) left" : nil]
                + items.map { "\($0.name) \(Int($0.peakFraction * 100)) percent" }).compactMap { $0 }.joined(separator: ", "))
            .accessibilityAction(named: "Join meeting") { calendar.joinable.map(calendar.join) }
        }
    }
}

/// Left ear a minute before a meeting with a video link: one click joins it.
private struct JoinEar: View {
    let meeting: UpcomingEvent
    let join: () -> Void

    var body: some View {
        Button(action: join) {
            Image(systemName: "video.fill").font(.system(size: 9.5, weight: .bold)).foregroundStyle(UsageLevel.calm.color)
                .frame(width: NotchViewModel.earWidth, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help("Join \(meeting.title)")
    }
}

/// The right ear's progress ring: a limit's use, a timer's time left, or the volume.
private struct EarRing: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.15), lineWidth: 2.5)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Left ear while something plays: the album art, or a note when there is none yet.
private struct ArtworkThumb: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: 16, height: 16)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Left ear when Claude Code needs you (amber, pulsing) or has finished (green).
private struct AlertBadge: View {
    let alert: AgentAlerts.Alert
    let count: Int

    var body: some View {
        let needsInput = alert.kind == .needsInput
        let color = needsInput ? UsageLevel.warning.color : UsageLevel.calm.color
        LayerPulse(active: needsInput, duration: 0.8, low: 0.4) {
            Image(systemName: needsInput ? "bell.fill" : "checkmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
        }
        .fixedSize()
        .overlay(alignment: .topTrailing) {
            if count > 1 {
                Text("\(count)").font(.system(size: 7, weight: .bold)).foregroundStyle(.white).offset(x: 6, y: -4)
            }
        }
        .help("\(alert.project): \(alert.message)")
    }
}

private struct StatusDot: View {
    let usage: ProviderUsage

    var body: some View {
        LayerPulse(active: usage.isActive, duration: 0.9) {
            Circle().fill(UsageLevel(usage.peakFraction).color).frame(width: 6, height: 6)
        }
        .frame(width: 6, height: 6)
        .help(usage.name)
    }
}

private struct ExpandedNotchView: View {
    @Bindable var model: NotchViewModel
    @Environment(AIUsageService.self) private var usage
    @Namespace private var tabNamespace

    var body: some View {
        VStack(spacing: 14) {
            header.layoutPriority(1)  // tab content gives way first, never the header
            Group {
                switch model.tab {
                case .usage: UsageTabView()
                case .menuBar: MenuBarTabView(collapse: model.collapse, focusSearch: model.openedByKeyboard)
                case .apps: AppsTabView()
                case .live: LiveTabView()
                case .calendar: CalendarTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(x: model.edgeNudge)
            .clipped()
            .id(model.tab)
            .transition(.asymmetric(
                insertion: .move(edge: model.movedForward ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: model.movedForward ? .leading : .trailing).combined(with: .opacity)))
        }
        // Generous insets: the bottom corners curve in by ~34pt and content must clear them.
        .padding(.horizontal, 36)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Tabs sit left of the notch, actions right of it, so nothing hides behind the hardware.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(NotchTab.allCases) { tab in
                    TabButton(tab: tab, selected: model.tab == tab, namespace: tabNamespace) {
                        model.select(tab)
                    }
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: model.geometry.notchRect.width + 16)

            HStack(spacing: 2) {
                if model.tab == .usage {
                    IconButton(symbol: "arrow.clockwise", label: "Refresh usage") { usage.refresh() }
                        .rotationEffect(.degrees(usage.isRefreshing ? 360 : 0))
                        .animation(usage.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                                   value: usage.isRefreshing)
                }
                Menu {
                    Button("Settings…") { model.openSettings() }
                    Divider()
                    Button("Quit NotchHub") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium))
                        .frame(width: 27, height: 27).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: max(model.geometry.notchRect.height, 30))
    }
}

/// Segment of the tab pill: the selected tab shows its name, the others only an icon.
private struct TabButton: View {
    let tab: NotchTab
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: tab.symbol).font(.system(size: 11.5, weight: .semibold))
                if selected {
                    Text(tab.title).font(.system(size: 11.5, weight: .semibold)).fixedSize()
                }
            }
            .padding(.horizontal, selected ? 10 : 8)
            .frame(height: 24)
            .foregroundStyle(selected ? Color.black : .white.opacity(hovering ? 0.9 : 0.55))
            .background {
                if selected {
                    Capsule().fill(Color.white).matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .help("\(tab.title)  \(tab.rawValue)")
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
