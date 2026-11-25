import AppKit
import MediaBarLib

@MainActor
func runMediaBar() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

runMediaBar()
