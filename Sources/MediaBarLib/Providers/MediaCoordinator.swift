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
/// and adaptive browser polling, emitting UI updates strictly when visible state changes.
@MainActor
public final class MediaCoordinator {
    private let audioMonitor: AudioActivityMonitor
    private let nativeProvider: NativeMediaProvider
    private let browserProvider: BrowserAppleScriptProvider

    private var resolver = MediaStateResolver()
    private var lastEmittedTrack: TrackInfo?
    private var isPollingBrowsers = false
    private var sleepObservers: [NSObjectProtocol] = []
    private var pendingIdleWorkItem: DispatchWorkItem?

    private static let idleGraceDelay: TimeInterval = 2.0

    public var onTrackChanged: ((TrackInfo?) -> Void)?

    public var isBrowserDetectionEnabled: Bool {
        get { resolver.isBrowserDetectionEnabled }
        set {
            resolver.updateBrowserDetectionEnabled(newValue)
            reconcile()
        }
    }

    public var currentTrack: TrackInfo? {
        resolver.activeTrack
    }

    public init(
        audioMonitor: AudioActivityMonitor = AudioActivityMonitor(),
        nativeProvider: NativeMediaProvider = NativeMediaProvider(),
        browserProvider: BrowserAppleScriptProvider = BrowserAppleScriptProvider()
    ) {
        self.audioMonitor = audioMonitor
        self.nativeProvider = nativeProvider
        self.browserProvider = browserProvider
    }

    public func start() {
        registerPowerObservers()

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

        // If a playing track is present, cancel any pending idle transition and emit immediately.
        if let next {
            pendingIdleWorkItem?.cancel()
            pendingIdleWorkItem = nil

            guard !next.contentEqual(to: lastEmittedTrack) else { return }
            lastEmittedTrack = next
            onTrackChanged?(next)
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
            self.onTrackChanged?(nil)
        }
        pendingIdleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleGraceDelay, execute: work)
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
