import Foundation

@MainActor
public final class AppPreferences {
    private enum Keys {
        static let browserDetection = "MediaBar.browserDetectionEnabled"
        static let liveLyrics = "MediaBar.lyricsEnabled"
        static let romanizeNonEnglish = "MediaBar.romanizeNonEnglish"
    }

    private let defaults: UserDefaults

    public var isBrowserDetectionEnabled: Bool {
        didSet {
            defaults.set(isBrowserDetectionEnabled, forKey: Keys.browserDetection)
            onChange?()
        }
    }

    public var isLyricsEnabled: Bool {
        didSet {
            defaults.set(isLyricsEnabled, forKey: Keys.liveLyrics)
            onChange?()
        }
    }

    public var isRomanizeEnabled: Bool {
        didSet {
            defaults.set(isRomanizeEnabled, forKey: Keys.romanizeNonEnglish)
            onChange?()
        }
    }

    public var onChange: (() -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isBrowserDetectionEnabled = defaults.object(forKey: Keys.browserDetection) == nil
            ? true
            : defaults.bool(forKey: Keys.browserDetection)
        self.isLyricsEnabled = defaults.object(forKey: Keys.liveLyrics) == nil
            ? true
            : defaults.bool(forKey: Keys.liveLyrics)
        self.isRomanizeEnabled = defaults.object(forKey: Keys.romanizeNonEnglish) == nil
            ? true
            : defaults.bool(forKey: Keys.romanizeNonEnglish)
    }
}
