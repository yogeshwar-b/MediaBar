import MediaBarLib

@MainActor
func runTitleParserTests(_ suite: TestSuite) {
    // 1. YouTube Artist - Song with notification badge
    let yt = TitleParser.parse(
        tabTitle: "(2) Daft Punk - Instant Crush (Official Video) - YouTube",
        url: "https://www.youtube.com/watch?v=a5uQMwRMHcs"
    )
    suite.expectEqual(yt?.artist, "Daft Punk", "YouTube artist")
    suite.expectEqual(yt?.title, "Instant Crush (Official Video)", "YouTube title")

    // 2. YouTube homepage returns nil
    let ytHome = TitleParser.parse(tabTitle: "YouTube", url: "https://www.youtube.com/")
    suite.expectEqual(ytHome, nil, "YouTube homepage ignored")

    // 3. Spotify Web playing format
    let sp = TitleParser.parse(
        tabTitle: "Starboy • The Weeknd",
        url: "https://open.spotify.com/track/7MXVkk9YMctZqd1Srtv4MB"
    )
    suite.expectEqual(sp?.title, "Starboy", "Spotify Web title")
    suite.expectEqual(sp?.artist, "The Weeknd", "Spotify Web artist")

    // 4. Spotify Web idle returns nil
    let spIdle = TitleParser.parse(
        tabTitle: "Spotify – Web Player: Music for everyone",
        url: "https://open.spotify.com/"
    )
    suite.expectEqual(spIdle, nil, "Spotify Web idle ignored")

    // 5. SoundCloud format
    let sc = TitleParser.parse(
        tabTitle: "▶ Midnight City by M83 | Listen online for free on SoundCloud",
        url: "https://soundcloud.com/m83/midnight-city"
    )
    suite.expectEqual(sc?.title, "Midnight City", "SoundCloud title")
    suite.expectEqual(sc?.artist, "M83", "SoundCloud artist")

    // 6. Apple Music Web format
    let am = TitleParser.parse(
        tabTitle: "Blinding Lights by The Weeknd on Apple Music",
        url: "https://music.apple.com/us/album/blinding-lights/1499378108"
    )
    suite.expectEqual(am?.title, "Blinding Lights", "Apple Music Web title")
    suite.expectEqual(am?.artist, "The Weeknd", "Apple Music Web artist")

    // 7. Non-media URL returns nil
    let gh = TitleParser.parse(tabTitle: "GitHub - MediaBar", url: "https://github.com/user/mediabar")
    suite.expectEqual(gh, nil, "Non-media URL ignored")

    // 8. Firefox window title: YouTube Music pipe format
    let ffYTM = TitleParser.parse(
        windowTitle: "Flower In A Hurricane [From GTAVI: Original Score] (feat. King Gizzard & the Lizard Wizard) | YouTube Music"
    )
    suite.expectEqual(
        ffYTM?.title,
        "Flower In A Hurricane [From GTAVI: Original Score] (feat. King Gizzard & the Lizard Wizard)",
        "Firefox YouTube Music pipe format title"
    )

    // 9. Firefox window title: Spotify Web
    let ffSp = TitleParser.parse(windowTitle: "Starboy • The Weeknd — Mozilla Firefox")
    suite.expectEqual(ffSp?.title, "Starboy", "Firefox Spotify Web title")
    suite.expectEqual(ffSp?.artist, "The Weeknd", "Firefox Spotify Web artist")

    // 10. Firefox non-media window title returns nil
    let ffDoc = TitleParser.parse(windowTitle: "Swift Documentation — Mozilla Firefox")
    suite.expectEqual(ffDoc, nil, "Firefox non-media title ignored")
}
