import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = AppPreferences()
    private let coordinator = MediaCoordinator()
    private var menuBarController: MenuBarController?
    private var settingsWindowController: SettingsWindowController?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy: no Dock icon, no Cmd-Tab switcher entry.
        NSApp.setActivationPolicy(.accessory)

        coordinator.isBrowserDetectionEnabled = preferences.isBrowserDetectionEnabled
        coordinator.isLyricsEnabled = preferences.isLyricsEnabled

        let controller = MenuBarController(
            romanizeEnabled: preferences.isRomanizeEnabled,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        self.menuBarController = controller

        preferences.onChange = { [weak self] in
            guard let self else { return }
            self.coordinator.isBrowserDetectionEnabled = self.preferences.isBrowserDetectionEnabled
            self.coordinator.isLyricsEnabled = self.preferences.isLyricsEnabled
            self.menuBarController?.isRomanizeEnabled = self.preferences.isRomanizeEnabled
        }

        coordinator.onDisplayChanged = { [weak controller] track, lyricLine, preferJapanese in
            controller?.update(track: track, lyricLine: lyricLine, preferJapanese: preferJapanese)
        }
        coordinator.start()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    private func openSettingsWindow() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(preferences: preferences)
        }
        settingsWindowController?.showAndActivate()
    }
}
