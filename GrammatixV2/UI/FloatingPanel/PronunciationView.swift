//
//  PronunciationView.swift
//  Grammatix
//
//  The Pronunciation section for a single-word lookup: the IPA transcription plus
//  a speaker button that reads the word aloud using macOS's built-in speech
//  synthesis — instant, offline and free (no API request). Quality tracks whatever
//  voice the user has installed; we automatically pick the best available one
//  (premium > enhanced > default) for the word's language.
//

import SwiftUI
import AVFoundation

/// A tiny wrapper around AVSpeechSynthesizer, shared so a new tap always cancels
/// the previous utterance instead of overlapping.
final class SpeechService {
    static let shared = SpeechService()
    private let synth = AVSpeechSynthesizer()

    private init() {}

    /// Speak `text` in the given (English-named) language, using the most natural
    /// installed voice for it. Silently does nothing if no voice is available.
    func speak(_ text: String, languageName: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: trimmed)
        let code = Self.languageCode(for: languageName)
        if let voice = Self.bestVoice(forCode: code) {
            utterance.voice = voice
        }
        // A touch slower than default reads a single word more clearly.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        synth.speak(utterance)
    }

    /// True when at least one voice exists for the language (so the UI can hide the
    /// speaker button when the OS can't speak the word at all).
    static func canSpeak(languageName: String) -> Bool {
        bestVoice(forCode: languageCode(for: languageName)) != nil
    }

    /// English language name → BCP-47 language prefix.
    static func languageCode(for name: String) -> String {
        ["English": "en", "French": "fr", "Spanish": "es", "Portuguese": "pt",
         "German": "de", "Italian": "it", "Dutch": "nl", "Russian": "ru",
         "Greek": "el", "Korean": "ko", "Chinese": "zh", "Japanese": "ja",
         "Arabic": "ar", "Latin": "la"][name] ?? "en"
    }

    /// The most natural installed voice for a language code: premium first, then
    /// enhanced, then default; nil when the language isn't installed at all.
    static func bestVoice(forCode code: String) -> AVSpeechSynthesisVoice? {
        let matching = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(code.lowercased()) }
        let ranked = matching.sorted { qualityRank($0.quality) > qualityRank($1.quality) }
        return ranked.first ?? AVSpeechSynthesisVoice(language: code)
    }

    private static func qualityRank(_ q: AVSpeechSynthesisVoiceQuality) -> Int {
        switch q {
        case .premium:  return 3
        case .enhanced: return 2
        default:        return 1
        }
    }
}

/// IPA transcription + a plain-language respelling. The audio is triggered from
/// the section header (its icon/title), not from here.
struct PronunciationView: View {
    /// Raw section output: an "IPA: …" line and a "SAY: …" respelling line.
    let text: String
    var fonts: CardFonts = CardFonts()
    var color: Color = .cyan
    var onCopy: (String) -> Void = { _ in }

    /// Split the two labelled lines; if the model returned a bare transcription
    /// (older format), treat the whole thing as the IPA.
    private var parts: (ipa: String, say: String) {
        var ipa = "", say = ""
        for raw in text.split(whereSeparator: { $0.isNewline }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let r = line.range(of: "IPA:", options: .caseInsensitive) {
                ipa = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else if let r = line.range(of: "SAY:", options: .caseInsensitive) {
                say = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        if ipa.isEmpty && say.isEmpty {
            ipa = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (ipa, say)
    }

    var body: some View {
        let p = parts
        VStack(alignment: .leading, spacing: 5 * fonts.scale) {
            // No speaker button here — the section's own icon/title is the play
            // control (click it to hear the word). This just shows the transcription.
            if !p.ipa.isEmpty {
                Button { onCopy(p.ipa) } label: {
                    Text(p.ipa)
                        .font(fonts.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Click to copy")
            }
            if !p.say.isEmpty {
                // The readable "how to say it" respelling, e.g. ANN-to-nim.
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(fonts.caption)
                        .foregroundStyle(color.opacity(0.8))
                    Text(p.say)
                        .font(fonts.body)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
