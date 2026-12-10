import SwiftUI

/// The next calendar event and a timer.
struct TodayCard: View {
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
            VStack(alignment: .leading, spacing: 6) {
                upcoming
                if !calendar.hasGoogle {
                    Button("Add Google Calendar…") { CalendarService.openInternetAccounts() }
                        .buttonStyle(.link).font(.system(size: 10))
                        .help("Sign in to Google in System Settings → Internet Accounts")
                }
            }
        }
    }

    @ViewBuilder private var upcoming: some View {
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

