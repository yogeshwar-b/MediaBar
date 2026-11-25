import CoreAudio
import Foundation

/// Event-driven, zero-CPU CoreAudio monitor that reports whether any audio
/// is currently playing on the Mac's default output device.
/// Acts as a silence gate so MediaBar never polls browsers while the Mac is silent.
public final class AudioActivityMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.mediabar.audio-monitor", qos: .utility)
    private var currentDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var isStarted = false
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var runningListener: AudioObjectPropertyListenerBlock?

    private var onChange: (@Sendable (Bool) -> Void)?
    private var lastIsRunning: Bool?

    public init() {}

    deinit {
        stop()
    }

    public func start(onChange: @escaping @Sendable (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, !self.isStarted else { return }
            self.isStarted = true
            self.onChange = onChange

            self.registerDefaultOutputDeviceListener()
            self.bindToCurrentDefaultOutputDevice()
        }
    }

    public func stop() {
        queue.sync {
            guard isStarted else { return }
            isStarted = false
            unregisterRunningListener()
            unregisterDefaultOutputDeviceListener()
            onChange = nil
        }
    }

    /// Synchronously queries whether the default output device is currently running.
    public static func queryIsAudioRunning() -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        return isDeviceRunningSomewhere(deviceID)
    }

    // MARK: - CoreAudio Helpers

    private func registerDefaultOutputDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.bindToCurrentDefaultOutputDevice()
        }
        defaultDeviceListener = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
    }

    private func unregisterDefaultOutputDeviceListener() {
        guard let block = defaultDeviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
        defaultDeviceListener = nil
    }

    private func bindToCurrentDefaultOutputDevice() {
        unregisterRunningListener()

        guard let deviceID = Self.defaultOutputDeviceID() else {
            currentDeviceID = kAudioObjectUnknown
            emitIfChanged(false)
            return
        }

        currentDeviceID = deviceID

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let running = Self.isDeviceRunningSomewhere(self.currentDeviceID)
            self.emitIfChanged(running)
        }
        runningListener = block

        AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, block)
        emitIfChanged(Self.isDeviceRunningSomewhere(deviceID))
    }

    private func unregisterRunningListener() {
        guard currentDeviceID != kAudioObjectUnknown, let block = runningListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(currentDeviceID, &address, queue, block)
        runningListener = nil
    }

    private func emitIfChanged(_ isRunning: Bool) {
        guard lastIsRunning != isRunning else { return }
        lastIsRunning = isRunning
        onChange?(isRunning)
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private static func isDeviceRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        var isRunning: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            &size,
            &isRunning
        )
        return status == noErr && isRunning != 0
    }
}
