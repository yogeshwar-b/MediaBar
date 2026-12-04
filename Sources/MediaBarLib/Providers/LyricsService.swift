import CryptoKit
import Foundation

public struct LyricLine: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let text: String

    public init(timestamp: TimeInterval, text: String) {
        self.timestamp = timestamp
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum LRCParser {
    /// Parses an LRC string (`[mm:ss.xx] Line text`) into sorted `LyricLine` entries.
    /// Empty lyric lines (instrumental markers) are preserved with `text == ""` so the UI
    /// can cleanly fall back to `Song — Artist` during instrumental breaks.
    public static func parse(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            var timestamps: [TimeInterval] = []
            var cursor = line.startIndex

            while cursor < line.endIndex, line[cursor] == "[" {
                guard let closeIdx = line[cursor...].firstIndex(of: "]") else { break }
                let tagContent = String(line[line.index(after: cursor)..<closeIdx])
                if let seconds = parseTimestamp(tagContent) {
                    timestamps.append(seconds)
                    cursor = line.index(after: closeIdx)
                } else {
                    // Metadata tag like [ar:Artist] or [ti:Title] — ignore entire line
                    timestamps.removeAll()
                    break
                }
            }

            guard !timestamps.isEmpty else { continue }
            let text = String(line[cursor...]).trimmingCharacters(in: .whitespacesAndNewlines)
            for ts in timestamps {
                result.append(LyricLine(timestamp: ts, text: text))
            }
        }

        result.sort { $0.timestamp < $1.timestamp }
        return result
    }

    /// Returns the index of the active lyric line at `position`, or `nil` if before the first line.
    public static func activeLineIndex(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var best: Int?

        while low <= high {
            let mid = low + (high - low) / 2
            if lines[mid].timestamp <= position {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    private static func parseTimestamp(_ tag: String) -> TimeInterval? {
        // Supports mm:ss.xx, mm:ss.xxx, or mm:ss
        let parts = tag.split(separator: ":", maxSplits: 1)
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0 else {
            return nil
        }
        return minutes * 60.0 + seconds
    }
}

/// Lightweight, cached LRCLIB client that strictly returns **time-synced** lyrics only.
/// Plain (unsynced) lyrics are ignored and return `nil`.
public actor LyricsService {
    private struct LRCLibRecord: Decodable {
        let syncedLyrics: String?
        let duration: Double?
    }

    private enum CacheEntry {
        case synced([LyricLine])
        case unavailable
    }

    private var cache: [String: CacheEntry] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 64
    private let maxDiskBytes: Int64 = 1_073_741_824 // 1 GB
    private let cacheDirectory: URL?
    private let session: URLSession

    public init(cacheDirectory: URL? = LyricsService.defaultCacheDirectory()) {
        self.cacheDirectory = cacheDirectory

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    public static func defaultCacheDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches
            .appendingPathComponent("MediaBar", isDirectory: true)
            .appendingPathComponent("lyrics", isDirectory: true)
    }

    /// Fetches time-synced lyrics for the given track, or `nil` if only plain/no lyrics exist.
    public func fetchSyncedLyrics(for track: TrackInfo) async -> [LyricLine]? {
        guard !track.title.isEmpty, !track.artist.isEmpty else { return nil }

        let key = track.trackKey

        // 1. Hot in-memory cache
        if let cached = cache[key] {
            switch cached {
            case .synced(let lines): return lines
            case .unavailable: return nil
            }
        }

        // 2. Persistent disk cache (~/Library/Caches/MediaBar/lyrics/)
        if let diskEntry = readFromDisk(for: key) {
            storeInMemory(diskEntry, for: key)
            switch diskEntry {
            case .synced(let lines): return lines
            case .unavailable: return nil
            }
        }

        // 3. Network: try exact /api/get first
        if let rawLRC = await queryGetEndpoint(track: track) {
            let lines = LRCParser.parse(rawLRC)
            if !lines.isEmpty {
                storeInMemory(.synced(lines), for: key)
                writeLRCToDisk(rawLRC, for: key)
                return lines
            }
        }

        // 4. Network: fall back to /api/search and pick the best match that has syncedLyrics
        if let rawLRC = await querySearchEndpoint(track: track) {
            let lines = LRCParser.parse(rawLRC)
            if !lines.isEmpty {
                storeInMemory(.synced(lines), for: key)
                writeLRCToDisk(rawLRC, for: key)
                return lines
            }
        }

        storeInMemory(.unavailable, for: key)
        writeMissToDisk(for: key)
        return nil
    }

    /// Stores raw LRC content directly into the disk cache (used by tests and offline prewarming).
    public func prewarmDiskCache(rawLRC: String, for track: TrackInfo) {
        let key = track.trackKey
        writeLRCToDisk(rawLRC, for: key)
    }

    private func queryGetEndpoint(track: TrackInfo) async -> String? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        if !track.album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: track.album))
        }
        if let duration = track.duration, duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(round(duration)))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("MediaBar/1.0 (https://github.com/yogeshwar-b/MediaBar)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let record = try JSONDecoder().decode(LRCLibRecord.self, from: data)
            guard let synced = record.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return synced
        } catch {
            return nil
        }
    }

    private func querySearchEndpoint(track: TrackInfo) async -> String? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("MediaBar/1.0 (https://github.com/yogeshwar-b/MediaBar)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let records = try JSONDecoder().decode([LRCLibRecord].self, from: data)
            let syncedRecords = records.filter {
                guard let s = $0.syncedLyrics else { return false }
                return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !syncedRecords.isEmpty else { return nil }

            // Prefer closest duration match if track duration is known
            let best: LRCLibRecord
            if let targetDuration = track.duration, targetDuration > 0 {
                best = syncedRecords.min(by: { a, b in
                    let da = abs((a.duration ?? .greatestFiniteMagnitude) - targetDuration)
                    let db = abs((b.duration ?? .greatestFiniteMagnitude) - targetDuration)
                    return da < db
                }) ?? syncedRecords[0]
            } else {
                best = syncedRecords[0]
            }

            return best.syncedLyrics
        } catch {
            return nil
        }
    }

    // MARK: - Memory & Disk Cache

    private func storeInMemory(_ entry: CacheEntry, for key: String) {
        if cache[key] == nil {
            cacheOrder.append(key)
            if cacheOrder.count > maxCacheEntries, let oldest = cacheOrder.first {
                cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = entry
    }

    private func hashedFilename(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func lrcFileURL(for key: String) -> URL? {
        cacheDirectory?.appendingPathComponent("\(hashedFilename(for: key)).lrc")
    }

    private func missFileURL(for key: String) -> URL? {
        cacheDirectory?.appendingPathComponent("\(hashedFilename(for: key)).miss")
    }

    private func readFromDisk(for key: String) -> CacheEntry? {
        let fm = FileManager.default
        if let lrcURL = lrcFileURL(for: key),
           let raw = try? String(contentsOf: lrcURL, encoding: .utf8) {
            let lines = LRCParser.parse(raw)
            if !lines.isEmpty {
                return .synced(lines)
            }
        }

        if let missURL = missFileURL(for: key), fm.fileExists(atPath: missURL.path) {
            return .unavailable
        }

        return nil
    }

    private func writeLRCToDisk(_ rawLRC: String, for key: String) {
        guard let dir = cacheDirectory, let fileURL = lrcFileURL(for: key) else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try rawLRC.write(to: fileURL, atomically: true, encoding: .utf8)
            if let missURL = missFileURL(for: key) {
                try? fm.removeItem(at: missURL)
            }
        } catch {
            // Disk cache is best-effort; never fail playback display
        }
    }

    private func writeMissToDisk(for key: String) {
        guard let dir = cacheDirectory, let fileURL = missFileURL(for: key) else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data().write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort
        }
    }

    /// Prunes the oldest cached files if total cache size exceeds 1 GB. Called once on app launch.
    public func pruneDiskCacheIfNeeded() {
        guard let dir = cacheDirectory else { return }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: Array(keys),
            options: .skipsHiddenFiles
        ) else {
            return
        }

        var entries: [(url: URL, size: Int64, modDate: Date)] = []
        var totalBytes: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: keys)
            let size = Int64(values?.fileSize ?? 0)
            let modDate = values?.contentModificationDate ?? .distantPast
            totalBytes += size
            entries.append((url, size, modDate))
        }

        guard totalBytes > maxDiskBytes else { return }

        entries.sort { $0.modDate < $1.modDate }
        for entry in entries {
            guard totalBytes > maxDiskBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }
}
