# Grammatix

A macOS app that corrects, explains and translates whatever text you have
selected, anywhere on your Mac. Hold the right mouse button on a selection and
a card appears: the corrected sentence, the rule you broke and why, a handful of
translations, a rephrasing. It works in any application, because it reads the
selection through Accessibility rather than through a plugin.

Grammatix has no backend for corrections. It talks directly to whichever model
provider you point it at, with **your** API key, stored in the macOS Keychain.
Nothing is logged anywhere but your own machine, and no text passes through a
server of mine, because there isn't one.

Two tabs do use a network: Feature and Report. Both run on CloudKit, under your
own iCloud account, with no sign-up and no server of mine either. What they do
and what they send is spelled out below.

## Status

Working, used daily, not yet at 1.0. The code comments are in French and read
like an engineering journal: most non-obvious decisions carry the measurement
or the log line that forced them. If you wonder why something is written the
way it is, the answer is usually three lines above it.

## Requirements

- macOS 26.5 or later (built against the macOS 27 SDK)
- Xcode 26 or later
- An API key for any OpenAI-compatible endpoint: Groq, Cerebras, Mistral,
  OpenAI, Anthropic, a local server, or an aggregator

## Build

```sh
git clone https://github.com/emmgr23/Grammatix.git
cd Grammatix
open GrammatixV2.xcodeproj
```

Set your own signing team in the target's Signing & Capabilities tab, then
build and run. There are no package dependencies: the project is plain SwiftUI
and AppKit, 61 files, around 27 000 lines.

The target carries one entitlement, `GrammatixV2/GrammatixV2.entitlements`: the
CloudKit container `iCloud.com.emm.Grammatix`, which belongs to my developer
account and which your build cannot write to. A fork has two sensible options:
point the entitlement at a container of your own and import
`CloudKit/grammatix-feature.ckdb` into it (see
`CloudKit/FEATURE_CLOUDKIT.md`), or clear the `CODE_SIGN_ENTITLEMENTS` build
setting, which leaves everything working except the Feature and Report tabs.

## First run

1. Open Settings and add a connection: pick a provider, paste your API key,
   choose a model. The key goes straight into the Keychain and never into a
   file.
2. Add a second connection if you can. Grammatix fails over to it in twelve
   seconds when the first one queues your request, which gateways do more often
   than you would like.
3. Grant Accessibility in System Settings, Privacy & Security, Accessibility.
   Grammatix needs it to read the selected text and to write the correction
   back. The permission is tied to the app's signature, so it is asked again
   after an update signed with a different identity.

## Feature requests and reports, in the app

Two tabs replace what used to be a Discord server and a one-way webhook.

**Feature** is a shared board: anybody suggests a feature, everybody votes, each
idea carries a status (idea, in progress, done, not possible), my answer when
there is one, and a discussion thread. Reading it needs nothing at all. Posting
and voting need an iCloud account, which identifies you silently: there is no
account to create and no password to pick. You publish under a pseudonym the app
makes up and you can change, never under your real name or your address.

**Report** is private, one thread per problem, between you and me. You describe
what happened, and you decide whether today's log goes with it. The log is what
makes a bug fixable, and it holds the text you corrected today, so the box is
yours to untick. Nobody else can read a report, not even another signed-in
account: the CloudKit permissions on that record type allow its author and me,
and no one else.

The whole mechanism, its record types and its permissions are in
`CloudKit/FEATURE_CLOUDKIT.md`. It is ported, almost line for line, from two
other apps of mine where it has been running for months.

## Why it is not sandboxed, and not on the App Store

Reading a selection in another application requires
`AXUIElementCreateApplication` against a process that is not ours. The App
Sandbox forbids it, and there is no entitlement that opens it. The App Store
requires the sandbox. So the app ships signed with a Developer ID and
notarized, outside the store, and that is a deliberate dead end rather than an
oversight.

## Privacy

Your text goes to the provider you configured, and nowhere else. There is no
telemetry, no crash reporting service, no analytics, and nothing is ever sent
without you pressing a button. The in-app log stays on your disk, under
Application Support, and is pruned after five days.

The two community tabs are the only other thing that leaves your Mac, and only
when you act:

- A feature request sends the title, the detail and your pseudonym. It is
  public, which is the point: others vote on it.
- A report sends your description, the app version, the macOS version, a summary
  of your setup (which engine, how many cards and connections), and the day's
  log if you leave the box ticked. It is readable by you and by me, and by
  nobody else.
- Your iCloud identity is never shown to anyone. CloudKit gives the app an
  opaque per-container identifier, which is what counts a vote once and what
  tells your reports apart from someone else's. It is not an address, and it is
  not a name.

## Licence

GNU General Public License v3.0. See [LICENSE](LICENSE).

In short: use it, study it, change it, redistribute it. If you distribute a
modified version, it has to stay under the GPL and you have to publish your
changes. That is the only condition, and it is the reason this licence was
chosen over MIT: the work stays open for whoever comes next.
