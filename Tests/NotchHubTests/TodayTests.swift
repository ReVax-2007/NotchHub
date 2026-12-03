import Foundation
import Testing
@testable import NotchHub

struct CalendarMathTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ title: String, from start: TimeInterval, to end: TimeInterval, allDay: Bool = false) -> UpcomingEvent {
        UpcomingEvent(id: title, title: title, start: now.addingTimeInterval(start * 60),
                      end: now.addingTimeInterval(end * 60), isAllDay: allDay)
    }

    @Test func picksTheNextEventAndSkipsAllDayAndFinishedOnes() {
        let events = [event("Later", from: 120, to: 150), event("Holiday", from: -600, to: 800, allDay: true),
                      event("Done", from: -60, to: -5), event("Next", from: 40, to: 70)]
        #expect(CalendarMath.pick(events, now: now)?.title == "Next")
        #expect(CalendarMath.pick([], now: now) == nil)
    }

    @Test func theCurrentEventWinsUntilTheNextIsClose() {
        let current = event("Now", from: -20, to: 40)
        #expect(CalendarMath.pick([current, event("Next", from: 30, to: 60)], now: now)?.title == "Now")
        #expect(CalendarMath.pick([current, event("Soon", from: 10, to: 60)], now: now)?.title == "Soon")
    }

    @Test func findsMeetingLinks() {
        #expect(CalendarMath.meetingLink(in: "Join: https://us02web.zoom.us/j/123456?pwd=abc please")?.absoluteString
                == "https://us02web.zoom.us/j/123456?pwd=abc")
        #expect(CalendarMath.meetingLink(in: "<https://meet.google.com/abc-defg-hij>")?.host() == "meet.google.com")
        #expect(CalendarMath.meetingLink(in: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x")?.host() == "teams.microsoft.com")
        #expect(CalendarMath.meetingLink(in: "See https://example.com/zoom.us/j/1") == nil)
        #expect(CalendarMath.meetingLink(in: "Room 4") == nil)
    }

    @Test func describesWhen() {
        #expect(CalendarMath.when(event("A", from: 12, to: 30), now: now) == "In 12 min")
        #expect(CalendarMath.when(event("A", from: -5, to: 30), now: now).hasPrefix("Now · until"))
    }
}

struct DeviceBatteryTests {
    @Test func readsConnectedBluetoothDevices() {
        let json = Data(#"""
        {"SPBluetoothDataType":[{"device_connected":[
          {"AirPods Pro":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"74%","device_batteryLevelCase":"20%","device_minorType":"Headphones"}},
          {"Magic Mouse":{"device_batteryLevelMain":"55%","device_minorType":"Mouse"}},
          {"Speaker":{"device_minorType":"Speaker"}}],
          "device_not_connected":[{"Old":{"device_batteryLevelMain":"10%"}}]}]}
        """#.utf8)
        let devices = DeviceBatteries.parse(bluetooth: json)
        #expect(devices == [DeviceBattery(name: "AirPods Pro", percent: 74, kind: "Headphones"),
                            DeviceBattery(name: "Magic Mouse", percent: 55, kind: "Mouse")])
        #expect(devices[0].symbol == "headphones" && devices[1].symbol == "computermouse")
        #expect(DeviceBatteries.parse(bluetooth: Data("nope".utf8)).isEmpty)
    }

    @Test func readsIORegistryAndMerges() {
        let plist = Data("""
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><array>
        <dict><key>Product</key><string>Magic Keyboard</string><key>BatteryPercent</key><integer>12</integer></dict>
        <dict><key>Product</key><string>Magic Mouse</string><key>BatteryPercent</key><integer>56</integer></dict>
        <dict><key>BatteryPercent</key><integer>3</integer></dict>
        </array></plist>
        """.utf8)
        let registry = DeviceBatteries.parse(ioreg: plist)
        #expect(registry.map(\.name) == ["Magic Keyboard", "Magic Mouse"])
        let merged = DeviceBatteries.merge([DeviceBattery(name: "Magic Mouse", percent: 55, kind: "Mouse")], registry)
        #expect(merged.map(\.name) == ["Magic Keyboard", "Magic Mouse"])
        #expect(merged[1].percent == 55)  // system_profiler's reading wins
    }
}

@MainActor
struct NotchTimerTests {
    /// A private defaults domain per test, so nothing touches the app's own settings.
    private func scratchDefaults() -> UserDefaults {
        let name = "NotchTimerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func countsDownAndFinishesOnce() async throws {
        var finished = 0
        let timer = NotchTimer(defaults: scratchDefaults()) { finished += 1 }
        let start = Date()
        timer.start(seconds: 0.1, now: start)
        #expect(timer.isRunning)
        #expect(abs(timer.fraction(at: start.addingTimeInterval(0.05)) - 0.5) < 0.01)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!timer.isRunning && finished == 1)
        #expect(timer.remaining(at: .now) == 0)
    }

    @Test func extendingAndCancelling() async throws {
        var finished = 0
        let timer = NotchTimer(defaults: scratchDefaults()) { finished += 1 }
        let start = Date()
        timer.start(seconds: 60, now: start)
        timer.extend(by: 60)
        #expect(timer.remaining(at: start) == 120 && timer.fraction(at: start) == 1)
        timer.cancel()
        #expect(!timer.isRunning)
        try await Task.sleep(for: .milliseconds(50))
        #expect(finished == 0)
    }

    @Test func aRunningTimerSurvivesARestart() {
        let defaults = scratchDefaults()
        let start = Date()
        let first = NotchTimer(defaults: defaults) {}
        first.start(seconds: 600, now: start)
        first.extend(by: 300)
        let restored = NotchTimer(defaults: defaults, now: start.addingTimeInterval(60), onFinish: {}, onMissed: { _ in Issue.record("not missed") })
        #expect(restored.isRunning && restored.duration == 900)
        #expect(abs(restored.remaining(at: start) - 900) < 0.001)
        restored.cancel()
        #expect(!NotchTimer(defaults: defaults) {}.isRunning)
    }

    @Test func aTimerThatRanOutWhileClosedIsDropped() {
        let defaults = scratchDefaults()
        let start = Date()
        NotchTimer(defaults: defaults) {}.start(seconds: 60, now: start)
        var finished = 0, missed: [Date] = []
        let later = NotchTimer(defaults: defaults, now: start.addingTimeInterval(120),
                               onFinish: { finished += 1 }, onMissed: { missed.append($0) })
        #expect(!later.isRunning && finished == 0)
        #expect(missed.count == 1 && abs(missed[0].timeIntervalSince(start.addingTimeInterval(60))) < 0.001)
        #expect(defaults.object(forKey: SettingsKey.timerEndsAt) == nil)
        _ = NotchTimer(defaults: defaults, onFinish: {}, onMissed: { missed.append($0) })
        #expect(missed.count == 1)  // told once
    }

    @Test func parsesTypedLengths() {
        let cases: [(String, TimeInterval?)] = [
            ("10", 600), (" 7.5 ", 450), ("1:30", 90), ("1:02:00", 3720), ("0:45", 45),
            ("90s", 90), ("45 sec", 45), ("5mins", 300), ("2h", 7200), ("1h30m", 5400), ("1h 30m 15s", 5415),
            ("1.5h", 5400), ("2 Hours", 7200),
            ("", nil), ("0", nil), ("abc", nil), ("10x", nil), ("1:75", nil), ("1::2", nil), ("-5", nil), ("25h", nil), ("h", nil),
        ]
        for (text, expected) in cases {
            #expect(NotchTimer.parse(text) == expected, "\(text)")
        }
    }

    @Test func formats() {
        #expect(NotchTimer.format(65) == "1:05")
        #expect(NotchTimer.format(3725) == "1:02:05")
        #expect(NotchTimer.short(30) == "30s" && NotchTimer.short(61) == "2m")
    }
}
