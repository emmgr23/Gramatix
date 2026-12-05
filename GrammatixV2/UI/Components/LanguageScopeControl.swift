//
//  LanguageScopeControl.swift
//  Grammatix
//
//  THE language switcher — one identical control for Rules, Practice and
//  History, so changing the language feels like a single gesture everywhere.
//  Design: a QUIET header pull-down (globe + name), like a native list-header
//  filter. No accent-filled pill, no visible chevron, no shouting: it reads as
//  part of the header, and reveals itself as a control on click.
//

import SwiftUI

struct LanguageScopeControl: View {
    @EnvironmentObject var services: ServiceContainer
    /// nil = "All languages" (only selectable when `allowAll` is true).
    @Binding var selection: String?
    let languages: [String]
    var allowAll = false
    /// Optional per-language count (e.g. cards DUE): shown as a small badge on the
    /// current language and next to each language in the menu. nil = no badge (Rules,
    /// History), so only Practice shows a due count without cluttering the others.
    var badge: ((String) -> Int)? = nil

    private var app: String { services.preferences.appLanguage }

    var body: some View {
        Menu {
            if allowAll {
                Button((selection == nil ? "✓ " : "") + UIText.t("All languages", in: app)) { selection = nil }
                Divider()
            }
            ForEach(languages, id: \.self) { l in
                let n = badge?(l) ?? 0
                Button((selection == l ? "✓ " : "") + UIText.language(l, in: app)
                       + (n > 0 ? "  (\(n))" : "")) { selection = l }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 11, weight: .medium))
                Text(selection.map { UIText.language($0, in: app) } ?? UIText.t("All languages", in: app))
                    .font(.callout.weight(.medium))
                if let badge, let sel = selection, badge(sel) > 0 {
                    Text("\(badge(sel))")
                        .font(.caption2.weight(.bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.orange, in: Capsule())
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Language shown here — click to switch")
    }
}
