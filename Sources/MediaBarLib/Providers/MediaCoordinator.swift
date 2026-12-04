import AppKit
import Foundation

/// Pure priority & deduplication resolver, separated from system APIs for deterministic unit testing.
public struct MediaStateResolver: Sendable {
    public private(set) var nativeTrack: TrackInfo?
    public private(set) var browserTrack: TrackInfo?
    public private(set) var isAudioRunning: Bool = false
    public private(set) var isBrowserDetectionEnabled: Bool = true
    public private(set) var isSystemAsleep: Bool = false

    public init() {}

    public mutating func updateNative(_ track: TrackInfo?) {
        if let track, track.isPlaying, !track.title.isEmpty {
            nativeTrack = track
        } else {
            nativeTrack = nil
        }
    }

    public mutating func updateBrowser(_ track: TrackInfo?) {
        if let track, track.isPlaying, !track.title.isEmpty {
            browserTrack = track
        } else {
            browserTrack = nil
        }
    }

    public mutating func updateAudioRunning(_ running: Bool) {
        isAudioRunning = running
        if !running {
            browserTrack = nil
        }
    }

    public mutating func updateBrowserDetectionEnabled(_ enabled: Bool) {
        isBrowserDetectionEnabled = enabled
        if !enabled {
            browserTrack = nil
        }
    }

    public mutating func updateSystemAsleep(_ asleep: Bool) {
        isSystemAsleep = asleep
    }

    /// Whether the browser poller should actively run right now.
    public var shouldPollBrowsers: Bool {
        isBrowserDetectionEnabled
            && !isSystemAsleep
            && isAudioRunning
            && nativeTrack == nil
    }

    /// Resolves the highest-priority currently playing track (Native > Browser > nil).
    public var activeTrack: TrackInfo? {
        if let nativeTrack, nativeTrack.isPlaying {
            return nativeTrack
        }
        if isBrowserDetectionEnabled, isAudioRunning, let browserTrack, browserTrack.isPlaying {
            return browserTrack
        }
        return nil
    }
}

/// Coordinates native notifications, CoreAudio silence gating, sleep/wake events,
/// adaptive browser polling, and zero-polling one-shot time-synced lyric scheduling,
/// emitting UI updates strictly when visible state changes.
@MainActor
public final class MediaCoordinator {
    private let audioMonitor: AudioActivityMonitor
    private let nativeProvider: NativeMediaProvider
    private let browserProvider: BrowserAppleScriptProvider
    private let lyricsService: LyricsService

    private var resolver = MediaStateResolver()
    private var lastEmittedTrack: TrackInfo?
    private var lastEmittedLyric: String?
    private var isPollingBrowsers = false
    private var sleepObservers: [NSObjectProtocol] = []
    private var pendingIdleWorkItem: DispatchWorkItem?

    // Time-synced lyrics state (strictly one-shot scheduled wakeup, zero continuous polling)
    private var lyricsTask: Task<Void, Never>?
    private var nextLyricWorkItem: DispatchWorkItem?
    private var syncedLyricsTrackKey: String?
    private var syncedLyrics: [LyricLine] = []
    private var isCurrentSongJapanese = false
    private var positionAnchor: (position: TimeInterval, capturedAt: Date)?

    private static let idleGraceDelay: TimeInterval = 2.0
    private static let driftReanchorThreshold: TimeInterval = 0.75

    /// Called when the visible track or active lyric line changes: `(track, activeLyricLine, preferJapaneseRomanization)`.
    public var onDisplayChanged: ((TrackInfo?, String?, Bool) -> Void)?

    public var isBrowserDetectionEnabled: Bool {
        get { resolver.isBrowserDetectionEnabled }
        set {
            resolver.updateBrowserDetectionEnabled(newValue)
            reconcile()
        }
    }

    public var isLyricsEnabled: Bool = true {
        didSet {
            guard isLyricsEnabled != oldValue else { return }
            if !isLyricsEnabled {
                clearLyricsState()
                emitDisplay(track: lastEmittedTrack, lyric: nil)
            } else if let track = lastEmittedTrack {
                beginLyricsForTrack(track)
            }
        }
    }

    public var currentTrack: TrackInfo? {
        resolver.activeTrack
    }

    public init(
        audioMonitor: AudioActivityMonitor = AudioActivityMonitor(),
        nativeProvider: NativeMediaProvider = NativeMediaProvider(),
        browserProvider: BrowserAppleScriptProvider = BrowserAppleScriptProvider(),
        lyricsService: LyricsService = LyricsService()
    ) {
        self.audioMonitor = audioMonitor
        self.nativeProvider = nativeProvider
        self.browserProvider = browserProvider
        self.lyricsService = lyricsService
    }

    public func start() {
        registerPowerObservers()

        let service = lyricsService
        Task.detached(priority: .background) {
            await service.pruneDiskCacheIfNeeded()
        }

        nativeProvider.start { [weak self] track in
            self?.resolver.updateNative(track)
            self?.reconcile()
        }

        audioMonitor.start { [weak self] isRunning in
            Task { @MainActor [weak self] in
                self?.resolver.updateAudioRunning(isRunning)
                self?.reconcile()
            }
        }
    }

    public func stop() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in sleepObservers {
            wsCenter.removeObserver(observer)
        }
        sleepObservers.removeAll()

        browserProvider.stopPolling()
        isPollingBrowsers = false
        pendingIdleWorkItem?.cancel()
        pendingIdleWorkItem = nil
        clearLyricsState()
        nativeProvider.stop()
        audioMonitor.stop()
    }

    // MARK: - Internal State Reconciliation

    private func reconcile() {
        let shouldPoll = resolver.shouldPollBrowsers
        if shouldPoll && !isPollingBrowsers {
            isPollingBrowsers = true
            browserProvider.startPolling { [weak self] track in
                Task { @MainActor [weak self] in
                    self?.resolver.updateBrowser(track)
                    self?.emitIfChanged()
                }
            }
        } else if !shouldPoll && isPollingBrowsers {
            isPollingBrowsers = false
            browserProvider.stopPolling()
        }

        emitIfChanged()
    }

    private func emitIfChanged() {
        let next = resolver.activeTrack

        // If a playing track is present, cancel any pending idle transition.
        if let next {
            pendingIdleWorkItem?.cancel()
            pendingIdleWorkItem = nil

            let isSameTrack = next.contentEqual(to: lastEmittedTrack)
            if !isSameTrack {
                lastEmittedTrack = next
                clearLyricsState()
                isCurrentSongJapanese = TextRomanizer.containsJapaneseKana(next.title)
                    || TextRomanizer.containsJapaneseKana(next.artist)
                    || TextRomanizer.containsJapaneseKana(next.album)
                if let pos = next.playbackPosition {
                    positionAnchor = (pos, next.updatedAt)
                }
                emitDisplay(track: next, lyric: nil)
                if isLyricsEnabled {
                    beginLyricsForTrack(next)
                }
            } else if let reportedPos = next.playbackPosition {
                // Same track, updated playback position: re-anchor if first anchor or seek drift detected
                updatePositionAnchor(reportedPos, capturedAt: next.updatedAt)
            }
            return
        }

        // Transitioning to idle (`nil`): if already idle, nothing to do.
        guard lastEmittedTrack != nil else { return }
        guard pendingIdleWorkItem == nil else { return }

        // Brief grace period avoids flashing the idle symbol during track skips / buffering.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingIdleWorkItem = nil
            guard self.resolver.activeTrack == nil, self.lastEmittedTrack != nil else { return }
            self.lastEmittedTrack = nil
            self.clearLyricsState()
            self.emitDisplay(track: nil, lyric: nil)
        }
        pendingIdleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleGraceDelay, execute: work)
    }

    private func emitDisplay(track: TrackInfo?, lyric: String?) {
        let normalizedLyric = (lyric?.isEmpty == false) ? lyric : nil
        lastEmittedLyric = normalizedLyric
        onDisplayChanged?(track, normalizedLyric, isCurrentSongJapanese)
    }

    // MARK: - One-Shot Time-Synced Lyrics Scheduling

    private func beginLyricsForTrack(_ track: TrackInfo) {
        guard isLyricsEnabled, !track.title.isEmpty, !track.artist.isEmpty else { return }
        let trackKey = track.trackKey
        syncedLyricsTrackKey = trackKey

        lyricsTask?.cancel()
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            let lines = await self.lyricsService.fetchSyncedLyrics(for: track)
            guard !Task.isCancelled else { return }
            guard self.isLyricsEnabled,
                  self.syncedLyricsTrackKey == trackKey,
                  let lines, !lines.isEmpty else {
                return
            }

            if !self.isCurrentSongJapanese {
                self.isCurrentSongJapanese = lines.contains { TextRomanizer.containsJapaneseKana($0.text) }
            }
            self.syncedLyrics = lines
            self.syncLyricDisplayAndScheduleNext()
        }
    }

    private func updatePositionAnchor(_ reportedPos: TimeInterval, capturedAt: Date) {
        if let anchor = positionAnchor {
            let estimated = anchor.position + capturedAt.timeIntervalSince(anchor.capturedAt)
            if abs(reportedPos - estimated) < Self.driftReanchorThreshold {
                return
            }
        }
        positionAnchor = (reportedPos, capturedAt)
        if isLyricsEnabled && !syncedLyrics.isEmpty {
            syncLyricDisplayAndScheduleNext()
        }
    }

    private func syncLyricDisplayAndScheduleNext() {
        nextLyricWorkItem?.cancel()
        nextLyricWorkItem = nil

        guard isLyricsEnabled,
              let track = lastEmittedTrack,
              let anchor = positionAnchor,
              !syncedLyrics.isEmpty else {
            return
        }

        let now = Date()
        let currentPos = anchor.position + now.timeIntervalSince(anchor.capturedAt)

        let activeIdx = LRCParser.activeLineIndex(in: syncedLyrics, at: currentPos)
        let activeText: String?
        if let idx = activeIdx, !syncedLyrics[idx].text.isEmpty {
            activeText = syncedLyrics[idx].text
        } else {
            // Before first lyric line (intro) or instrumental break: fall back to Song — Artist
            activeText = nil
        }

        if activeText != lastEmittedLyric {
            emitDisplay(track: track, lyric: activeText)
        }

        // Schedule a single one-shot wakeup for the exact timestamp of the next lyric line
        let nextIdx = (activeIdx ?? -1) + 1
        guard nextIdx < syncedLyrics.count else { return }

        let delay = max(0.05, syncedLyrics[nextIdx].timestamp - currentPos)
        let work = DispatchWorkItem { [weak self] in
            self?.syncLyricDisplayAndScheduleNext()
        }
        nextLyricWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func clearLyricsState() {
        lyricsTask?.cancel()
        lyricsTask = nil
        nextLyricWorkItem?.cancel()
        nextLyricWorkItem = nil
        syncedLyricsTrackKey = nil
        syncedLyrics.removeAll()
        isCurrentSongJapanese = false
        positionAnchor = nil
        lastEmittedLyric = nil
    }

    private func registerPowerObservers() {
        let center = NSWorkspace.shared.notificationCenter

        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification
        ]

        for name in sleepNames {
            let obs = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.resolver.updateSystemAsleep(true)
                    self?.reconcile()
                }
            }
            sleepObservers.append(obs)
        }

        for name in wakeNames {
            let obs = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.resolver.updateSystemAsleep(false)
                    self?.reconcile()
                }
            }
            sleepObservers.append(obs)
        }
    }
}
