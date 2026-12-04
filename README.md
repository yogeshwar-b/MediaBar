# MediaBar

A minimal, native macOS menu bar app (~300 KB Swift/AppKit, zero dependencies) that displays the currently playing song, artist, and live time-synced lyrics in macOS's native menu bar style.

## Features
- **Native macOS look:** Matches the exact OS menu bar font and size (`Song — **Artist**`) with smooth vertical glide & fade transitions. Click for full song, artist, album, and source details.
- **Near-zero overhead:** 100% event-driven for Apple Music & Spotify, with a CoreAudio silence gate (`0.0%` CPU when silent or idle) and sleep-aware browser detection (Safari, Chrome, Firefox, Arc, Brave, Edge, Vivaldi, Opera).
- **Live time-synced lyrics:** Fetches `.lrc` lyrics from [lrclib.net](https://lrclib.net) (free, no API key), ignores unsynced plain lyrics, and caches them locally in `~/Library/Caches/MediaBar/lyrics/` (1 GB cap, pruned once on launch).
- **Local romanization:** Transliterates non-English titles, artists, and lyrics offline using built-in macOS engines (Japanese Romaji, phonetic Indic for Telugu/Hindi/etc., Korean, Chinese, Cyrillic, and more), while keeping the original script in the dropdown menu.
- **Native Settings (`⌘,`):** Toggle **Live Synced Lyrics**, **Romanize Non-English**, and **Browser Detection** anytime.

## Build & Install

Requires macOS 14+ and Swift Command Line Tools:

```bash
./scripts/bundle.sh
open build/MediaBar.app
```

Drag `build/MediaBar.app` into `/Applications` to keep it permanently. Hold `⌘` and drag the menu bar text to the far left of your menu bar icons for the cleanest fit.

> **Browser tip:** Enable *Allow JavaScript from Apple Events* in Chrome (*View → Developer*) or Safari (*Develop*) for exact artist, album, and synced lyrics from browser tabs.

## License
MIT — see [LICENSE](LICENSE).
