import AppKit
import Testing
@testable import NotchHub

struct NowPlayingSnapshotTests {
    @Test func parsesABridgeLine() throws {
        let line = Data(#"{"bundle":"com.google.Chrome.app.abc","title":"Carry You Home","artist":"Alex Warren","album":"","playing":true,"duration":166.8,"elapsedtime":123.2,"timestamp":1796255811.1,"playbackrate":1}"#.utf8)
        let snapshot = try #require(NowPlayingSnapshot(jsonLine: line))
        #expect(snapshot.bundleID == "com.google.Chrome.app.abc")
        #expect(snapshot.title == "Carry You Home" && snapshot.artist == "Alex Warren")
        #expect(snapshot.isPlaying && snapshot.duration == 166.8 && snapshot.elapsed == 123.2)
        #expect(snapshot.timestamp == Date(timeIntervalSince1970: 1796255811.1))
        #expect(snapshot.artwork == nil)
    }

    @Test func acceptsNumericPlayingAndDecodesArtwork() throws {
        let art = Data([1, 2, 3]).base64EncodedString()
        let line = Data(#"{"title":"T","playing":1,"duration":0,"artwork":"\#(art)"}"#.utf8)
        let snapshot = try #require(NowPlayingSnapshot(jsonLine: line))
        #expect(snapshot.isPlaying)
        #expect(snapshot.duration == nil)  // live streams report 0
        #expect(snapshot.artwork == Data([1, 2, 3]))
    }

    @Test func readsTheListOfSessions() throws {
        let line = Data(#"{"playing":false,"sources":[{"app":"com.spotify.client","send":"com.spotify.client"},{"app":"com.google.Chrome","send":"com.google.Chrome.helper"},{"app":"x"}]}"#.utf8)
        let snapshot = try #require(NowPlayingSnapshot(jsonLine: line))
        #expect(snapshot.title.isEmpty)
        #expect(snapshot.sources == [PlayerSource(app: "com.spotify.client", send: "com.spotify.client"),
                                     PlayerSource(app: "com.google.Chrome", send: "com.google.Chrome.helper")])
    }

    @Test func ignoresErrorsAndGarbage() {
        #expect(NowPlayingSnapshot(jsonLine: Data(#"{"error":"MediaRemote is unavailable"}"#.utf8)) == nil)
        #expect(NowPlayingSnapshot(jsonLine: Data("not json".utf8)) == nil)
    }

    @Test func splitsLinesAcrossReads() {
        let reader = LineReader()
        #expect(reader.append(Data(#"{"a":1}"#.utf8) + Data("\n{\"b\"".utf8)) == [Data(#"{"a":1}"#.utf8)])
        #expect(reader.append(Data(":2}\n".utf8)) == [Data(#"{"b":2}"#.utf8)])
        #expect(reader.append(Data()) == [])
    }
}

@MainActor
struct NowPlayingPositionTests {
    let start = Date(timeIntervalSince1970: 1000)

    @Test func movesOnWhilePlayingAndClampsToTheTrack() {
        let playing = NowPlaying(title: "T", artist: "", album: "", isPlaying: true, artwork: nil, player: nil,
                                 duration: 100, elapsed: 40, timestamp: start, rate: 1)
        #expect(playing.position(at: start.addingTimeInterval(10)) == 50)
        #expect(playing.position(at: start.addingTimeInterval(500)) == 100)
    }

    @Test func standsStillWhenPaused() {
        let paused = NowPlaying(title: "T", artist: "", album: "", isPlaying: false, artwork: nil, player: nil,
                                duration: 100, elapsed: 40, timestamp: start, rate: 1)
        #expect(paused.position(at: start.addingTimeInterval(30)) == 40)
    }

    @Test func seekingMovesThePlayheadAtOnceWithinTheTrack() throws {
        let media = MediaService()
        media.apply(NowPlayingSnapshot(bundleID: "com.google.Chrome", title: "Video", isPlaying: true,
                                       duration: 200, elapsed: 10, timestamp: start))
        media.seek(to: 90)
        let now = Date()
        let after = try #require(media.nowPlaying?.position(at: now))
        #expect(abs(after - 90) < 1)
        media.seek(to: 500)  // past the end
        #expect(media.nowPlaying?.elapsed == 200)
        media.seek(to: -5)
        #expect(media.nowPlaying?.elapsed == 0)
    }

    @Test func showsAnyAppAndKeepsArtworkForTheSameTrack() {
        let media = MediaService()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let png = bitmap?.representation(using: .png, properties: [:])
        media.apply(NowPlayingSnapshot(bundleID: "com.google.Chrome", title: "Video", isPlaying: true, artwork: png))
        #expect(media.nowPlaying?.player == "com.google.Chrome")
        #expect(media.nowPlaying?.artwork != nil)
        // Later reports of the same track carry no artwork.
        media.apply(NowPlayingSnapshot(bundleID: "com.google.Chrome", title: "Video", isPlaying: false))
        #expect(media.nowPlaying?.artwork != nil && media.nowPlaying?.isPlaying == false)
        // A new track drops the old picture.
        media.apply(NowPlayingSnapshot(bundleID: "com.google.Chrome", title: "Next video", isPlaying: true))
        #expect(media.nowPlaying?.artwork == nil)
        media.apply(nil)
        #expect(media.nowPlaying == nil)
        // Nothing playing, but paused sessions are still listed for the source menu.
        var paused = NowPlayingSnapshot(bundleID: nil, title: "", isPlaying: false)
        paused.sources = [PlayerSource(app: "com.spotify.client", send: "com.spotify.client")]
        media.apply(paused)
        #expect(media.nowPlaying == nil && media.sources.count == 1)
    }
}

struct SwipeTrackerTests {
    private func swipe(_ moves: [(CGFloat, CGFloat)]) -> (SwipeTracker.Direction?, Bool) {
        var tracker = SwipeTracker()
        _ = tracker.feed(fingerDX: 0, fingerDY: 0, phase: .began, momentum: false)
        var result: SwipeTracker.Direction?
        for (dx, dy) in moves {
            if let d = tracker.feed(fingerDX: dx, fingerDY: dy, phase: .changed, momentum: false) { result = d }
        }
        return (result, tracker.owns)
    }

    @Test func fingersLeftOncePerSwipeAndTheSwipeIsOwned() {
        var tracker = SwipeTracker()
        _ = tracker.feed(fingerDX: 0, fingerDY: 0, phase: .began, momentum: false)
        #expect(tracker.feed(fingerDX: -20, fingerDY: 1, phase: .changed, momentum: false) == nil)
        #expect(tracker.owns)
        #expect(tracker.feed(fingerDX: -20, fingerDY: 0, phase: .changed, momentum: false) == .left)
        #expect(tracker.feed(fingerDX: -80, fingerDY: 0, phase: .changed, momentum: false) == nil)
        #expect(tracker.feed(fingerDX: 0, fingerDY: 0, phase: .ended, momentum: false) == nil)
        // Momentum after the swipe still belongs to it.
        #expect(tracker.feed(fingerDX: -30, fingerDY: 0, phase: .other, momentum: true) == nil)
        #expect(tracker.owns)
    }

    @Test func eachDirection() {
        #expect(swipe([(40, 0)]).0 == .right)
        #expect(swipe([(0, -40)]) == (.up, false))  // vertical swipes are reported but not owned
        #expect(swipe([(2, 40)]) == (.down, false))
    }

    @Test func theAxisIsDecidedEarly() {
        // Starts vertical, then drifts sideways: still vertical, never a page turn.
        let (direction, owned) = swipe([(3, 12), (-60, 0)])
        #expect(direction == nil && !owned)
        // A short scroll is nothing.
        #expect(swipe([(0, 10)]).0 == nil)
    }
}

@MainActor
struct TabSelectionTests {
    private func model() -> NotchViewModel {
        NotchViewModel(geometry: .compute(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), leftAreaWidth: 662,
                                          rightAreaWidth: 662, safeAreaTop: 32, menuBarHeight: 24))
    }

    @Test func turningPastTheLastPageBouncesAndStays() async throws {
        let model = model()
        model.select(NotchTab.allCases.last!, animated: false)
        model.turnPage(forward: true)
        #expect(model.tab == NotchTab.allCases.last!)
        #expect(model.edgeNudge < 0)  // pulled the way the fingers went
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.edgeNudge == 0)
    }

    @Test func turningMovesOnePage() async throws {
        let model = model()
        model.select(.usage, animated: false)
        model.turnPage(forward: true)
        try await Task.sleep(for: .milliseconds(50))  // the page changes on the next run loop turn
        #expect(model.tab == .menuBar && model.movedForward && model.edgeNudge == 0)
        model.turnPage(forward: false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.tab == .usage && !model.movedForward)
    }

    @Test func neighboursStopAtTheEnds() {
        let model = NotchViewModel(geometry: .compute(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), leftAreaWidth: 662, rightAreaWidth: 662, safeAreaTop: 32, menuBarHeight: 24))
        model.select(.usage, animated: false)
        #expect(model.neighbour(forward: false) == nil)
        #expect(model.neighbour(forward: true) == .menuBar)
        model.select(NotchTab.allCases.last!, animated: false)
        #expect(model.movedForward)
        #expect(model.neighbour(forward: true) == nil)
        model.select(.apps, animated: false)
        #expect(!model.movedForward)
    }
}
