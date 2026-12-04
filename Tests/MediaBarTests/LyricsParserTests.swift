import Foundation
import MediaBarLib

@MainActor
func runLyricsParserTests(_ suite: TestSuite) {
    let sampleLRC = """
    [ar:Queen]
    [ti:Bohemian Rhapsody]
    [00:00.50] Is this the real life?
    [00:04.25] Is this just fantasy?
    [00:08.00]
    [00:12.10][00:40.00] Caught in a landslide
    """

    let lines = LRCParser.parse(sampleLRC)
    suite.expectEqual(lines.count, 5, "parses all timestamped lines including multi-timestamp & instrumental break")
    suite.expectEqual(lines[0].text, "Is this the real life?", "first line text")
    suite.expect(abs(lines[0].timestamp - 0.50) < 0.001, "first line timestamp")
    suite.expectEqual(lines[2].text, "", "empty instrumental line preserved")
    suite.expectEqual(lines[3].text, "Caught in a landslide", "multi-timestamp first occurrence")
    suite.expectEqual(lines[4].text, "Caught in a landslide", "multi-timestamp second occurrence")
    suite.expect(abs(lines[4].timestamp - 40.0) < 0.001, "sorted by timestamp")

    // Active line lookup
    suite.expectEqual(LRCParser.activeLineIndex(in: lines, at: 0.2), nil, "before first lyric returns nil")
    suite.expectEqual(LRCParser.activeLineIndex(in: lines, at: 0.5), 0, "exact first timestamp matches index 0")
    suite.expectEqual(LRCParser.activeLineIndex(in: lines, at: 5.0), 1, "between lines returns previous line")
    suite.expectEqual(LRCParser.activeLineIndex(in: lines, at: 9.0), 2, "instrumental break matches empty line")
    suite.expectEqual(LRCParser.activeLineIndex(in: lines, at: 50.0), 4, "past last timestamp returns last line")

    // Plain unsynced lyrics should yield 0 lines
    let plain = """
    Is this the real life?
    Is this just fantasy?
    """
    suite.expectEqual(LRCParser.parse(plain).count, 0, "plain unsynced text produces no synced lines")

    // Disk cache round-trip across separate LyricsService instances (simulating app restart)
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("MediaBarLyricsTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let testTrack = TrackInfo(
        title: "Offline Cached Song",
        artist: "Test Artist",
        album: "Test Album",
        source: .spotify,
        isPlaying: true
    )

    final class ResultBox: @unchecked Sendable {
        var lines: [LyricLine]?
    }
    let box = ResultBox()
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        let writer = LyricsService(cacheDirectory: tempDir)
        await writer.prewarmDiskCache(rawLRC: "[00:01.00] Hello from disk\n[00:05.00] Second line", for: testTrack)

        // Fresh instance with empty in-memory cache should read straight from disk
        let reader = LyricsService(cacheDirectory: tempDir)
        box.lines = await reader.fetchSyncedLyrics(for: testTrack)
        sem.signal()
    }
    sem.wait()

    suite.expectEqual(box.lines?.count, 2, "disk cache persists lyrics across instances")
    suite.expectEqual(box.lines?.first?.text, "Hello from disk", "disk cache preserves lyric text")
}
