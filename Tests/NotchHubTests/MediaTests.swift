import Foundation
import Testing
@testable import NotchHub

@MainActor
struct MediaUpdateTests {
    @Test func readsMusicAndSpotifyPayloads() {
        let music = PlayerUpdate(["Name": "Song", "Artist": "A", "Album": "B", "Player State": "Playing", "PersistentID": NSNumber(value: 42)])
        #expect(music == PlayerUpdate(title: "Song", artist: "A", album: "B", state: "Playing", trackID: "42"))
        let spotify = PlayerUpdate(["Name": "Tune", "Player State": "Paused", "Track ID": "spotify:track:1"])
        #expect(spotify.trackID == "spotify:track:1" && spotify.state == "Paused")
    }

    @Test func pausedPlayerDoesNotReplaceAPlayingOne() {
        let media = MediaService()
        media.apply(PlayerUpdate(title: "Live", artist: "", album: "", state: "Playing", trackID: "1"), from: .spotify)
        media.apply(PlayerUpdate(title: "Old", artist: "", album: "", state: "Paused", trackID: "2"), from: .music)
        #expect(media.nowPlaying?.title == "Live")
    }

    @Test func stoppingClearsOnlyThatPlayer() {
        let media = MediaService()
        media.apply(PlayerUpdate(title: "Live", artist: "", album: "", state: "Playing", trackID: "1"), from: .spotify)
        media.apply(PlayerUpdate(title: "", artist: "", album: "", state: "Stopped", trackID: nil), from: .music)
        #expect(media.nowPlaying?.title == "Live")
        media.apply(PlayerUpdate(title: "", artist: "", album: "", state: "Stopped", trackID: nil), from: .spotify)
        #expect(media.nowPlaying == nil)
    }
}
