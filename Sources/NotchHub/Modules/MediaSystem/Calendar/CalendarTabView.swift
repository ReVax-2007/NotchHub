import SwiftUI

/// The Calendar page: the next event with its Join button, and the next seven days.
struct CalendarTabView: View {
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        HStack(spacing: 10) {
            NextEventCard().frame(width: 300)
            AgendaCard().frame(maxWidth: .infinity)
        }
        .onAppear { calendar.start() }
        .onDisappear { calendar.stop() }
    }
}

/// The event to look at now, or what to do when there's no calendar yet.
struct NextEventCard: View {
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Next")
                content.frame(maxHeight: .infinity, alignment: .topLeading)
                if calendar.access == .allowed, !calendar.hasGoogle {
                    Button("Add Google Calendar…") { CalendarService.openInternetAccounts() }
                        .buttonStyle(.link).font(.system(size: 10.5))
                        .help("Sign in to Google in System Settings → Internet Accounts")
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch calendar.access {
        case .notAsked, .denied:
            VStack(alignment: .leading, spacing: 8) {
                Text(calendar.access == .notAsked
                     ? "See your next seven days here, with a Join button for Zoom, Meet, Teams and Webex."
                     : "Calendar access is off.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                Button(calendar.access == .notAsked ? "Show Calendar" : "Open Settings…") { calendar.requestAccess() }
                    .controlSize(.small)
            }
        case .allowed:
            if let next = calendar.next {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    HStack(alignment: .top, spacing: 9) {
                        Capsule().fill(Color(nsColor: next.calendarColor ?? .systemBlue)).frame(width: 4)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(next.title).font(.system(size: 15, weight: .semibold)).lineLimit(3)
                            Text(CalendarMath.when(next, now: context.date))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                            Text(CalendarMath.timeRange(next))
                                .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                            HStack(spacing: 6) {
                                if let link = next.link {
                                    Button { calendar.join(next) } label: {
                                        Label("Join", systemImage: "video.fill").font(.system(size: 11, weight: .semibold))
                                            .padding(.horizontal, 12).frame(height: 24)
                                            .background(Capsule().fill(Color.green.opacity(0.35)))
                                    }
                                    .buttonStyle(PressScaleStyle())
                                    .help(link.host() ?? "Join")
                                }
                                Button { calendar.open(next) } label: {
                                    Text("Show in Calendar").font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 12).frame(height: 24)
                                        .background(Capsule().fill(Color.white.opacity(0.1)))
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                            .padding(.top, 6)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                EmptyStateLabel(symbol: "calendar", text: "Nothing in the next \(CalendarMath.agendaDays) days")
            }
        }
    }
}

/// Every event in the next seven days, by day. Click one to open it in Calendar.
struct AgendaCard: View {
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Next \(CalendarMath.agendaDays) days")
                if calendar.access != .allowed {
                    EmptyStateLabel(symbol: "calendar", text: "Allow calendar access to see your week")
                } else if calendar.agenda.isEmpty {
                    EmptyStateLabel(symbol: "calendar", text: "Nothing planned")
                } else {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(CalendarMath.days(calendar.agenda, now: context.date), id: \.day) { day in
                                    Section {
                                        ForEach(day.events, id: \.id) { AgendaRow(event: $0, now: context.date) }
                                    } header: {
                                        Text(CalendarMath.dayTitle(day.day, now: context.date))
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.6))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.top, 6).padding(.bottom, 2)
                                    }
                                }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                }
            }
        }
    }
}

private struct AgendaRow: View {
    @Environment(CalendarService.self) private var calendar
    let event: UpcomingEvent
    let now: Date
    @State private var hovering = false

    var body: some View {
        let happening = !event.isAllDay && event.start <= now
        HStack(spacing: 8) {
            Capsule().fill(Color(nsColor: event.calendarColor ?? .systemBlue)).frame(width: 3, height: 16)
            Text(happening ? "Now" : CalendarMath.timeRange(event))
                .font(.system(size: 10.5, weight: happening ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(happening ? Color.green : .white.opacity(0.55))
                .frame(width: 132, alignment: .leading)
            Text(event.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if event.link != nil {
                IconButton(symbol: "video.fill", label: "Join", size: 10) { calendar.join(event) }
            }
        }
        .padding(.horizontal, 6).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hovering ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { calendar.open(event) }
        .help("Show in Calendar")
    }
}
