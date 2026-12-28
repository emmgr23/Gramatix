<p align="center">
  <img src="images/icon.png" width="96" alt="Gramatix icon">
</p>

<h1 align="center">Gramatix</h1>

<p align="center">
  Correct, explain and translate the text you have selected, anywhere on your Mac.<br>
  Free, open source, no account. You bring your own API key, and several are free.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#free-and-open-source">Why it is free</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="README.fr.md">Français</a>
</p>

## Everything Gramatix does

Select text in any application, hold the right mouse button, and a card appears. What it contains is yours to decide: each of these is a block you can turn on, off, or reorder.

<table>
  <tr>
    <td width="33%" valign="top"><a href="#correction"><b>Correction</b></a><br>The sentence, fixed. One click puts it back in place of yours.</td>
    <td width="33%" valign="top"><a href="#grammar-rules"><b>Grammar rules</b></a><br>Not just what was wrong. Why, in a sentence you remember.</td>
    <td width="33%" valign="top"><a href="#rephrasing"><b>Rephrasing</b></a><br>The same idea, said better, with what changed and why.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#translation"><b>Translation</b></a><br>Into several languages at once, on the same card.</td>
    <td width="33%" valign="top"><a href="#define"><b>Define</b></a><br>Meaning, grammar, register, examples, collocations.</td>
    <td width="33%" valign="top"><a href="#synonyms-and-antonyms"><b>Synonyms, antonyms</b></a><br>With the nuance between them, not a flat list.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#conjugation"><b>Conjugation</b></a><br>Any verb, in the tenses you chose to see.</td>
    <td width="33%" valign="top"><a href="#tone"><b>Tone</b></a><br>The same message, formal, warmer, shorter, firmer.</td>
    <td width="33%" valign="top"><a href="#style-check"><b>Style check</b></a><br>Repetition, padding, passive voice, sentences too long.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#explain"><b>Explain</b></a><br>That word or reference you did not get, in plain words.</td>
    <td width="33%" valign="top"><a href="#pronunciation"><b>Pronunciation</b></a><br>IPA and the word read aloud. Offline, and it costs nothing.</td>
    <td width="33%" valign="top"><a href="#word-family-false-friends-etymology"><b>Word family</b></a><br>The base form and everything built on it.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#word-family-false-friends-etymology"><b>False friends</b></a><br>The traps that look like your language and are not.</td>
    <td width="33%" valign="top"><a href="#word-family-false-friends-etymology"><b>Etymology</b></a><br>Where the word comes from, and how common it is.</td>
    <td width="33%" valign="top"><a href="#your-own-action"><b>Your own action</b></a><br>Write your own instruction. It becomes a block like the others.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#cards"><b>Several cards</b></a><br>One per use, each on its own key. Work, study, a language.</td>
    <td width="33%" valign="top"><a href="#conversation"><b>Conversation</b></a><br>Chat in a language you do not speak, both ways.</td>
    <td width="33%" valign="top"><a href="#memory"><b>Memory</b></a><br>Tell it once how you write. It remembers, per language.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#history"><b>History</b></a><br>Everything you corrected, searchable, on your disk.</td>
    <td width="33%" valign="top"><a href="#progress"><b>Progress</b></a><br>Your mistakes over thirty days. The only line that should fall.</td>
    <td width="33%" valign="top"><a href="#connections"><b>Connections</b></a><br>Eight providers. If one stalls, the next one answers.</td>
  </tr>
</table>

## Why not Grammarly or Antidote

They are good products. Gramatix is built on three choices they did not make.

**It works where you work, not where an extension reaches.** Gramatix reads the selection through macOS Accessibility, so it works in Mail, Notes, Slack, Xcode, a terminal, a PDF, a form in any browser. There is nothing to install per application and no extension to keep alive.

**It does more than correct.** Grammarly and Antidote fix your sentence. Gramatix also translates it into three languages at once, conjugates a verb, gives you a full dictionary entry, reads a word aloud, tells you where it comes from, and lets you hold a conversation with someone whose language you do not speak. On the same card, from the same selection.

**You own it.** The code is here, under the GPL. No account, no sign-in, no server of ours. Your text goes to the model you chose and nowhere else, and you can read the exact prompt that is sent.

|  | Gramatix | Grammarly | Antidote |
|---|---|---|---|
| Price | Free. You pay your model provider, which can be nothing | [Paid subscription](https://www.grammarly.com/plans), free tier limited | [Paid licence or subscription](https://www.antidote.info/en/store) |
| Account | None | Required | Required |
| Where it works | Any app, through Accessibility | Browser extension and its own apps | Its own app, plus connectors |
| Open source | Yes, GPL-3.0 | No | No |
| Your text goes to | The provider you chose | Grammarly's servers | Druide's servers for the AI features |
| Beyond correction | Translation, dictionary, conjugation, tone, pronunciation, conversation | Rewriting, tone | Dictionaries, guides, French in depth |
| You choose the model | Yes, eight providers | No | No |

Where they are better: Antidote's French analysis is the work of twenty years of linguists, and on a long French text it still catches things a general model misses. Grammarly's browser integration is more polished than anything a small app can offer. If you write only in French and want the deepest French checker there is, buy Antidote. Gramatix is for everyone else, and for anyone who wants to read the code.

## Free, and open source

Gramatix costs nothing and never will. It has no server, so there is nothing to pay for.

What it needs is a model to think with, and that is your own connection. Open the API tab, pick a provider, paste a key, choose a model. The key goes straight into the macOS Keychain.

**Several providers are free**, with no credit card: Google Gemini, Groq, Cerebras and Mistral all have free tiers that cover normal daily use. Correction and translation work well on all of them. If you already pay for Claude, ChatGPT, Grok or any OpenAI-compatible endpoint, point Gramatix at it instead.

Add a second connection if you can. When the first one stalls, which gateways do more often than you would like, Gramatix gives up after twelve seconds and asks the second.

---

# In detail

## Correction

Your sentence, corrected, with what changed shown word by word. The arrow on the right puts the corrected version back in place of your selection, in whatever app you came from.

Nothing is rewritten behind your back. You read the change, then you take it.

## Grammar rules

The part that makes the difference between a tool and a teacher. For each mistake you get the wrong form, the right one, a label (spelling, agreement, word choice), and one short paragraph that says why. Not a rule number. A sentence you can still repeat tomorrow.

## Rephrasing

The same idea, said better, with a line underneath saying what was improved. When your sentence is already good, it says so instead of inventing a change.

## Translation

Pick your languages once, and every card carries them. Three languages at the same time cost you one request, not three.

## Define

Select a single word and the card becomes a dictionary entry: meaning, part of speech, register, real example sentences, the words it usually travels with. You choose which of those fields you want to see.

Select a passage instead, and it explains what that passage means in its context.

## Synonyms and antonyms

A handful of each, with the nuance that separates them. You set how many.

## Conjugation

Any verb, in the tenses you picked. You set the list once, in the Cards tab, so you are not scrolling past twelve tenses to find the one you use.

## Tone

The same message, rewritten in the tone you need: formal, friendly, shorter, firmer, more direct. One block per tone you selected, side by side, so you can compare before choosing.

## Style check

Repetition, padding, passive voice used too often, sentences that run too long. It stays quiet when there is nothing to say, which is most of the time, and that is what makes it worth reading when it speaks.

## Explain

A word, an acronym, a reference you did not get. Select it, and get the plain meaning in your own language.

## Pronunciation

The IPA transcription, a simple phonetic respelling, and a speaker button that reads the word aloud using the voices already in macOS. **This one is offline and free**: it costs no API request at all.

## Word family, false friends, etymology

For a single word: the base form and everything built on it; the words in other languages that look like it and mean something else; where it comes from and how common it is.

## Your own action

Write your own instruction, give it a name, and it becomes a block like the others, on the cards you choose. "Turn this into a bullet list." "Make it sound less like me apologising." Whatever you keep doing by hand.

## Cards

A card is a set of blocks. You can have several, each opened by a different modifier key held with the right click: one for work with correction and tone, one for study with the dictionary and etymology, one for a language you are learning.

Each block carries its own settings: which languages, how many results, which tenses, which dictionary fields, whether it loads instantly or on demand.

## Conversation

Made for a live chat with someone whose language you do not speak: a support agent, a seller, a landlord abroad. Capture their message from anywhere on screen and read it in your language on the left. Type your answer in your language, and get it in theirs on the right, already copied, ready to paste.

## Memory

Durable facts that shape every answer, kept per language. "I write for a technical audience." "Keep my contractions." "Never use the word leverage." You write them once, you order them, and the top ones ride along with each request.

Nothing is inferred about you. The app only knows what you typed into that page.

## History

Everything you corrected, with the result, searchable, kept on your disk and nowhere else. You set how many entries to keep.

## Progress

Counted facts only, measured when a card closes: how many cards, how many mistakes, the share of texts with no mistake, your streak, and thirty days of mistakes per card. The share should rise and the curve should fall. Then the detail, language by language, with the mistakes you make most.

## Connections

Gemini, Groq, Cerebras, Mistral, Claude, ChatGPT, Grok, or any OpenAI-compatible endpoint you point it at. Each connection keeps its own record: how fast it answers, how often it fails, what it has cost you.

## Report and Feature, in the app

Two tabs, and they replace a Discord server that nobody read.

**Feature** is a shared board. Anyone suggests a feature, everyone votes, each idea carries a status and my answer when there is one, with a discussion under it. Reading needs nothing. Posting and voting use your iCloud account, silently: no sign-up, no password, and you post under a pseudonym the app makes up for you.

**Report** is private, one thread per problem, between you and me. You describe what happened and decide whether the day's log goes with it. The log is what makes a bug fixable and it holds the text you corrected, so the box is yours to untick. Nobody else can read a report.

---

## Install

**You need** macOS 26.5 or later.

1. Download the DMG from the [latest release](../../releases/latest).
2. Open it, drag **Gramatix** onto **Applications**, open it from there.
3. Grant Accessibility in System Settings, Privacy and Security, Accessibility. Gramatix needs it to read your selection and to write the correction back. There is no way around this one: it is the permission that lets it work in every app instead of none.
4. Open the API tab and add a connection.

Gramatix is signed with a Developer ID and notarized by Apple. The interface is available in ten languages.

**It updates itself.** When a new version is published here, Gramatix offers it in Settings, General, Updates. It asks GitHub once a day, with no account and nothing about you, and a switch turns that off. It installs nothing without your click, and nothing that is not signed by the same team as the copy you are running.

**This is an early version.** It has been used every day on its author's Mac. If something is wrong, or you have an idea, use the Report and Feature tabs in the app.

## Privacy

- **No account, no telemetry, no server of mine.** There is nothing to sign up for, and nothing to sign in to.
- **Your text goes to the provider you configured, and nowhere else.** No copy is kept anywhere but your own disk.
- **API keys live in the macOS Keychain**, never in a file and never in a preference.
- **The history, the memory and the log stay on your Mac**, under Application Support. The log is pruned after five days.
- **Pronunciation never leaves your Mac**: it uses the voices built into macOS.
- **The two community tabs are the only other thing that goes out, and only when you act.** A feature request is public, by design. A report is readable by you and by me and by nobody else. Your iCloud identity is never shown: CloudKit gives the app an opaque identifier, which is what counts a vote once. It is not a name and not an address.

## Limits

- The quality of what you read is the quality of the model you connected. A small free model corrects and translates well; it writes a clumsier grammar explanation than a top-tier one. You can change your mind at any time.
- A model can be wrong, confidently. Read the correction before you take it. That is why the arrow that replaces your text is a button and not automatic.
- Gramatix is not a grammar engine. It has no rule base of its own, unlike Antidote. It asks a model and presents the answer well.
- It is not sandboxed and it is not on the Mac App Store. Reading a selection in another application requires the Accessibility API, which the App Sandbox forbids, and the App Store requires the sandbox. That is a deliberate dead end, not an oversight.

## Build it yourself

Swift, SwiftUI and AppKit, Xcode 26, no package dependencies. 62 source files, around 27 000 lines. The code comments are in French and read like an engineering journal: most non-obvious decisions carry the measurement or the log line that forced them.

```sh
git clone https://github.com/emmgr23/Gramatix.git
cd Gramatix
open Gramatix.xcodeproj
```

Set your own signing team in Signing and Capabilities. The target carries one entitlement, the CloudKit container `iCloud.com.emm.Gramatix`, which is mine and which your build cannot write to. Either point it at a container of your own and import `CloudKit/gramatix-feature.ckdb` (see [CloudKit/FEATURE_CLOUDKIT.md](CloudKit/FEATURE_CLOUDKIT.md)), or clear the `CODE_SIGN_ENTITLEMENTS` build setting, which leaves everything working except the Feature and Report tabs.

## Licence

[GPL-3.0](LICENSE). Use it, study it, change it, redistribute it. If you distribute a modified version, it stays under the GPL and you publish your changes. That is the only condition, and it is why this licence was chosen over MIT: the work stays open for whoever comes next.

The name Gramatix and its icon are not covered by the licence.

<sub>The screenshots show the real app.</sub>
