import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import NotchHub

struct CountdownTests {
    let base = Date(timeIntervalSince1970: 0)

    static let cases: [(Double, String)] = [
        (0, "now"), (-5, "now"), (42, "42s"), (125, "2m 05s"),
        (3600 * 4 + 720, "4h 12m"), (86400 * 2 + 3600 * 3 + 59, "2d 3h"),
    ]

    @Test(arguments: cases)
    func formats(seconds: Double, expected: String) {
        #expect(Countdown.format(from: base, to: base.addingTimeInterval(seconds)) == expected)
    }
}

struct SystemMathTests {
    @Test func cpuUsageFromTickDeltas() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 160, system: 70, idle: 870, nice: 0)
        #expect(abs(SystemMath.cpuUsage(previous: a, current: b) - 0.8) < 1e-9)
        #expect(SystemMath.cpuUsage(previous: a, current: a) == 0)
    }

    @Test func rateIgnoresCounterResets() {
        #expect(SystemMath.rate(previous: 1000, current: 3000, interval: 2) == 1000)
        #expect(SystemMath.rate(previous: 3000, current: 1000, interval: 2) == 0)
        #expect(SystemMath.rate(previous: 0, current: 10, interval: 0) == 0)
    }

    @Test func byteRateFormatting() {
        #expect(ByteFormat.rate(0) == "0 KB/s")
        #expect(ByteFormat.rate(1536) == "1.5 KB/s")
        #expect(ByteFormat.rate(2_500_000) == "2.4 MB/s")
    }

    @Test func tokenFormatting() {
        #expect(ByteFormat.tokens(950) == "950")
        #expect(ByteFormat.tokens(12_400) == "12.4K")
        #expect(ByteFormat.tokens(3_250_000) == "3.25M")
    }
}

struct MenuBarLayoutTests {
    @Test func placementRelativeToDividerAndNotch() {
        let notch: ClosedRange<CGFloat> = 662...850
        #expect(MenuBarLayout.placement(minX: 400, maxX: 420, dividerMinX: 500, notch: notch) == .hidden)
        #expect(MenuBarLayout.placement(minX: 840, maxX: 870, dividerMinX: 500, notch: notch) == .behindNotch)
        #expect(MenuBarLayout.placement(minX: 1000, maxX: 1020, dividerMinX: 500, notch: notch) == .visible)
        #expect(MenuBarLayout.placement(minX: 1000, maxX: 1020, dividerMinX: nil, notch: nil) == .visible)
        // Left of the always-hidden divider beats every other placement.
        #expect(MenuBarLayout.placement(minX: -9000, maxX: -8970, dividerMinX: -4000, notch: notch, alwaysHiddenMinX: -8900) == .alwaysHidden)
        #expect(MenuBarLayout.placement(minX: -4100, maxX: -4070, dividerMinX: -4000, notch: notch, alwaysHiddenMinX: -8900) == .hidden)
        #expect(MenuBarLayout.placement(minX: -10020, maxX: -10000, dividerMinX: nil, notch: nil) == .hidden)
    }

    /// macOS 27, positions read with the overflow arrow expanded (measured on a 1512pt screen).
    @Test func placementOnMacOS27FollowsArrowAndDivider() {
        let notch: ClosedRange<CGFloat> = 656...856
        func place(_ minX: CGFloat, _ width: CGFloat, divider: CGFloat?) -> MenuBarPlacement {
            MenuBarLayout.placement(minX: minX, maxX: minX + width, dividerMinX: divider, notch: notch, overflowMinX: 911)
        }
        // Right of the arrow and the divider: drawn once the arrow collapses.
        #expect(place(1035, 38, divider: 973) == .visible)
        // Right of the arrow but left of the divider: the stretched divider folds it away.
        #expect(place(943, 24, divider: 973) == .hidden)
        // Its frame overlaps the divider by its padding; its centre is what counts.
        #expect(place(895, 79, divider: 973) == .hidden)
        // Folded behind the arrow (drawn left of the notch while expanded), whatever the divider says.
        #expect(place(612, 24, divider: 580) == .hidden)
        #expect(place(612, 24, divider: nil) == .hidden)
    }

    @Test func dropPointsOnMacOS27() {
        let divider = CGRect(x: 973, y: 4, width: 26, height: 24)
        let shown = [CGRect(x: 943, y: 4, width: 24, height: 24),   // right of the arrow, left of the divider
                     CGRect(x: 1035, y: 4, width: 38, height: 24),
                     CGRect(x: 1079, y: 4, width: 76, height: 24)]
        // Tucking: onto the divider's left quarter, so the item lands before it.
        #expect(MenuBarLayout.overflowDropPoint(for: .notch, divider: divider, arrowMaxX: 929, others: shown).x < divider.midX)
        // Even when the divider is reported stretched.
        let wide = CGRect(x: 588, y: 4, width: 5002, height: 24)
        #expect(MenuBarLayout.overflowDropPoint(for: .notch, divider: wide, arrowMaxX: 929, others: shown).x == 598)
        // Keeping: after the leftmost item right of both the arrow and the divider.
        let keep = MenuBarLayout.overflowDropPoint(for: .menuBar, divider: divider, arrowMaxX: 929, others: shown)
        #expect(keep.x > 1035 + 19 && keep.x < 1073)
        // Nothing drawn there: just after the divider.
        #expect(MenuBarLayout.overflowDropPoint(for: .menuBar, divider: divider, arrowMaxX: 929, others: []).x == divider.maxX - 3)
        #expect(MenuBarLayout.overflowWallLength(screenWidth: 1512) == 453)
    }

    /// CI runs on macOS 26, where the window-based path must stay as it was: a 10,000pt divider
    /// and the always-hidden section.
    @MainActor @Test func osGatingMatchesTheRunningMacOS() {
        let is27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        #expect(MenuBarManager.usesMenuBarAgent == is27)
        #expect(MenuBarManager.supportsAlwaysHidden == !is27)
        if !is27 { #expect(MenuBarManager.hidingLength == 10_000) }
        else if NSScreen.screens.first != nil { #expect(MenuBarManager.hidingLength < 750) }
    }

    /// macOS 26 hosts every status item in Control Center, so the owner pid says nothing about
    /// which app an item belongs to; position does.
    @Test func matchesWindowByPositionRegardlessOfOwner() {
        let controlCenter: pid_t = 500
        let windows = [
            StatusWindow(id: 1, pid: controlCenter, frame: CGRect(x: 900, y: 0, width: 32, height: 33)),
            StatusWindow(id: 2, pid: controlCenter, frame: CGRect(x: 932, y: 0, width: 38, height: 33)),
            StatusWindow(id: 3, pid: controlCenter, frame: CGRect(x: -4275, y: 0, width: 5016, height: 33)),
        ]
        #expect(MenuBarLayout.matchWindow(frame: CGRect(x: 933, y: 0, width: 30, height: 24), in: windows)?.id == 2)
        // Inside the expanded divider's span, but nowhere near its size: not a match.
        #expect(MenuBarLayout.matchWindow(frame: CGRect(x: 600, y: 0, width: 30, height: 24), in: windows) == nil)
        // The divider itself (AX reports it slightly narrower than its window).
        #expect(MenuBarLayout.matchWindow(frame: CGRect(x: -4268, y: 0, width: 5002, height: 24), in: windows)?.id == 3)
    }
}

struct MenuBarNamingTests {
    @Test func thirdPartySingleItemUsesAppName() {
        #expect(MenuBarNaming.displayName(appName: "Dropbox", title: "Dropbox menu", siblings: 1, isSystem: false) == "Dropbox")
    }

    @Test func thirdPartyWithSeveralItemsUsesItemTitle() {
        #expect(MenuBarNaming.displayName(appName: "iStat Menus", title: "CPU, 12%", siblings: 3, isSystem: false) == "CPU")
        #expect(MenuBarNaming.displayName(appName: "iStat Menus", title: "", siblings: 3, isSystem: false) == "iStat Menus")
    }

    @Test func systemItemsUseTheirTitleBeforeTheComma() {
        #expect(MenuBarNaming.displayName(appName: "Control Center", title: "Wi‑Fi, connected, 3 bars", siblings: 9, isSystem: true) == "Wi‑Fi")
        #expect(MenuBarNaming.displayName(appName: "Control Center", title: "", siblings: 9, isSystem: true) == "Control Center")
    }

    @Test func systemSymbolsByKeyword() {
        #expect(MenuBarNaming.symbol(forSystemTitle: "Wi‑Fi, connected") == "wifi")
        #expect(MenuBarNaming.symbol(forSystemTitle: "Battery, 79 percent") == "battery.75percent")
        #expect(MenuBarNaming.symbol(forSystemTitle: "Focus") == "moon.fill")
        #expect(MenuBarNaming.symbol(forSystemTitle: "Something new") == "circle.grid.2x2.fill")
    }
}

struct RevealLengthTests {
    let notch: ClosedRange<CGFloat> = 665...850
    let r: CGFloat = 1300

    func landing(_ length: CGFloat, gap: CGFloat) -> CGFloat { r - length - gap }

    @Test func pressParksDividerEdgeAtTheNotch() throws {
        // Everything left of the notch is undrawn on a notched Mac, so nothing flashes.
        let length = try #require(MenuBarLayout.revealLength(for: .press, itemMinX: -4000, itemWidth: 30,
                                                             dividerMinX: -3900, dividerMaxX: r, notch: notch))
        #expect(r - length == 852)
        #expect(landing(length, gap: 100) >= 0)
    }

    @Test func pressFarItemStillLandsOnScreen() throws {
        let length = try #require(MenuBarLayout.revealLength(for: .press, itemMinX: -5000, itemWidth: 30,
                                                             dividerMinX: -4000, dividerMaxX: r, notch: notch))
        #expect(landing(length, gap: 1000) >= 0)
    }

    @Test func pressBeyondAScreenIsImpossible() {
        #expect(MenuBarLayout.revealLength(for: .press, itemMinX: -5500, itemWidth: 30,
                                           dividerMinX: -4100, dividerMaxX: r, notch: notch) == nil)
    }

    @Test func dragNeedsItemRightOfTheNotch() throws {
        let length = try #require(MenuBarLayout.revealLength(for: .drag, itemMinX: -4000, itemWidth: 30,
                                                             dividerMinX: -3900, dividerMaxX: r, notch: notch))
        #expect(landing(length, gap: 100) >= 850)
        #expect(MenuBarLayout.revealLength(for: .drag, itemMinX: -4500, itemWidth: 30,
                                           dividerMinX: -3900, dividerMaxX: r, notch: notch) == nil)
    }

    @Test func withoutNotchItemSitsNextToDivider() throws {
        #expect(MenuBarLayout.revealLength(for: .drag, itemMinX: -4000, itemWidth: 30, dividerMinX: -3900,
                                           dividerMaxX: r, notch: nil) == MenuBarLayout.minimumDividerLength)
    }
}

struct NearestHiddenTests {
    let divider = StatusWindow(id: 1, pid: 9, frame: CGRect(x: 1280, y: 0, width: 20, height: 24))

    @Test func picksTheHiddenItemTouchingTheDivider() {
        let far = StatusWindow(id: 2, pid: 3, frame: CGRect(x: 600, y: 0, width: 30, height: 24))
        let near = StatusWindow(id: 3, pid: 4, frame: CGRect(x: 1250, y: 0, width: 30, height: 24))
        let visible = StatusWindow(id: 4, pid: 5, frame: CGRect(x: 1300, y: 0, width: 30, height: 24))
        #expect(MenuBarLayout.nearestHidden(in: [far, visible, near, divider], divider: divider) == near)
    }

    @Test func ignoresPlaceholdersAndOtherDisplays() {
        let placeholder = StatusWindow(id: 2, pid: 3, frame: CGRect(x: 1270, y: 0, width: 0, height: 0))
        let otherScreen = StatusWindow(id: 3, pid: 4, frame: CGRect(x: 1260, y: -1080, width: 30, height: 24))
        let real = StatusWindow(id: 5, pid: 6, frame: CGRect(x: 1100, y: 0, width: 30, height: 24))
        #expect(MenuBarLayout.nearestHidden(in: [placeholder, otherScreen, real], divider: divider) == real)
    }
}

struct GridNavigationTests {
    // Two sections: 5 items in rows of 3, then 2 items.
    let sections = [["a", "b", "c", "d", "e"], ["f", "g"]]

    @Test func leftAndRightRunThroughSections() {
        #expect(GridNavigation.step(sections, from: "e", .right, columns: 3) == "f")
        #expect(GridNavigation.step(sections, from: "f", .left, columns: 3) == "e")
        #expect(GridNavigation.step(sections, from: "g", .right, columns: 3) == "g")
        #expect(GridNavigation.step(sections, from: nil, .right, columns: 3) == "a")
    }

    @Test func upAndDownKeepTheColumnAcrossSections() {
        #expect(GridNavigation.step(sections, from: "b", .down, columns: 3) == "e")
        #expect(GridNavigation.step(sections, from: "e", .down, columns: 3) == "g")  // column 1 in the next section
        #expect(GridNavigation.step(sections, from: "c", .down, columns: 3) == "e")  // row below is short: its last item
        #expect(GridNavigation.step(sections, from: "g", .up, columns: 3) == "e")    // last row of the previous section
        #expect(GridNavigation.step(sections, from: "a", .up, columns: 3) == "a")
    }
}
