//
//  WordDiff.swift
//  Grammatix
//
//  Token-level diff between the original selection and the correction, so the
//  floating card can show where the mistakes are: removed words struck through
//  in red, the corrected words in green (Antidote-style).
//

import SwiftUI

enum DiffToken: Equatable {
    case same(String)
    case removed(String)
    case added(String)
}

enum WordDiff {

    /// True for scripts that don't separate words with spaces (CJK, kana, Hangul,
    /// Thai). For these, every character is its own token (character-level diff).
    static func isCharacterToken(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { s in
            (0x3040...0x30FF).contains(s.value) ||  // Hiragana + Katakana
            (0x3400...0x9FFF).contains(s.value) ||  // CJK (incl. Ext A) — Chinese/Japanese kanji
            (0xF900...0xFAFF).contains(s.value) ||  // CJK compatibility
            (0x0E00...0x0E7F).contains(s.value) ||  // Thai
            (0xAC00...0xD7AF).contains(s.value)     // Hangul syllables
        }
    }

    /// Whether the text uses a space-less script (so the UI should treat it as a
    /// phrase rather than splitting on spaces).
    static func hasSpacelessScript(_ s: String) -> Bool {
        s.contains { isCharacterToken($0) }
    }

    /// Boundary punctuation that attaches to a word's edge (comma, period, …). Kept
    /// as its OWN token so the diff highlights just the punctuation, not the whole
    /// word. Apostrophes and hyphens are excluded — they join words ("j'avais",
    /// "rendez-vous").
    static func isPunctuationToken(_ ch: Character) -> Bool {
        ",.;:!?…«»\"“”„()[]{}—–".contains(ch)
    }

    /// Splits text into tokens. Latin/word scripts split on word ⇄ whitespace runs;
    /// space-less scripts (CJK/Thai/Hangul) split per character — so the diff still
    /// pinpoints the exact changed character.
    static func tokenize(_ s: String) -> [String] {
        var result: [String] = []
        var current = ""
        var currentIsSpace: Bool?
        for ch in s {
            if isCharacterToken(ch) || isPunctuationToken(ch) {
                if !current.isEmpty { result.append(current); current = ""; currentIsSpace = nil }
                result.append(String(ch))
                continue
            }
            let isSpace = ch.isWhitespace
            if currentIsSpace == nil {
                currentIsSpace = isSpace
                current = String(ch)
            } else if isSpace == currentIsSpace {
                current.append(ch)
            } else {
                result.append(current)
                current = String(ch)
                currentIsSpace = isSpace
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Canonical form used ONLY for comparison, so a purely cosmetic re-typing of
    /// the same character (curly vs straight apostrophe/quote, non-breaking space)
    /// doesn't count as a change. The DISPLAYED tokens keep their original form —
    /// and a real apostrophe INSERTION (e.g. "dun" → "d'un") is still detected,
    /// because one side simply has no apostrophe token at all.
    private nonisolated static func canon(_ s: String) -> String {
        var out = s
        for (from, to) in [("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{02BC}", "'"),
                           ("\u{201C}", "\""), ("\u{201D}", "\""),
                           ("\u{00A0}", " "), ("\u{202F}", " ")] {
            out = out.replacingOccurrences(of: from, with: to)
        }
        return out
    }

    // MARK: Mémoïsation
    //
    // `correctionBody` (ResultView) appelle trois diffs complets PAR RENDU
    // (originalHighlighted, correctedHighlighted, correctedWords), et le stream
    // re-rend en continu. Sans cache, une sélection de plusieurs paragraphes
    // allouait ~32 Mo de matrice par diff et gelait l'UI. Petit LRU verrouillé,
    // 8 entrées suffisent (une carte compare toujours les mêmes paires).
    private static let cacheLock = NSLock()
    private static var cache: [String: [DiffToken]] = [:]
    private static var cacheOrder: [String] = []
    private static let cacheCap = 8

    /// Au-delà de ce produit n×m (fenêtre APRÈS retrait du préfixe/suffixe
    /// communs), la matrice LCS coûte trop cher : on dégrade en « tout l'ancien
    /// barré, tout le nouveau en vert », ce qui n'arrive en pratique que si le
    /// texte a été entièrement réécrit — où c'est sémantiquement juste.
    private static let maxDPProduct = 250_000

    /// LCS-based diff from `a` (original) to `b` (corrected). Memoized.
    static func diff(from a: String, to b: String) -> [DiffToken] {
        let key = a + "\u{0}" + b
        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let result = computeDiff(from: a, to: b)

        cacheLock.lock()
        if cache[key] == nil {
            cache[key] = result
            cacheOrder.append(key)
            if cacheOrder.count > cacheCap {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
        }
        cacheLock.unlock()
        return result
    }

    private static func computeDiff(from a: String, to b: String) -> [DiffToken] {
        let at = tokenize(a)
        let bt = tokenize(b)
        // Compare on the canonical form; emit the original tokens for display.
        let ca = at.map(canon)
        let cb = bt.map(canon)
        guard !at.isEmpty || !bt.isEmpty else { return [] }

        // FENÊTRAGE : une correction change généralement quelques mots au milieu
        // d'un texte inchangé. Retirer le préfixe et le suffixe communs avant la
        // matrice réduit n×m de plusieurs ordres de grandeur sur un long texte.
        var lo = 0
        var aHi = at.count, bHi = bt.count
        while lo < aHi && lo < bHi && ca[lo] == cb[lo] { lo += 1 }
        while aHi > lo && bHi > lo && ca[aHi - 1] == cb[bHi - 1] { aHi -= 1; bHi -= 1 }

        var out: [DiffToken] = []
        out.reserveCapacity(at.count + bt.count)
        for j in 0..<lo { out.append(.same(bt[j])) }

        let n = aHi - lo, m = bHi - lo
        if n > 0 && m > 0 && n * m > maxDPProduct {
            out.append(.removed(at[lo..<aHi].joined()))
            out.append(.added(bt[lo..<bHi].joined()))
        } else if n > 0 || m > 0 {
            var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
            if n > 0 && m > 0 {
                for i in stride(from: n - 1, through: 0, by: -1) {
                    for j in stride(from: m - 1, through: 0, by: -1) {
                        dp[i][j] = ca[lo + i] == cb[lo + j]
                            ? dp[i + 1][j + 1] + 1
                            : max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
            var i = 0, j = 0
            while i < n && j < m {
                if ca[lo + i] == cb[lo + j] {
                    out.append(.same(bt[lo + j])); i += 1; j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] {
                    out.append(.removed(at[lo + i])); i += 1
                } else {
                    out.append(.added(bt[lo + j])); j += 1
                }
            }
            while i < n { out.append(.removed(at[lo + i])); i += 1 }
            while j < m { out.append(.added(bt[lo + j])); j += 1 }
        }

        for j in bHi..<bt.count { out.append(.same(bt[j])) }
        return out
    }

    private static func redStruck(_ s: String, font: Font? = nil) -> AttributedString {
        var run = AttributedString(s)
        run.foregroundColor = .red
        // A lighter, translucent line so the strike reads as "crossed out" without
        // obscuring the word — you can still read what was there.
        run.strikethroughStyle = Text.LineStyle(pattern: .solid, color: Color.red.opacity(0.55))
        // Regular weight (thinner glyphs + thinner strike metric) keeps it legible.
        if let font { run.font = font }
        return run
    }

    private static func green(_ s: String) -> AttributedString {
        var run = AttributedString(s)
        run.foregroundColor = .green
        return run
    }

    /// The ORIGINAL text with the mistaken words struck through in red (matches
    /// the Grammar-rules style).
    static func originalHighlighted(from a: String, to b: String, font: Font? = nil) -> Text {
        var out = AttributedString()
        for token in diff(from: a, to: b) {
            switch token {
            case .same(let s):
                out += AttributedString(s)
            case .removed(let s):
                out += s.allSatisfy(\.isWhitespace) ? AttributedString(s) : redStruck(s, font: font)
            case .added:
                break   // not part of the original
            }
        }
        return Text(out)
    }

    /// The CORRECTED text with the fixes highlighted in green.
    static func correctedHighlighted(from a: String, to b: String) -> Text {
        var out = AttributedString()
        for token in diff(from: a, to: b) {
            switch token {
            case .same(let s):
                out += AttributedString(s)
            case .removed:
                break   // not part of the corrected text
            case .added(let s):
                out += s.allSatisfy(\.isWhitespace) ? AttributedString(s) : green(s)
            }
        }
        return Text(out)
    }

    /// The CORRECTED text split into real words (whitespace dropped), each flagged
    /// as `changed` (a fix) or not. Used to render clickable word chips that keep
    /// the green emphasis on the words that were actually corrected.
    static func correctedWords(from a: String, to b: String) -> [(word: String, changed: Bool)] {
        diff(from: a, to: b).compactMap { token -> (String, Bool)? in
            switch token {
            case .same(let s):
                let w = s.trimmingCharacters(in: .whitespaces)
                return w.isEmpty ? nil : (w, false)
            case .added(let s):
                let w = s.trimmingCharacters(in: .whitespaces)
                return w.isEmpty ? nil : (w, true)
            case .removed:
                return nil   // not part of the corrected text
            }
        }
    }

    /// Whether `a` and `b` actually differ (ignoring nothing — exact).
    static func hasChanges(from a: String, to b: String) -> Bool {
        a != b
    }

    /// Pairs each contiguous removed/added run of the diff into a (wrong, fix)
    /// edit. Retiré le 7 août avec le moteur V1, RESTAURÉ le 8 : le garde de
    /// cohérence de ResultViewModel s'en sert pour reconstruire les blocs
    /// WRONG/FIX quand le modèle corrige un texte tout en prétendant qu'il n'y
    /// avait aucune faute (observé sur gpt-4-turbo).
    static func editPairs(from a: String, to b: String) -> [(wrong: String, fix: String)] {
        var pairs: [(String, String)] = []
        var rem = "", add = ""
        func flush() {
            let w = rem.trimmingCharacters(in: .whitespaces)
            let f = add.trimmingCharacters(in: .whitespaces)
            if !w.isEmpty || !f.isEmpty { pairs.append((w, f)) }
            rem = ""; add = ""
        }
        for token in diff(from: a, to: b) {
            switch token {
            case .same:            flush()
            case .removed(let s):  rem += s
            case .added(let s):    add += s
            }
        }
        flush()
        return pairs
    }

    // (`styledText`, lui, reste retiré : plus aucun appelant.)
}
