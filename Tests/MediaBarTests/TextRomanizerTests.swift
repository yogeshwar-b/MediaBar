import MediaBarLib

@MainActor
func runTextRomanizerTests(_ suite: TestSuite) {
    // 1. English & accented Latin pass through untouched
    suite.expect(!TextRomanizer.needsRomanization("Bohemian Rhapsody — Queen"), "English needs no romanization")
    suite.expect(!TextRomanizer.needsRomanization("Café del Mar — José"), "Accented Latin needs no romanization")
    suite.expectEqual(
        TextRomanizer.romanize("Bohemian Rhapsody — Queen"),
        "Bohemian Rhapsody — Queen",
        "English returned unchanged"
    )

    // 2. Japanese Hiragana/Katakana + Kanji -> Romaji (preserving punctuation)
    suite.expect(TextRomanizer.containsJapaneseKana("夜に駆ける"), "detects Japanese kana")
    let ja = TextRomanizer.romanize("夜に駆ける — YOASOBI")
    suite.expect(!TextRomanizer.needsRomanization(ja), "Japanese converted to pure Latin")
    suite.expect(ja.lowercased().contains("yoru"), "Japanese uses Romaji, not Pinyin")
    suite.expect(ja.contains("—") && ja.contains("YOASOBI"), "preserves punctuation and ASCII artist")

    // 3. Kanji-only with preferJapanese: true -> Romaji vs false -> Pinyin
    let kanjiJa = TextRomanizer.romanize("東京", preferJapanese: true)
    let kanjiZh = TextRomanizer.romanize("東京", preferJapanese: false)
    suite.expect(!TextRomanizer.needsRomanization(kanjiJa), "Kanji Japanese output is Latin")
    suite.expect(!TextRomanizer.needsRomanization(kanjiZh), "Kanji Chinese output is Latin")
    suite.expect(kanjiJa.lowercased().contains("to") || kanjiJa.lowercased().contains("kyo"), "Japanese Kanji uses Romaji")

    // 4. Telugu & Hindi phonetic Indic romanization (ISO 15919 c->ch, ś/ṣ->sh)
    suite.expectEqual(TextRomanizer.romanize("చెలియ"), "cheliya", "Telugu cheliya uses ch not c")
    suite.expectEqual(TextRomanizer.romanize("ఇష్టం"), "ishtam", "Telugu ishtam uses sh not s")
    suite.expectEqual(
        TextRomanizer.romanize("Cover — చెలియ"),
        "Cover — cheliya",
        "Mixed English + Telugu preserves English Cover while romanizing cheliya"
    )
    suite.expectEqual(TextRomanizer.romanize("शांति"), "shanti", "Hindi shanti uses sh")

    // 5. Korean, Hindi, Telugu, Chinese, Russian -> clean ASCII Latin
    for (label, sample) in [
        ("Korean", "사랑해 너를 기억해"),
        ("Hindi", "तुम ही हो"),
        ("Telugu", "నాటు నాటు"),
        ("Chinese", "你好世界"),
        ("Russian", "Привет мир")
    ] {
        let out = TextRomanizer.romanize(sample)
        suite.expect(!out.isEmpty, "\(label) output is non-empty")
        suite.expect(!TextRomanizer.needsRomanization(out), "\(label) output is pure Latin")
    }
}
