import Foundation
import MediaBarLib

@MainActor
func runTrackInfoTests(_ suite: TestSuite) {
    // 1. Song + Artist + Album
    let full = TrackInfo(
        title: "Bohemian Rhapsody",
        artist: "Queen",
        album: "A Night at the Opera",
        source: .appleMusic,
        isPlaying: true
    )
    suite.expectEqual(full.fullText, "Bohemian Rhapsody — Queen — A Night at the Opera", "fullText with album")
    suite.expectEqual(full.menuBarText(), "Bohemian Rhapsody — Queen", "menuBarText omits album")

    // 2. Song + Artist (empty album omitted)
    let noAlbum = TrackInfo(
        title: "Lofi Beats",
        artist: "ChilledCow",
        album: "",
        source: .browser("Chrome"),
        isPlaying: true
    )
    suite.expectEqual(noAlbum.fullText, "Lofi Beats — ChilledCow", "fullText omits empty album")

    // 3. Song only
    let titleOnly = TrackInfo(
        title: "Ambient Rain",
        source: .browser("Safari"),
        isPlaying: true
    )
    suite.expectEqual(titleOnly.fullText, "Ambient Rain", "fullText with title only")

    // 4. Truncation preserves artist even when song title is very long
    let longTrack = TrackInfo(
        title: "A Very Long Song Title That Exceeds Normal Width",
        artist: "Pink Floyd",
        album: "Super Long Album Title",
        source: .spotify,
        isPlaying: true
    )
    let components = longTrack.menuBarComponents(maxLength: 30)
    suite.expectEqual(components.artist, "Pink Floyd", "artist preserved when title is truncated")
    suite.expect(components.title.hasSuffix("…"), "long title ends with ellipsis")
    let truncated = longTrack.menuBarText(maxLength: 30)
    suite.expect(truncated.count <= 30, "truncated text fits within maxLength")

    // 5. Content equality ignores timestamp
    let t1 = TrackInfo(
        title: "Time",
        artist: "Pink Floyd",
        album: "The Dark Side of the Moon",
        source: .spotify,
        isPlaying: true,
        updatedAt: Date(timeIntervalSince1970: 100)
    )
    let t2 = TrackInfo(
        title: "Time",
        artist: "Pink Floyd",
        album: "The Dark Side of the Moon",
        source: .spotify,
        isPlaying: true,
        updatedAt: Date(timeIntervalSince1970: 200)
    )
    suite.expect(t1.contentEqual(to: t2), "contentEqual ignores updatedAt")
}
