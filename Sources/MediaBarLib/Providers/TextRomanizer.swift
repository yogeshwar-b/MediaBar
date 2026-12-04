import Foundation

/// 100% local, zero-dependency transliteration utility using macOS's built-in
/// Japanese `CFStringTokenizer` (Romaji) and ICU `StringTransform` (all other scripts).
/// English and already-Latin text are skipped immediately with zero allocations.
public enum TextRomanizer {
    /// Returns `true` if `text` contains any letter outside the Latin script (e.g. CJK, Hangul,
    /// Devanagari, Telugu, Tamil, Cyrillic, Arabic, Greek, Thai, etc.).
    public static func needsRomanization(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            // Fast path for ASCII
            if scalar.value < 0x0080 { continue }
            // Ignore non-letters (punctuation, symbols, emojis, whitespace, combining marks)
            guard CharacterSet.letters.contains(scalar) else { continue }
            // Latin-1 Supplement, Latin Extended-A/B, Latin Extended Additional
            if (0x00C0...0x024F).contains(scalar.value)
                || (0x1E00...0x1EFF).contains(scalar.value) {
                continue
            }
            return true
        }
        return false
    }

    /// Returns `true` if `text` contains Japanese Hiragana or Katakana characters.
    public static func containsJapaneseKana(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v)       // Hiragana
                || (0x30A0...0x30FF).contains(v)   // Katakana
                || (0xFF65...0xFF9F).contains(v) { // Halfwidth Katakana
                return true
            }
        }
        return false
    }

    /// Returns `true` if `text` contains Indic script characters (Devanagari, Bengali,
    /// Gurmukhi, Gujarati, Odia, Tamil, Telugu, Kannada, Malayalam).
    public static func containsIndicScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { isIndicScalar($0) }
    }

    private static func isIndicScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x0900...0x0D7F).contains(scalar.value)
    }

    /// Transliterates non-Latin text into clean ASCII Latin characters locally.
    /// - Parameters:
    ///   - text: Input string (song title, artist, or lyric line).
    ///   - preferJapanese: Set `true` when song context is known to be Japanese so Kanji-only
    ///     lines render as Japanese Romaji instead of Chinese Pinyin.
    public static func romanize(_ text: String, preferJapanese: Bool = false) -> String {
        guard !text.isEmpty, needsRomanization(text) else { return text }

        let result: String
        if preferJapanese || containsJapaneseKana(text) {
            result = romanizeJapanese(text)
        } else if containsIndicScript(text) {
            result = romanizeIndicMixed(text)
        } else {
            result = romanizeWithICU(text)
        }

        let collapsed = collapseWhitespace(result)
        return collapsed.isEmpty ? text : collapsed
    }

    // MARK: - Engines

    private static func romanizeJapanese(_ text: String) -> String {
        let cfText = text as CFString
        let utf16Length = text.utf16.count
        let locale = Locale(identifier: "ja") as CFLocale
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            CFRangeMake(0, utf16Length),
            kCFStringTokenizerUnitWord,
            locale
        )

        var output = ""
        var cursorUTF16 = 0
        var lastTokenWasTransliterated = false

        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let tokenStart = tokenRange.location
            let tokenEnd = tokenRange.location + tokenRange.length

            // Preserve any intervening punctuation / spaces between tokens
            if tokenStart > cursorUTF16,
               let gapRange = Range(NSRange(location: cursorUTF16, length: tokenStart - cursorUTF16), in: text) {
                let gap = String(text[gapRange])
                output.append(gap)
                lastTokenWasTransliterated = false
            }

            let originalToken: String
            if let r = Range(NSRange(location: tokenStart, length: tokenRange.length), in: text) {
                originalToken = String(text[r])
            } else {
                originalToken = ""
            }

            if needsRomanization(originalToken),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                   tokenizer,
                   kCFStringTokenizerAttributeLatinTranscription
               ) as? String,
               !latin.isEmpty {
                let cleanLatin = stripDiacritics(latin)
                if lastTokenWasTransliterated && !output.hasSuffix(" ") {
                    output.append(" ")
                }
                output.append(cleanLatin)
                lastTokenWasTransliterated = true
            } else {
                if lastTokenWasTransliterated && !output.hasSuffix(" ") && !originalToken.hasPrefix(" ") {
                    output.append(" ")
                }
                output.append(originalToken)
                lastTokenWasTransliterated = false
            }

            cursorUTF16 = tokenEnd
        }

        // Append any trailing punctuation/characters after the last token
        if cursorUTF16 < utf16Length,
           let tailRange = Range(NSRange(location: cursorUTF16, length: utf16Length - cursorUTF16), in: text) {
            output.append(String(text[tailRange]))
        }

        // If any non-Latin script characters remain (e.g. mixed Japanese + Korean), pass through ICU
        if needsRomanization(output) {
            return romanizeWithICU(output)
        }
        return output
    }

    private static func romanizeIndicMixed(_ text: String) -> String {
        // Transform contiguous Indic script spans separately so English words (e.g. "Cover")
        // are never altered by the Indic ISO-15919 -> phonetic mapping (`c` -> `ch`).
        var output = ""
        output.reserveCapacity(text.count)

        var currentIndic = ""
        var currentOther = ""

        func flushIndic() {
            guard !currentIndic.isEmpty else { return }
            output.append(romanizeIndicSpan(currentIndic))
            currentIndic.removeAll(keepingCapacity: true)
        }

        func flushOther() {
            guard !currentOther.isEmpty else { return }
            if needsRomanization(currentOther) {
                output.append(romanizeWithICU(currentOther))
            } else {
                output.append(currentOther)
            }
            currentOther.removeAll(keepingCapacity: true)
        }

        for ch in text {
            let isIndicChar = ch.unicodeScalars.contains { isIndicScalar($0) }
            if isIndicChar {
                flushOther()
                currentIndic.append(ch)
            } else {
                flushIndic()
                currentOther.append(ch)
            }
        }
        flushIndic()
        flushOther()

        return output
    }

    private static func romanizeIndicSpan(_ span: String) -> String {
        // ICU Any-Latin produces ISO 15919 (e.g. చెలియ -> celiya, ఇష్టం -> iṣṭaṁ).
        // Map ISO 15919 consonants to natural English phonetics BEFORE stripping diacritics.
        let iso = (span.applyingTransform(.toLatin, reverse: false) ?? span)
            .precomposedStringWithCanonicalMapping

        var mapped = ""
        mapped.reserveCapacity(iso.count + 4)

        let chars = Array(iso)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            switch ch {
            case "c":
                // `ch` in ISO 15919 is aspirated `ఛ`/`छ`; standalone `c` is `చ`/`च` ("ch")
                if i + 1 < chars.count, chars[i + 1] == "h" {
                    mapped.append("chh")
                    i += 2
                    continue
                }
                mapped.append("ch")
            case "C":
                if i + 1 < chars.count, (chars[i + 1] == "h" || chars[i + 1] == "H") {
                    mapped.append("Chh")
                    i += 2
                    continue
                }
                mapped.append("Ch")
            case "ś", "ṣ":
                mapped.append("sh")
            case "Ś", "Ṣ":
                mapped.append("Sh")
            case "ñ":
                mapped.append("ny")
            case "Ñ":
                mapped.append("Ny")
            default:
                // Vocalic R (`r̥` = 'r' + combining ring below U+0325)
                if (ch == "r" || ch == "R"),
                   ch.unicodeScalars.contains(where: { $0.value == 0x0325 }) {
                    mapped.append(ch == "R" ? "Ri" : "ri")
                } else {
                    mapped.append(ch)
                }
            }
            i += 1
        }

        return stripDiacritics(mapped)
    }

    private static func romanizeWithICU(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        return stripDiacritics(latin)
    }

    private static func stripDiacritics(_ text: String) -> String {
        text.applyingTransform(.stripDiacritics, reverse: false) ?? text
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var previousWasSpace = false

        for ch in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch.isWhitespace {
                if !previousWasSpace {
                    result.append(" ")
                    previousWasSpace = true
                }
            } else {
                result.append(ch)
                previousWasSpace = false
            }
        }
        return result
    }
}
