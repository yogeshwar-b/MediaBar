import Foundation

public enum MediaSource: Equatable, Sendable {
    case appleMusic
    case spotify
    case browser(String)

    public var displayName: String {
        switch self {
        case .appleMusic:
            return "Apple Music"
        case .spotify:
            return "Spotify"
        case .browser(let name):
            return name
        }
    }

    public var isNative: Bool {
        switch self {
        case .appleMusic, .spotify:
            return true
        case .browser:
            return false
        }
    }
}

public struct TrackInfo: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let source: MediaSource
    public let isPlaying: Bool
    public let playbackPosition: TimeInterval?
    public let duration: TimeInterval?
    public let updatedAt: Date

    public init(
        title: String,
        artist: String = "",
        album: String = "",
        source: MediaSource,
        isPlaying: Bool,
        playbackPosition: TimeInterval? = nil,
        duration: TimeInterval? = nil,
        updatedAt: Date = Date()
    ) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source
        self.isPlaying = isPlaying
        self.playbackPosition = playbackPosition
        self.duration = duration
        self.updatedAt = updatedAt
    }

    /// Stable key identifying the song for lyrics lookup & caching.
    public var trackKey: String {
        "\(title.lowercased())|\(artist.lowercased())|\(album.lowercased())"
    }

    /// True if visible content and playback state match, ignoring `updatedAt` and `playbackPosition`.
    public func contentEqual(to other: TrackInfo?) -> Bool {
        guard let other else { return false }
        return title == other.title
            && artist == other.artist
            && album == other.album
            && source == other.source
            && isPlaying == other.isPlaying
    }

    /// Formats non-empty fields as "Song — Artist — Album", omitting empty fields cleanly.
    public var fullText: String {
        [title, artist, album]
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
    }

    /// Returns `(title, artist)` budgeted to fit within `maxLength` (including the " — " separator),
    /// ensuring a long song title never pushes the artist name off the menu bar.
    public func menuBarComponents(maxLength: Int = 60) -> (title: String, artist: String) {
        guard !title.isEmpty else { return ("", "") }
        guard !artist.isEmpty else {
            return (Self.truncate(title, to: maxLength), "")
        }

        let separatorCount = 3 // " — "
        if title.count + separatorCount + artist.count <= maxLength {
            return (title, artist)
        }

        // Reserve space for artist (up to 40% of maxLength, capped at its actual length)
        let maxArtistBudget = max(8, min(artist.count, Int(Double(maxLength) * 0.4)))
        let truncatedArtist = Self.truncate(artist, to: maxArtistBudget)
        let remainingForTitle = max(6, maxLength - separatorCount - truncatedArtist.count)
        let truncatedTitle = Self.truncate(title, to: remainingForTitle)
        return (truncatedTitle, truncatedArtist)
    }

    /// Formats the menu bar string as "Song — Artist" (omitting album to keep the menu bar concise),
    /// with smart truncation so it blends cleanly and avoids the notch.
    public func menuBarText(maxLength: Int = 60) -> String {
        let components = menuBarComponents(maxLength: maxLength)
        return [components.title, components.artist]
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard limit > 1, text.count > limit else { return text }
        let endIndex = text.index(text.startIndex, offsetBy: limit - 1)
        return String(text[..<endIndex]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
