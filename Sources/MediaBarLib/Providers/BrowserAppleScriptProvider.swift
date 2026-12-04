import AppKit
import Foundation

/// Adaptive, low-overhead browser media reader using macOS Automation / AppleScript.
/// Never launches closed browsers, pauses completely when silent or asleep, and caches
/// per-browser JS-from-Apple-Events availability so it never wastes work on failing calls.
public final class BrowserAppleScriptProvider: @unchecked Sendable {
    private enum BrowserKind {
        case safari
        case chromium
        case firefox
    }

    private struct SupportedBrowser {
        let bundleID: String
        let appName: String
        let displayName: String
        let kind: BrowserKind
    }

    private static let supportedBrowsers: [SupportedBrowser] = [
        SupportedBrowser(bundleID: "com.apple.Safari", appName: "Safari", displayName: "Safari", kind: .safari),
        SupportedBrowser(bundleID: "com.google.Chrome", appName: "Google Chrome", displayName: "Chrome", kind: .chromium),
        SupportedBrowser(bundleID: "org.mozilla.firefox", appName: "Firefox", displayName: "Firefox", kind: .firefox),
        SupportedBrowser(bundleID: "org.mozilla.firefoxdeveloperedition", appName: "Firefox Developer Edition", displayName: "Firefox", kind: .firefox),
        SupportedBrowser(bundleID: "org.mozilla.nightly", appName: "Firefox Nightly", displayName: "Firefox", kind: .firefox),
        SupportedBrowser(bundleID: "app.zen-browser.zen", appName: "Zen", displayName: "Zen", kind: .firefox),
        SupportedBrowser(bundleID: "company.thebrowser.Browser", appName: "Arc", displayName: "Arc", kind: .chromium),
        SupportedBrowser(bundleID: "com.brave.Browser", appName: "Brave Browser", displayName: "Brave", kind: .chromium),
        SupportedBrowser(bundleID: "com.microsoft.edgemac", appName: "Microsoft Edge", displayName: "Edge", kind: .chromium),
        SupportedBrowser(bundleID: "com.vivaldi.Vivaldi", appName: "Vivaldi", displayName: "Vivaldi", kind: .chromium),
        SupportedBrowser(bundleID: "com.operasoftware.Opera", appName: "Opera", displayName: "Opera", kind: .chromium)
    ]

    /// Tiny inline JS snippet that reads navigator.mediaSession.metadata (exact title, artist, album)
    /// plus currentTime & duration when a media element is actively playing on the page.
    private static let mediaSessionJS = #"""
    (function(){
      var els = document.querySelectorAll('audio,video');
      var activeEl = null;
      for (var i = 0; i < els.length; i++) {
        if (!els[i].paused && !els[i].ended) { activeEl = els[i]; break; }
      }
      var ms = navigator.mediaSession;
      var playing = !!activeEl || (ms && ms.playbackState === 'playing');
      if (!playing) return '';
      var m = ms && ms.metadata;
      if (m && m.title) {
        var pos = activeEl && isFinite(activeEl.currentTime) ? activeEl.currentTime.toFixed(3) : '';
        var dur = activeEl && isFinite(activeEl.duration) ? activeEl.duration.toFixed(3) : '';
        return [m.title || '', m.artist || '', m.album || '', pos, dur].join('|||');
      }
      return '__PLAYING_NO_META__';
    })()
    """#

    private let queue = DispatchQueue(label: "com.mediabar.browser-poller", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var jsRetryAfter: [String: Date] = [:]
    private var onUpdate: (@Sendable (TrackInfo?) -> Void)?

    public init() {}

    deinit {
        stopPolling()
    }

    /// Starts adaptive background polling. Caller (`MediaCoordinator`) only invokes this
    /// when browser detection is enabled, the Mac is awake, audio is running, and no native app is playing.
    public func startPolling(onUpdate: @escaping @Sendable (TrackInfo?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onUpdate = onUpdate
            guard self.timer == nil else { return }

            let interval: TimeInterval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 8.0 : 3.0
            let source = DispatchSource.makeTimerSource(queue: self.queue)
            source.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(500))
            source.setEventHandler { [weak self] in
                self?.pollOnce()
            }
            self.timer = source
            source.resume()
        }
    }

    public func stopPolling() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
        }
    }

    /// Triggers an immediate single check (e.g. right when CoreAudio reports audio started).
    public func pollNow() {
        queue.async { [weak self] in
            self?.pollOnce()
        }
    }

    // MARK: - Polling Implementation

    private func pollOnce() {
        let runningBrowsers = activeRunningBrowsers()
        guard !runningBrowsers.isEmpty else {
            onUpdate?(nil)
            return
        }

        for browser in runningBrowsers {
            if let track = queryBrowser(browser) {
                onUpdate?(track)
                return
            }
        }

        onUpdate?(nil)
    }

    private func activeRunningBrowsers() -> [SupportedBrowser] {
        let runningApps = NSWorkspace.shared.runningApplications
        let runningIDs = Set(runningApps.compactMap(\.bundleIdentifier))
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        var matches = Self.supportedBrowsers.filter { runningIDs.contains($0.bundleID) }
        // Prioritize frontmost browser if it's one of the supported browsers
        if let frontmostID, let idx = matches.firstIndex(where: { $0.bundleID == frontmostID }) {
            let front = matches.remove(at: idx)
            matches.insert(front, at: 0)
        }
        return matches
    }

    private func queryBrowser(_ browser: SupportedBrowser) -> TrackInfo? {
        if browser.kind == .firefox {
            return queryFirefoxWindows(browser)
        }

        // 1. Try exact MediaSession JS query across media tabs if not in cooldown
        let now = Date()
        let canTryJS = (jsRetryAfter[browser.bundleID] ?? .distantPast) <= now
        if canTryJS {
            let jsResult = queryMediaSessionViaJS(browser)
            switch jsResult {
            case .track(let track):
                jsRetryAfter.removeValue(forKey: browser.bundleID)
                return track
            case .playingWithoutMetadata:
                jsRetryAfter.removeValue(forKey: browser.bundleID)
                // Fall through to tab-title parser below
                break
            case .notPlaying:
                jsRetryAfter.removeValue(forKey: browser.bundleID)
                // JS ran cleanly and confirmed no media tab is actively playing;
                // do not fall back to artist-less tab titles (prevents track-change flicker).
                return nil
            case .jsNotAllowed:
                // Back off for 15s so enabling the setting is picked up automatically without restarting
                jsRetryAfter[browser.bundleID] = now.addingTimeInterval(15)
            }
        }

        // 2. Fallback: read active tab (or first recognized media tab) title & URL
        guard let (tabTitle, tabURL) = queryMediaTabTitleAndURL(browser) else {
            return nil
        }

        guard let parsed = TitleParser.parse(tabTitle: tabTitle, url: tabURL) else {
            return nil
        }

        return TrackInfo(
            title: parsed.title,
            artist: parsed.artist,
            album: parsed.album,
            source: .browser(browser.displayName),
            isPlaying: true
        )
    }

    private enum JSQueryResult {
        case track(TrackInfo)
        case playingWithoutMetadata
        case notPlaying
        case jsNotAllowed
    }

    private func queryMediaSessionViaJS(_ browser: SupportedBrowser) -> JSQueryResult {
        let escapedJS = Self.mediaSessionJS
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let scriptSource: String
        switch browser.kind {
        case .safari:
            scriptSource = """
            tell application "\(browser.appName)"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if u contains "youtube" or u contains "youtu.be" or u contains "spotify" or u contains "soundcloud" or u contains "music.apple" or u contains "bandcamp" or u contains "tidal" or u contains "deezer" or u contains "twitch" or u contains "vimeo" or u contains "mixcloud" or u contains "music.amazon" then
                            set res to do JavaScript "\(escapedJS)" in t
                            if res is not "" then return res
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        case .chromium:
            scriptSource = """
            tell application "\(browser.appName)"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if u contains "youtube" or u contains "youtu.be" or u contains "spotify" or u contains "soundcloud" or u contains "music.apple" or u contains "bandcamp" or u contains "tidal" or u contains "deezer" or u contains "twitch" or u contains "vimeo" or u contains "mixcloud" or u contains "music.amazon" then
                            set res to execute t javascript "\(escapedJS)"
                            if res is not "" then return res
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        case .firefox:
            return .jsNotAllowed
        }

        var error: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else { return .notPlaying }
        let descriptor = script.executeAndReturnError(&error)

        if let error {
            let message = (error[NSAppleScript.errorMessage] as? String ?? "").lowercased()
            if message.contains("javascript") || message.contains("apple events") || message.contains("not allowed") {
                return .jsNotAllowed
            }
            return .notPlaying
        }

        guard let output = descriptor.stringValue, !output.isEmpty else {
            return .notPlaying
        }

        if output == "__PLAYING_NO_META__" {
            return .playingWithoutMetadata
        }

        let parts = output.components(separatedBy: "|||")
        guard !parts.isEmpty, !parts[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .playingWithoutMetadata
        }

        let pos = parts.count > 3 ? Double(parts[3]) : nil
        let dur = parts.count > 4 ? Double(parts[4]) : nil

        return .track(
            TrackInfo(
                title: parts[0],
                artist: parts.count > 1 ? parts[1] : "",
                album: parts.count > 2 ? parts[2] : "",
                source: .browser(browser.displayName),
                isPlaying: true,
                playbackPosition: pos,
                duration: dur
            )
        )
    }

    private func queryMediaTabTitleAndURL(_ browser: SupportedBrowser) -> (String, String)? {
        // First check active tab; if not a media URL, scan tabs in the front window for a known media site.
        let scriptSource: String
        switch browser.kind {
        case .safari:
            scriptSource = """
            tell application "\(browser.appName)"
                if (count of windows) = 0 then return ""
                set w to front window
                set activeT to current tab of w
                set activeURL to URL of activeT
                set activeName to name of activeT
                set output to activeName & "|||" & activeURL
                repeat with t in tabs of w
                    set u to URL of t
                    set n to name of t
                    set output to output & "\n" & n & "|||" & u
                end repeat
                return output
            end tell
            """
        case .chromium:
            scriptSource = """
            tell application "\(browser.appName)"
                if (count of windows) = 0 then return ""
                set w to front window
                set activeT to active tab of w
                set activeURL to URL of activeT
                set activeName to title of activeT
                set output to activeName & "|||" & activeURL
                repeat with t in tabs of w
                    set u to URL of t
                    set n to title of t
                    set output to output & "\n" & n & "|||" & u
                end repeat
                return output
            end tell
            """
        case .firefox:
            return nil
        }

        var error: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else { return nil }
        let descriptor = script.executeAndReturnError(&error)
        guard error == nil, let raw = descriptor.stringValue, !raw.isEmpty else {
            return nil
        }

        let lines = raw.components(separatedBy: .newlines)
        for line in lines {
            let parts = line.components(separatedBy: "|||")
            guard parts.count >= 2 else { continue }
            let title = parts[0]
            let url = parts[1]
            if TitleParser.isMediaURL(url), TitleParser.parse(tabTitle: title, url: url) != nil {
                return (title, url)
            }
        }

        return nil
    }

    private func queryFirefoxWindows(_ browser: SupportedBrowser) -> TrackInfo? {
        let scriptSource = """
        tell application "\(browser.appName)"
            set output to ""
            repeat with w in windows
                try
                    set n to name of w
                    if n is not "" then
                        set output to output & n & linefeed
                    end if
                end try
            end repeat
            return output
        end tell
        """

        var error: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else { return nil }
        let descriptor = script.executeAndReturnError(&error)
        guard error == nil, let raw = descriptor.stringValue, !raw.isEmpty else {
            return nil
        }

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let parsed = TitleParser.parse(windowTitle: trimmed) {
                return TrackInfo(
                    title: parsed.title,
                    artist: parsed.artist,
                    album: parsed.album,
                    source: .browser(browser.displayName),
                    isPlaying: true
                )
            }
        }
        return nil
    }
}
