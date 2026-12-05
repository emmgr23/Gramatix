//
//  WidgetSpec.swift
//  Grammatix
//
//  A configurable widget shown in the floating panel: a task, plus a target
//  language for translation widgets (so the user can add several translations
//  in different languages).
//

import Foundation

struct WidgetSpec: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var task: LLMTask
    var language: String?   // .translate / .conjugate; .define → explanation language
    var count: Int?         // only used by .synonyms / .antonyms (1...10)
    var colorHex: String?   // custom accent colour ("#RRGGBB"); nil = task default
    var tenses: [String]?   // only used by .conjugate
    var tone: String?       // only used by .tone (one widget per tone)
    var customName: String?    // .custom — section name chosen by the user
    var customPrompt: String?  // .custom — the user's instruction
    /// On-demand sections are NOT part of the initial call: they render as a chip
    /// and are generated only when clicked (fast panel, tokens only when used).
    var onDemand: Bool? = nil
    /// .define — which optional fields to output (Meaning is always included).
    var defineFields: [DefineField]? = nil
    /// .custom — whether the result renders as a copyable/replaceable block (true) or
    /// as plain read-only text (false). nil = default (true).
    var customCopyable: Bool? = nil

    var isOnDemand: Bool { onDemand ?? false }

    /// Title shown in the panel section header.
    var title: String {
        if task == .translate, let language, !language.isEmpty {
            return "\(task.title) · \(language)"
        }
        if task == .tone, let tone, !tone.isEmpty {
            return "\(task.title) · \(tone)"
        }
        if task == .custom, let customName, !customName.isEmpty {
            return customName
        }
        return task.title
    }

    /// Short label for the on-demand chip.
    var chipTitle: String {
        switch task {
        case .translate: return language ?? title
        case .tone:      return tone ?? title
        case .custom:    return (customName?.isEmpty == false) ? customName! : "Custom"
        default:         return task.title
        }
    }

    // (`defaults` a été retiré le 2026-08-07 : jamais référencé — les cartes
    //  par défaut vivent dans `Card.defaults`.)

    /// Common languages offered when adding a translation widget.
    static let commonLanguages = [
        "English", "French", "Spanish", "Portuguese", "German", "Italian",
        "Dutch", "Arabic", "Chinese", "Japanese", "Korean", "Russian",
        "Greek", "Latin",
    ]
}
