import Foundation

public struct ParsedTrack: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String

    public init(title: String, artist: String = "", album: String = "") {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum TitleParser {
    private static let mediaHosts: [String] = [
        "youtube.com",
        "youtu.be",
        "music.youtube.com",
        "open.spotify.com",
        "soundcloud.com",
        "music.apple.com",
        "bandcamp.com",
        "listen.tidal.com",
        "tidal.com",
        "deezer.com",
        "twitch.tv",
        "vimeo.com",
        "mixcloud.com",
        "music.amazon."
    ]

    /// Returns true if the URL belongs to a known media / streaming site.
    public static func isMediaURL(_ urlString: String) -> Bool {
        let lower = urlString.lowercased()
        return mediaHosts.contains { lower.contains($0) }
    }

    /// Parses a browser tab's title and URL into `(title, artist, album)`.
    public static func parse(tabTitle: String, url: String) -> ParsedTrack? {
        let cleaned = stripNotificationBadge(from: tabTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let lowerURL = url.lowercased()

        // 1. Spotify Web
        if lowerURL.contains("open.spotify.com") {
            return parseSpotifyWeb(cleaned)
        }

        // 2. YouTube Music
        if lowerURL.contains("music.youtube.com") {
            return parseYouTube(cleaned, suffix: " - YouTube Music")
        }

        // 3. YouTube
        if lowerURL.contains("youtube.com") || lowerURL.contains("youtu.be") {
            return parseYouTube(cleaned, suffix: " - YouTube")
        }

        // 4. SoundCloud
        if lowerURL.contains("soundcloud.com") {
            return parseSoundCloud(cleaned)
        }

        // 5. Apple Music Web
        if lowerURL.contains("music.apple.com") {
            return parseAppleMusicWeb(cleaned)
        }

        // 6. Bandcamp
        if lowerURL.contains("bandcamp.com") {
            return parseBandcamp(cleaned)
        }

        // 7. Other known media hosts
        if isMediaURL(lowerURL) {
            return parseGeneric(cleaned)
        }

        return nil
    }

    /// Parses a browser window title (without URL, e.g. from Firefox) into `(title, artist, album)`.
    public static func parse(windowTitle: String) -> ParsedTrack? {
        var cleaned = stripNotificationBadge(from: windowTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = stripSuffix(cleaned, suffixes: [
            " — Mozilla Firefox",
            " - Mozilla Firefox",
            " — Firefox Developer Edition",
            " — Firefox Nightly",
            " — Zen Browser"
        ])
        guard !cleaned.isEmpty else { return nil }

        // YouTube Music
        if cleaned.hasSuffix(" - YouTube Music") || cleaned.hasSuffix(" | YouTube Music") {
            return parseYouTube(cleaned, suffix: " - YouTube Music")
        }

        // YouTube
        if cleaned.hasSuffix(" - YouTube") || cleaned.hasSuffix(" | YouTube") {
            return parseYouTube(cleaned, suffix: " - YouTube")
        }

        // Spotify Web ("Song • Artist" or "... | Spotify")
        if cleaned.contains(" • ") || cleaned.hasSuffix(" | Spotify") || cleaned.hasSuffix(" - Spotify") {
            return parseSpotifyWeb(cleaned)
        }

        // SoundCloud
        if cleaned.hasPrefix("▶ ")
            || cleaned.hasSuffix(" - SoundCloud")
            || cleaned.contains("on SoundCloud") {
            return parseSoundCloud(cleaned)
        }

        // Apple Music Web
        if cleaned.hasSuffix(" on Apple Music") || cleaned.hasSuffix(" - Apple Music") {
            return parseAppleMusicWeb(cleaned)
        }

        // Other known streaming sites
        for suffix in [" - TIDAL", " | TIDAL", " - Deezer", " - Amazon Music", " - Mixcloud", " - Twitch", " - Vimeo"] {
            if cleaned.hasSuffix(suffix) {
                return parseGeneric(cleaned)
            }
        }

        return nil
    }

    // MARK: - Site-specific parsers

    private static func parseSpotifyWeb(_ title: String) -> ParsedTrack? {
        // Idle / browse pages
        if title == "Spotify" || title.hasPrefix("Spotify –") || title.hasPrefix("Spotify -") {
            return nil
        }

        // Playing format: "Song • Artist"
        if let bulletRange = title.range(of: " • ") {
            let song = String(title[..<bulletRange.lowerBound])
            let artist = String(title[bulletRange.upperBound...])
            return ParsedTrack(title: song, artist: artist)
        }

        // Track page format: "Song - song and lyrics by Artist | Spotify"
        let withoutSuffix = stripSuffix(title, suffixes: [" | Spotify", " - Spotify"])
        if let byRange = withoutSuffix.range(of: " - song and lyrics by ", options: .caseInsensitive) {
            let song = String(withoutSuffix[..<byRange.lowerBound])
            let artist = String(withoutSuffix[byRange.upperBound...])
            return ParsedTrack(title: song, artist: artist)
        }
        if let byRange = withoutSuffix.range(of: " - song by ", options: .caseInsensitive) {
            let song = String(withoutSuffix[..<byRange.lowerBound])
            let artist = String(withoutSuffix[byRange.upperBound...])
            return ParsedTrack(title: song, artist: artist)
        }

        return parseGeneric(withoutSuffix)
    }

    private static func parseYouTube(_ title: String, suffix: String) -> ParsedTrack? {
        let stripped = stripSuffix(title, suffixes: [
            suffix,
            " - YouTube Music",
            " | YouTube Music",
            " - YouTube",
            " | YouTube"
        ])
        if stripped.isEmpty || stripped == "YouTube" || stripped == "YouTube Music" {
            return nil
        }

        // Common music video format: "Artist - Song Title" or "Artist — Song Title"
        if let (first, second) = splitArtistAndSong(stripped) {
            // On YouTube, "Artist - Song" is the dominant convention.
            return ParsedTrack(title: second, artist: first)
        }

        return ParsedTrack(title: stripped)
    }

    private static func parseSoundCloud(_ title: String) -> ParsedTrack? {
        let stripped = stripSuffix(title, suffixes: [
            " | Listen online for free on SoundCloud",
            " | Free Listening on SoundCloud",
            " - SoundCloud"
        ])
        if stripped.isEmpty || stripped == "SoundCloud" {
            return nil
        }
        // Playing format often starts with "▶ " or "Stream "
        var clean = stripped
        if clean.hasPrefix("▶ ") {
            clean = String(clean.dropFirst(2))
        } else if clean.hasPrefix("Stream ") {
            clean = String(clean.dropFirst(7))
        }

        if let byRange = clean.range(of: " by ", options: [.backwards, .caseInsensitive]) {
            let song = String(clean[..<byRange.lowerBound])
            let artist = String(clean[byRange.upperBound...])
            return ParsedTrack(title: song, artist: artist)
        }

        return ParsedTrack(title: clean)
    }

    private static func parseAppleMusicWeb(_ title: String) -> ParsedTrack? {
        let stripped = stripSuffix(title, suffixes: [" - Apple Music", " on Apple Music"])
        if stripped.isEmpty || stripped == "Apple Music" {
            return nil
        }
        if let byRange = stripped.range(of: " by ", options: [.backwards, .caseInsensitive]) {
            let song = String(stripped[..<byRange.lowerBound])
            let artist = String(stripped[byRange.upperBound...])
            return ParsedTrack(title: song, artist: artist)
        }
        return ParsedTrack(title: stripped)
    }

    private static func parseBandcamp(_ title: String) -> ParsedTrack? {
        // Bandcamp format: "Track | Artist" or "Album | Artist"
        let parts = title.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count >= 2 && !parts[0].isEmpty && !parts[1].isEmpty {
            return ParsedTrack(title: parts[0], artist: parts[1])
        }
        return ParsedTrack(title: title)
    }

    private static func parseGeneric(_ title: String) -> ParsedTrack? {
        let stripped = stripSuffix(title, suffixes: [
            " - Twitch",
            " - Vimeo",
            " - Deezer",
            " - TIDAL",
            " | TIDAL",
            " - Mixcloud",
            " - Amazon Music"
        ])
        guard !stripped.isEmpty else { return nil }
        if let (first, second) = splitArtistAndSong(stripped) {
            return ParsedTrack(title: second, artist: first)
        }
        return ParsedTrack(title: stripped)
    }

    // MARK: - Helpers

    private static func stripNotificationBadge(from title: String) -> String {
        // Strips leading "(1) " or "(23) " notification counters
        guard title.hasPrefix("("),
              let closeIdx = title.firstIndex(of: ")") else {
            return title
        }
        let inside = title[title.index(after: title.startIndex)..<closeIdx]
        guard !inside.isEmpty, inside.allSatisfy({ $0.isNumber }) else {
            return title
        }
        let remainder = title[title.index(after: closeIdx)...]
        return remainder.trimmingCharacters(in: .whitespaces)
    }

    private static func stripSuffix(_ text: String, suffixes: [String]) -> String {
        for suffix in suffixes {
            if text.hasSuffix(suffix) {
                return String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }

    private static func splitArtistAndSong(_ text: String) -> (String, String)? {
        for separator in [" — ", " – ", " - "] {
            if let range = text.range(of: separator) {
                let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty && !right.isEmpty {
                    return (left, right)
                }
            }
        }
        return nil
    }
}
