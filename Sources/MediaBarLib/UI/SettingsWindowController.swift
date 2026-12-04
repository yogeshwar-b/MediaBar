import AppKit
import Foundation

/// Minimal, native macOS Settings window styled after System Settings (grouped card + NSSwitch rows).
/// Instantiated lazily on demand so it uses zero memory until opened.
@MainActor
public final class SettingsWindowController: NSWindowController {
    private let preferences: AppPreferences

    private let liveLyricsSwitch = NSSwitch()
    private let romanizeSwitch = NSSwitch()
    private let browserDetectionSwitch = NSSwitch()

    public init(preferences: AppPreferences) {
        self.preferences = preferences

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.title = "MediaBar Settings"
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = false
        window.center()

        super.init(window: window)
        buildUI()
        syncSwitchesFromPreferences()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showAndActivate() {
        syncSwitchesFromPreferences()
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Native AppKit Layout

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        // Grouped native card container (matches macOS System Settings grouped list look)
        let card = NSBox()
        card.boxType = .custom
        card.cornerRadius = 10
        card.borderWidth = 0.5
        card.borderColor = .separatorColor
        card.fillColor = .controlBackgroundColor
        card.contentViewMargins = NSSize(width: 0, height: 0)
        card.translatesAutoresizingMaskIntoConstraints = false

        liveLyricsSwitch.target = self
        liveLyricsSwitch.action = #selector(liveLyricsToggled)

        romanizeSwitch.target = self
        romanizeSwitch.action = #selector(romanizeToggled)

        browserDetectionSwitch.target = self
        browserDetectionSwitch.action = #selector(browserDetectionToggled)

        let stack = NSStackView(views: [
            makeSettingRow(
                title: "Live Synced Lyrics",
                subtitle: "Show time-synced lyrics in the menu bar when available.",
                toggle: liveLyricsSwitch
            ),
            makeDivider(),
            makeSettingRow(
                title: "Romanize Non-English",
                subtitle: "Transliterate non-Latin titles, artists, and lyrics locally.",
                toggle: romanizeSwitch
            ),
            makeDivider(),
            makeSettingRow(
                title: "Browser Detection",
                subtitle: "Detect media playing in Safari, Chrome, Firefox, and others.",
                toggle: browserDetectionSwitch
            )
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(stack)
        contentView.addSubview(card)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            card.widthAnchor.constraint(equalToConstant: 360)
        ])

        // Size window tightly to fit its native content
        contentView.layoutSubtreeIfNeeded()
        let fittingSize = contentView.fittingSize
        window?.setContentSize(fittingSize)
    }

    private func makeSettingRow(title: String, subtitle: String, toggle: NSSwitch) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor

        let subtitleLabel = NSTextField(labelWithString: subtitle)
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.preferredMaxLayoutWidth = 265

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        toggle.controlSize = .small
        toggle.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(textStack)
        container.addSubview(toggle)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 11),
            textStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -11),
            textStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -12),

            toggle.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            toggle.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            container.widthAnchor.constraint(equalToConstant: 360)
        ])

        return container
    }

    private func makeDivider() -> NSView {
        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(line)

        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: wrapper.topAnchor),
            line.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -14),
            wrapper.widthAnchor.constraint(equalToConstant: 360),
            wrapper.heightAnchor.constraint(equalToConstant: 1)
        ])

        return wrapper
    }

    private func syncSwitchesFromPreferences() {
        liveLyricsSwitch.state = preferences.isLyricsEnabled ? .on : .off
        romanizeSwitch.state = preferences.isRomanizeEnabled ? .on : .off
        browserDetectionSwitch.state = preferences.isBrowserDetectionEnabled ? .on : .off
    }

    // MARK: - Actions

    @objc private func liveLyricsToggled() {
        preferences.isLyricsEnabled = (liveLyricsSwitch.state == .on)
    }

    @objc private func romanizeToggled() {
        preferences.isRomanizeEnabled = (romanizeSwitch.state == .on)
    }

    @objc private func browserDetectionToggled() {
        preferences.isBrowserDetectionEnabled = (browserDetectionSwitch.state == .on)
    }
}
