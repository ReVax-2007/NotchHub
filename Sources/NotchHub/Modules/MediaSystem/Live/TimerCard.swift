import SwiftUI

/// A countdown: four preset lengths or any typed one. The closed notch shows what's left.
struct TimerCard: View {
    @Environment(NotchTimer.self) private var timer
    @State private var typingLength = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Timer")
                if timer.isRunning {
                    running
                } else if typingLength {
                    TimerLengthField(start: { timer.start(seconds: $0) }, close: { typingLength = false })
                } else {
                    presets
                }
            }
        }
    }

    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(NotchTimer.format(timer.remaining(at: context.date)))
                    .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(UsageLevel.warning.color)
                    .contentTransition(.numericText(countsDown: true))
                if let endsAt = timer.endsAt {
                    Text("Ends at \(endsAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                }
                HStack(spacing: 6) {
                    pill("+5 min", help: "Add 5 minutes") { timer.extend(by: 300) }
                    pill("Stop", help: "Stop the timer") { timer.cancel() }
                }
                .padding(.top, 8)
            }
        }
    }

    private var presets: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(NotchTimer.presets, id: \.self) { minutes in
                    pill("\(minutes) min", help: "Start a \(minutes)-minute timer") { timer.start(seconds: TimeInterval(minutes * 60)) }
                }
            }
            pill("Other length…", help: "Type any length, like 10, 1:30 or 2h") { typingLength = true }
        }
    }

    private func pill(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
    }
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

