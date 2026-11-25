import MediaBarLib

@MainActor
func runMediaStateResolverTests(_ suite: TestSuite) {
    // 1. Does not poll browsers when silent
    var r1 = MediaStateResolver()
    r1.updateAudioRunning(false)
    suite.expect(!r1.shouldPollBrowsers, "no browser polling when silent")
    suite.expectEqual(r1.activeTrack, nil, "no active track when silent")

    // 2. Polls browsers when audio is running and no native track
    var r2 = MediaStateResolver()
    r2.updateAudioRunning(true)
    suite.expect(r2.shouldPollBrowsers, "polls browsers when audio running without native track")

    // 3. Native takes priority and stops browser polling
    var r3 = MediaStateResolver()
    r3.updateAudioRunning(true)
    let browserTrack = TrackInfo(title: "Video", artist: "Channel", source: .browser("Chrome"), isPlaying: true)
    r3.updateBrowser(browserTrack)
    suite.expectEqual(r3.activeTrack, browserTrack, "browser track active")

    let spotifyTrack = TrackInfo(title: "Dreams", artist: "Fleetwood Mac", album: "Rumours", source: .spotify, isPlaying: true)
    r3.updateNative(spotifyTrack)
    suite.expectEqual(r3.activeTrack, spotifyTrack, "native track overrides browser")
    suite.expect(!r3.shouldPollBrowsers, "native track stops browser polling")

    // 4. Stopping audio clears browser track
    var r4 = MediaStateResolver()
    r4.updateAudioRunning(true)
    r4.updateBrowser(TrackInfo(title: "Song", artist: "Artist", source: .browser("Safari"), isPlaying: true))
    suite.expect(r4.activeTrack != nil, "browser track present while audio running")
    r4.updateAudioRunning(false)
    suite.expectEqual(r4.activeTrack, nil, "browser track cleared when audio stops")
    suite.expect(!r4.shouldPollBrowsers, "browser polling stops when audio stops")

    // 5. Sleep suspends browser polling
    var r5 = MediaStateResolver()
    r5.updateAudioRunning(true)
    r5.updateSystemAsleep(true)
    suite.expect(!r5.shouldPollBrowsers, "sleep suspends browser polling")
    r5.updateSystemAsleep(false)
    suite.expect(r5.shouldPollBrowsers, "wake resumes browser polling")

    // 6. Disabling browser detection clears browser track
    var r6 = MediaStateResolver()
    r6.updateAudioRunning(true)
    r6.updateBrowser(TrackInfo(title: "Song", artist: "Artist", source: .browser("Chrome"), isPlaying: true))
    r6.updateBrowserDetectionEnabled(false)
    suite.expectEqual(r6.activeTrack, nil, "disabling browser detection clears track")
    suite.expect(!r6.shouldPollBrowsers, "disabling browser detection stops polling")
}
