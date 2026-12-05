//
//  RulesView.swift
//  Grammatix
//
//  Parses the structured grammar-rules output (WRONG / FIX / TYPE / WHY blocks,
//  or a single OK line) and renders it colour-coded: the mistake struck through
//  in red, the fix in green, the error type as a chip, and the explanation below.
//

import SwiftUI

struct RuleBlock: Identifiable {
    let id = UUID()
    var wrong = ""
    var fix = ""
    var type = ""
    var cat = ""    // machine code from the closed taxonomy (hidden from the card)
    var why = ""
    var ok = ""
    var key = ""    // sub-rule slug (Phase 1), hidden from the card
    var name = ""   // sub-rule localized name, hidden from the card

    /// PEUT-ON RÉÉCRIRE LA CORRECTION AVEC CE BLOC ? (2026-08-10)
    ///
    /// « FIX » doit contenir une VALEUR, deux ou trois mots. Le 10 août, un
    /// modèle y a écrit deux cent trente caractères : « a gente vamos -> nós
    /// chegamos (but the correct subject-verb agreement for "a gente" is with
    /// the verb in the third person singular, so "a gente vai" would be the
    /// correct form if "a gente" is used as the subject, however, in this
    /// context "nós" is more commonly used) ». Le nettoyage ci-dessous a fait
    /// ce pour quoi il est écrit : il a retiré la parenthèse, coupé après la
    /// flèche, et rendu « nós chegamos », qui a l'air parfaitement propre.
    ///
    /// La passe de réconciliation l'a donc collé dans la correction, et
    /// l'utilisateur a lu « que nós chegamos chegar mais tarde ».
    ///
    /// Le nettoyage n'était pas en cause, la CONFIANCE l'était. Une parenthèse
    /// de deux cents caractères n'est pas une note, c'est un modèle qui réfléchit
    /// à voix haute, et ce qui reste après amputation n'est pas une valeur. Un
    /// bloc dans cet état peut encore s'AFFICHER, l'utilisateur lit et juge ;
    /// il ne peut plus RÉÉCRIRE son texte, parce qu'une réécriture ne se
    /// rattrape pas.
    var trusted = true

    var isOK: Bool { !ok.isEmpty }
}

enum RulesParser {

    static func parse(_ text: String) -> [RuleBlock] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var blocks: [RuleBlock] = []
        for chunk in normalized.components(separatedBy: "\n\n") {
            var block = RuleBlock()
            var matched = false
            var lastKey: String?
            for raw in chunk.split(separator: "\n", omittingEmptySubsequences: true) {
                let line = String(raw)
                if let v = value(line, "WRONG") { block.wrong = v; matched = true; lastKey = "WRONG" }
                else if let v = value(line, "FIX") { block.fix = v; matched = true; lastKey = "FIX" }
                else if let v = value(line, "TYPE") { block.type = v; matched = true; lastKey = "TYPE" }
                else if let v = value(line, "CAT") { block.cat = v; matched = true; lastKey = "CAT" }
                else if let v = value(line, "KEY") { block.key = v; matched = true; lastKey = "KEY" }
                else if let v = value(line, "NAME") { block.name = v; matched = true; lastKey = "NAME" }
                else if let v = value(line, "WHY") { block.why = v; matched = true; lastKey = "WHY" }
                else if let v = value(line, "OK") { block.ok = v; matched = true; lastKey = "OK" }
                else if lastKey == "WHY" { block.why += (block.why.isEmpty ? "" : " ") + line }
                else if lastKey == "OK" { block.ok += " " + line }
            }
            if matched {
                // Junk-block guards — models sometimes emit "this is fine" blocks
                // despite the instructions. Drop them: they must neither show on
                // the card nor pollute the learning stats (feedLearning parses
                // these blocks too).
                //  • WRONG == FIX (no actual change);
                //  • TYPE/CAT "none" (the model's own way of saying "not an error");
                //  • a FIX carrying a hedge like "(no error, but …)".
                // LA FLÈCHE QUI FUIT DANS LA VALEUR.
                //
                // Le format demandé au modèle est « WRONG: x » puis « FIX: y ». Le
                // 6 août il a répondu « FIX: que tu puisses → que tu puisses », en
                // recopiant la flèche du format à l'intérieur de la valeur. Le bloc
                // a ensuite servi à réconcilier la correction, et l'apprenant a lu
                // « J'espère que tu puisses → que tu puisses venir samedi soir. »
                // sur sa carte. On coupe : à gauche de la flèche pour WRONG, à
                // droite pour FIX. Si les deux se rejoignent, le bloc ne dit rien
                // et il tombe dans le filtre isFake juste en dessous.
                // On enlève D'ABORD les commentaires entre parenthèses, ENSUITE la
                // flèche. Dans l'autre ordre, « FIX: que tu puisses → que tu puisses
                // (doit être : que tu puisses → que tu puisses) » donnait, après la
                // dernière flèche, « que tu puisses) », une parenthèse fermante
                // orpheline que l'app a collée dans la phrase de l'apprenant :
                // « J'espère que tu puisses) venir samedi soir. »
                func stripNotes(_ v: String) -> String {
                    v.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "",
                                           options: .regularExpression)
                     .trimmingCharacters(in: .whitespaces)
                }
                func beforeArrow(_ v: String) -> String {
                    for sep in ["→", "⇒", "=>", "->"] where v.contains(sep) {
                        return String(v.components(separatedBy: sep).first ?? "")
                            .trimmingCharacters(in: .whitespaces)
                    }
                    return v
                }
                func afterArrow(_ v: String) -> String {
                    for sep in ["→", "⇒", "=>", "->"] where v.contains(sep) {
                        return String(v.components(separatedBy: sep).last ?? "")
                            .trimmingCharacters(in: .whitespaces)
                    }
                    return v
                }
                // On mesure AVANT d'amputer : c'est la longueur d'origine qui
                // dit si le modèle a écrit une valeur ou un paragraphe. Soixante
                // caractères laissent passer « que tu puisses venir » et ses
                // équivalents dans toutes les langues, et arrêtent les prose.
                let rawFix = block.fix.trimmingCharacters(in: .whitespaces)
                let rawWrong = block.wrong.trimmingCharacters(in: .whitespaces)
                if rawFix.count > 60 || rawWrong.count > 60 { block.trusted = false }

                block.wrong = beforeArrow(stripNotes(block.wrong))
                block.fix = afterArrow(stripNotes(block.fix))
                // Une parenthèse ou un crochet encore présent après ce nettoyage veut
                // dire que le modèle a écrit autre chose qu'une valeur : le bloc ne
                // dit rien de sûr, on le vide pour qu'il tombe dans isFake.
                if block.fix.contains(where: { "()[]{}".contains($0) })
                    || block.wrong.contains(where: { "()[]{}".contains($0) }) {
                    block.fix = block.wrong
                }

                let wrongT = block.wrong.trimmingCharacters(in: .whitespaces)
                let fixT = block.fix.trimmingCharacters(in: .whitespaces)
                // A FIX equal to the WRONG word once a "(no change…)" note is
                // stripped — or that literally says the text is fine — is a
                // NON-mistake the model dressed up as a block. It must neither show
                // as a rule card NOR be recorded as a mistake (feedLearning parses
                // these same blocks). e.g. "tu vas être" → "tu vas être (no change,
                // already correct)".
                let fixCore = fixT.replacingOccurrences(
                    of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                let fixLower = fixT.lowercased()
                let isFake = !block.isOK && (
                    (!wrongT.isEmpty && wrongT == fixT)
                    || (!wrongT.isEmpty && wrongT == fixCore)
                    || block.cat.lowercased() == "none"
                    || block.type.lowercased() == "none"
                    || fixLower.contains("no error")
                    || fixLower.contains("no change")
                    || fixLower.contains("already correct")
                    || fixLower.contains("déjà correct")
                    || fixLower.contains("deja correct")
                    || fixLower.contains("aucun changement")
                )
                if !isFake { blocks.append(block) }
            }
        }
        return blocks
    }

    private static func value(_ line: String, _ key: String) -> String? {
        let upper = line.uppercased()
        for prefix in ["\(key):", "\(key) :"] where upper.hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

struct RulesView: View {
    let text: String
    var fonts: CardFonts = CardFonts()

    var body: some View {
        let blocks = RulesParser.parse(text)
        if blocks.isEmpty {
            // Couldn't parse into rule blocks. Three cases:
            //  • The model actually said "no mistake" but wrapped it in a fake block
            //    (WRONG==FIX with an OK note) → show the clean green "correct" state.
            //  • Raw field labels leaked (a truly garbled block) → honest fallback.
            //  • Plain prose → show as-is.
            if let ok = noMistakeMessage(text) {
                Label(ok, systemImage: "checkmark.seal.fill")
                    .font(fonts.body).foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if looksLikeRawFields(text) {
                Label("Couldn't format the rules for this one — run it again.",
                      systemImage: "exclamationmark.triangle")
                    .font(fonts.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(text)
                    .font(fonts.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    blockView(block)
                    if index < blocks.count - 1 { Divider().opacity(0.4) }
                }
            }
        }
    }

    /// When a section that parsed to no blocks actually MEANS "no mistake" (the
    /// model wrapped an OK in a fake WRONG==FIX block, or left an OK/no-error note),
    /// return the clean message to show green — never a scary "couldn't format".
    private func noMistakeMessage(_ text: String) -> String? {
        let l = text.lowercased()
        let signals = ["ok:", "no error", "no mistake", "already correct",
                       "déjà correct", "deja correct", "aucune erreur", "aucune faute",
                       "pas d'erreur", "pas de faute", "no spelling or grammar"]
        guard signals.contains(where: { l.contains($0) }) else { return nil }
        // Prefer the model's own wording after "OK:".
        if let r = text.range(of: "OK:", options: .caseInsensitive) {
            let msg = String(text[r.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !msg.isEmpty { return msg }
        }
        return "No spelling or grammar mistake in this selection."
    }

    /// True when unparsed text still contains the raw field labels (a garbled or
    /// degenerate block) — so we show a clean fallback instead of the raw dump.
    private func looksLikeRawFields(_ text: String) -> Bool {
        let u = text.uppercased()
        let hits = ["WRONG:", "FIX:", "TYPE:", "CAT:", "KEY:", "NAME:", "WHY:"]
            .reduce(0) { $0 + (u.contains($1) ? 1 : 0) }
        return hits >= 2
    }

    @ViewBuilder
    private func blockView(_ block: RuleBlock) -> some View {
        if block.isOK {
            Label(block.ok, systemImage: "checkmark.seal.fill")
                .font(fonts.body)
                .foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // Diff WRONG → FIX so only the actual change is coloured (e.g.
                    // an added comma), instead of striking the whole phrase.
                    WordDiff.originalHighlighted(from: block.wrong, to: block.fix, font: fonts.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "arrow.right")
                        .font(fonts.caption).foregroundStyle(.secondary)
                    WordDiff.correctedHighlighted(from: block.wrong, to: block.fix)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(fonts.bodyEmph)
                .textSelection(.enabled)

                if !block.type.isEmpty || !block.cat.isEmpty {
                    // The badge shows the RESOLVED category, never the model's
                    // free-text TYPE. The model drifts run to run ("Agreement"
                    // one pass, "Word choice" the next, for the same less→fewer)
                    // while `ErrorCategory.resolve` is deterministic: structural
                    // patterns win, then the closed-list CAT code, then the
                    // keyword heuristic — the same pipeline the learning engine
                    // already trusts. One classifier, one label, everywhere.
                    Text(ErrorCategory.resolve(code: block.cat, type: block.type,
                                               wrong: block.wrong, fix: block.fix)
                            .title.uppercased())
                        .font(fonts.chip)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.blue.opacity(0.15), in: Capsule())
                        .foregroundStyle(.blue)
                }

                if !block.why.isEmpty {
                    Text(block.why)
                        .font(fonts.bodySmall)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.blue.opacity(0.55))
                                .frame(width: 3)
                        }
                }
            }
        }
    }
}
