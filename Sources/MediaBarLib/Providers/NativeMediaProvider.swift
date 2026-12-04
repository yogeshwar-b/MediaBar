import AppKit
import Foundation

/// Zero-CPU event-driven provider for native macOS media apps (Apple Music & Spotify)
/// via DistributedNotificationCenter, with a single startup check for already-running apps.
@MainActor
public final class NativeMediaProvider {
    private var observers: [NSObjectProtocol] = []
    private var onUpdate: ((TrackInfo?) -> Void)?
    private let startupQueue = DispatchQueue(label: "com.mediabar.native-startup", qos: .utility)

    private static let musicBundleID = "com.apple.Music"
    private static let spotifyBundleID = "com.spotify.client"

    public init() {}

    public func start(onUpdate: @escaping (TrackInfo?) -> Void) {
        self.onUpdate = onUpdate
        let center = DistributedNotificationCenter.default()

        let musicObserver = center.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let track = Self.parseNotification(notification, source: .appleMusic)
            MainActor.assumeIsolated {
                self?.emitAndEnrichPosition(track, appName: "Music")
            }
        }

        let spotifyObserver = center.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let track = Self.parseNotification(notification, source: .spotify)
            MainActor.assumeIsolated {
                self?.emitAndEnrichPosition(track, appName: "Spotify")
            }
        }

        observers = [musicObserver, spotifyObserver]
        checkAlreadyRunningAppsOnce()
    }

    public func stop() {
        let center = DistributedNotificationCenter.default()
        for observer in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
        onUpdate = nil
    }

    // MARK: - Notification Parsing

    private nonisolated static func parseNotification(
        _ notification: Notification,
        source: MediaSource
    ) -> TrackInfo? {
        guard let info = notification.userInfo else { return nil }
        let state = (info["Player State"] as? String ?? "").lowercased()
        let isPlaying = (state == "playing")

        let title = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""
        let album = info["Album"] as? String ?? ""

        if !isPlaying || title.isEmpty {
            return TrackInfo(
                title: title,
                artist: artist,
                album: album,
                source: source,
                isPlaying: false
            )
        }

        return TrackInfo(
            title: title,
            artist: artist,
            album: album,
            source: source,
            isPlaying: true
        )
    }

    // MARK: - Playback Position Enrichment (one-shot on track/state change)

    private func emitAndEnrichPosition(_ track: TrackInfo?, appName: String) {
        onUpdate?(track)
        guard let track, track.isPlaying, !track.title.isEmpty else { return }

        startupQueue.async { [weak self] in
            if let enriched = Self.queryNativeApp(appName: appName, source: track.source) {
                Task { @MainActor [weak self] in
                    self?.onUpdate?(enriched)
                }
            }
        }
    }

    // MARK: - One-Shot Startup Check (never launches closed apps)

    private func checkAlreadyRunningAppsOnce() {
        let runningIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        let checkSpotify = runningIDs.contains(Self.spotifyBundleID)
        let checkMusic = runningIDs.contains(Self.musicBundleID)

        guard checkSpotify || checkMusic else { return }

        startupQueue.async { [weak self] in
            var found: TrackInfo?

            if checkSpotify {
                found = Self.queryNativeApp(appName: "Spotify", source: .spotify)
            }
            if found == nil, checkMusic {
                found = Self.queryNativeApp(appName: "Music", source: .appleMusic)
            }

            if let track = found {
                Task { @MainActor [weak self] in
                    self?.onUpdate?(track)
                }
            }
        }
    }

    private nonisolated static func queryNativeApp(appName: String, source: MediaSource) -> TrackInfo? {
        let scriptSource = """
        tell application "\(appName)"
            if player state is playing then
                set tName to name of current track
                set tArtist to artist of current track
                set tAlbum to album of current track
                set tPos to player position
                set tDur to duration of current track
                return tName & "|||" & tArtist & "|||" & tAlbum & "|||" & (tPos as string) & "|||" & (tDur as string)
            end if
        end tell
        """

        var error: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else { return nil }
        let descriptor = script.executeAndReturnError(&error)
        guard error == nil, let result = descriptor.stringValue, !result.isEmpty else {
            return nil
        }

        let parts = result.components(separatedBy: "|||")
        guard !parts.isEmpty, !parts[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let pos = parts.count > 3 ? Double(parts[3]) : nil
        var dur = parts.count > 4 ? Double(parts[4]) : nil
        // Spotify reports duration in milliseconds, whereas Apple Music reports seconds.
        if source == .spotify, let d = dur, d > 10000 {
            dur = d / 1000.0
        }

        return TrackInfo(
            title: parts[0],
            artist: parts.count > 1 ? parts[1] : "",
            album: parts.count > 2 ? parts[2] : "",
            source: source,
            isPlaying: true,
            playbackPosition: pos,
            duration: dur
        )
    }
}
