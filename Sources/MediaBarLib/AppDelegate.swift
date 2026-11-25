import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let browserDetectionDefaultsKey = "MediaBar.browserDetectionEnabled"

    private let coordinator = MediaCoordinator()
    private var menuBarController: MenuBarController?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy: no Dock icon, no Cmd-Tab switcher entry.
        NSApp.setActivationPolicy(.accessory)

        let defaults = UserDefaults.standard
        let browserEnabled: Bool
        if defaults.object(forKey: Self.browserDetectionDefaultsKey) == nil {
            browserEnabled = true
        } else {
            browserEnabled = defaults.bool(forKey: Self.browserDetectionDefaultsKey)
        }

        coordinator.isBrowserDetectionEnabled = browserEnabled

        let controller = MenuBarController(
            browserDetectionEnabled: browserEnabled,
            onToggleBrowserDetection: { [weak self] enabled in
                UserDefaults.standard.set(enabled, forKey: Self.browserDetectionDefaultsKey)
                self?.coordinator.isBrowserDetectionEnabled = enabled
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        self.menuBarController = controller

        coordinator.onTrackChanged = { [weak controller] track in
            controller?.update(track: track)
        }
        coordinator.start()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}
