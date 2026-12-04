import AppKit
import Foundation
import QuartzCore

/// Ultra-minimal native macOS menu bar controller.
/// Uses right-anchored labels styled with `NSFont.menuBarFont(ofSize: 0)` (regular for song,
/// bold for artist) so text blends seamlessly with macOS menu bar text and transitions with
/// zero horizontal jitter or clipping.
@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let titleItem = NSMenuItem(title: "Nothing Playing", action: nil, keyEquivalent: "")
    private let artistItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let albumItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let sourceItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    private var label: NSTextField!
    private var labelCenterYConstraint: NSLayoutConstraint!

    private var hasRenderedInitialState = false
    private var lastDisplayedKey: String = ""
    private var currentWidth: CGFloat = 0
    private var transitionToken: UInt64 = 0
    private var pendingAttributedTitle: NSAttributedString?

    private var lastTrack: TrackInfo?
    private var lastLyricLine: String?
    private var lastPreferJapanese = false

    public var isRomanizeEnabled: Bool {
        didSet {
            guard isRomanizeEnabled != oldValue else { return }
            update(track: lastTrack, lyricLine: lastLyricLine, preferJapanese: lastPreferJapanese)
        }
    }

    private static let idleSymbol = "♪"
    private static let maxMenuBarLength = 60
    private static let horizontalPadding: CGFloat = 8
    private static let glideOffset: CGFloat = 4.0

    private let regularMenuFont: NSFont
    private let boldMenuFont: NSFont

    public init(
        romanizeEnabled: Bool,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = "MediaBarStatusItem"
        self.isRomanizeEnabled = romanizeEnabled
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit

        let baseFont = NSFont.menuBarFont(ofSize: 0)
        self.regularMenuFont = baseFont
        self.boldMenuFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)

        super.init()

        configureStatusButton()
        configureMenu()
        update(track: nil, lyricLine: nil, preferJapanese: false)
    }

    public func update(track: TrackInfo?, lyricLine: String? = nil, preferJapanese: Bool = false) {
        lastTrack = track
        lastLyricLine = lyricLine
        lastPreferJapanese = preferJapanese

        guard let button = statusItem.button else { return }

        let nextAttributedTitle: NSAttributedString
        let nextKey: String
        let nextToolTip: String

        if let track, track.isPlaying, !track.title.isEmpty {
            if let lyricLine, !lyricLine.isEmpty {
                let displayLyric = isRomanizeEnabled
                    ? TextRomanizer.romanize(lyricLine, preferJapanese: preferJapanese)
                    : lyricLine
                let truncatedLyric = Self.truncate(displayLyric, to: Self.maxMenuBarLength)
                nextAttributedTitle = makeLyricAttributedTitle(truncatedLyric)
                nextKey = "lyric|\(truncatedLyric)"
            } else {
                let displayTrack: TrackInfo
                if isRomanizeEnabled {
                    displayTrack = TrackInfo(
                        title: TextRomanizer.romanize(track.title, preferJapanese: preferJapanese),
                        artist: TextRomanizer.romanize(track.artist, preferJapanese: preferJapanese),
                        album: track.album,
                        source: track.source,
                        isPlaying: track.isPlaying
                    )
                } else {
                    displayTrack = track
                }

                let components = displayTrack.menuBarComponents(maxLength: Self.maxMenuBarLength)
                if components.title.isEmpty {
                    nextAttributedTitle = makeIdleAttributedTitle()
                    nextKey = Self.idleSymbol
                } else {
                    nextAttributedTitle = makeTrackAttributedTitle(
                        title: components.title,
                        artist: components.artist
                    )
                    nextKey = "track|\(components.title)|\(components.artist)"
                }
            }
            nextToolTip = track.fullText

            // Dropdown menu always preserves original script for reference
            titleItem.title = track.title
            titleItem.isHidden = false

            if !track.artist.isEmpty {
                artistItem.title = "Artist: \(track.artist)"
                artistItem.isHidden = false
            } else {
                artistItem.isHidden = true
            }

            if !track.album.isEmpty {
                albumItem.title = "Album: \(track.album)"
                albumItem.isHidden = false
            } else {
                albumItem.isHidden = true
            }

            sourceItem.title = "Source: \(track.source.displayName)"
            sourceItem.isHidden = false
        } else {
            nextAttributedTitle = makeIdleAttributedTitle()
            nextKey = Self.idleSymbol
            nextToolTip = "MediaBar — Nothing Playing"

            titleItem.title = "Nothing Playing"
            titleItem.isHidden = false
            artistItem.isHidden = true
            albumItem.isHidden = true
            sourceItem.isHidden = true
        }

        button.toolTip = nextToolTip
        transitionStatusTitle(to: nextAttributedTitle, key: nextKey)
    }

    // MARK: - Attributed Title Builders

    private func makeIdleAttributedTitle() -> NSAttributedString {
        NSAttributedString(
            string: Self.idleSymbol,
            attributes: [.font: regularMenuFont]
        )
    }

    private func makeLyricAttributedTitle(_ line: String) -> NSAttributedString {
        NSAttributedString(
            string: line,
            attributes: [.font: regularMenuFont]
        )
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard limit > 1, text.count > limit else { return text }
        let endIndex = text.index(text.startIndex, offsetBy: limit - 1)
        return String(text[..<endIndex]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private func makeTrackAttributedTitle(title: String, artist: String) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: title,
            attributes: [.font: regularMenuFont]
        )
        if !artist.isEmpty {
            result.append(NSAttributedString(
                string: " — ",
                attributes: [.font: regularMenuFont]
            ))
            result.append(NSAttributedString(
                string: artist,
                attributes: [.font: boldMenuFont]
            ))
        }
        return result
    }

    // MARK: - Zero-Jitter Right-Anchored Transition

    private func measureWidth(for attributedTitle: NSAttributedString) -> CGFloat {
        let textWidth = ceil(attributedTitle.size().width)
        return max(22, textWidth + Self.horizontalPadding * 2)
    }

    private func transitionStatusTitle(to nextTitle: NSAttributedString, key: String) {
        let newWidth = measureWidth(for: nextTitle)

        if !hasRenderedInitialState {
            hasRenderedInitialState = true
            lastDisplayedKey = key
            currentWidth = newWidth
            statusItem.length = newWidth
            label.attributedStringValue = nextTitle
            label.alphaValue = 1.0
            labelCenterYConstraint.constant = 0
            return
        }

        guard lastDisplayedKey != key else { return }
        lastDisplayedKey = key

        // Respect macOS Reduce Motion accessibility preference
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            transitionToken &+= 1
            currentWidth = newWidth
            statusItem.length = newWidth
            label.attributedStringValue = nextTitle
            label.alphaValue = 1.0
            labelCenterYConstraint.constant = 0
            return
        }

        transitionToken &+= 1
        let token = transitionToken
        pendingAttributedTitle = nextTitle

        // Phase 1 (Exit): Glide current text upward and fade out while keeping width fixed
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true

            label.animator().alphaValue = 0.0
            labelCenterYConstraint.animator().constant = -Self.glideOffset
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionToken == token, let next = self.pendingAttributedTitle else { return }
                self.pendingAttributedTitle = nil

                // Swap text & resize status item while completely transparent (zero horizontal jump)
                self.currentWidth = newWidth
                self.statusItem.length = newWidth
                self.label.attributedStringValue = next
                self.labelCenterYConstraint.constant = Self.glideOffset
                self.statusItem.button?.layoutSubtreeIfNeeded()

                // Phase 2 (Entry): Glide new text up from below into place and fade in
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.24
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    context.allowsImplicitAnimation = true

                    self.label.animator().alphaValue = 1.0
                    self.labelCenterYConstraint.animator().constant = 0
                }
            }
        })
    }

    // MARK: - Setup

    private func makeLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .right
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.isBezeled = false
        label.isBordered = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.textColor = .labelColor
        label.font = regularMenuFont
        label.wantsLayer = true
        return label
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.image = nil
        button.wantsLayer = true

        let textLabel = makeLabel()
        button.addSubview(textLabel)

        let centerY = textLabel.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: 0)
        NSLayoutConstraint.activate([
            textLabel.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Self.horizontalPadding),
            centerY
        ])

        self.label = textLabel
        self.labelCenterYConstraint = centerY
    }

    private func configureMenu() {
        for item in [titleItem, artistItem, albumItem, sourceItem] {
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: "Quit MediaBar",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func quitApp() {
        onQuit()
    }
}
