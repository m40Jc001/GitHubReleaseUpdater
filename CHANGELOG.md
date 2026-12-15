# Changelog

## Unreleased

- Repository ID pinning: the first update check remembers the numeric ID of the configured repository in `UserDefaults`, and later checks refuse to read releases if `owner/name` now resolves to a different repository (for example, someone registered the name after the owner renamed or deleted the account). A rename keeps the ID, so updates continue. No code change is needed; `GitHubUpdater(configuration:defaults:)` takes the store, and `UpdateController` passes its own `defaults`. Each check makes one extra API request.
- Brazilian Portuguese (`pt-BR`) UI strings (`UpdaterStrings.brazilianPortuguese`, also selected by `.automatic`). Thanks @eduardomozart (#5).
- Test fixtures work with newer `codesign`, which may write a single CodeDirectory, and on machines where `~/Library/Caches` is not writable. Thanks @eduardomozart (#4).

## 0.2.0

- `assetName` accepts `{version}` and `{tag}` placeholders for release files whose names include the version, such as `MyApp-1.2.0.zip` or `MyApp-v1.2.0-arm64.zip`. `updater-doctor --asset` accepts them too.
- `updater-doctor` is published as a prebuilt universal binary on each release.
- SwiftUI example app (`Examples/SwiftUIDemo`).
- CI, contributing guide, security policy, issue templates.

## 0.1.0

First release.

- `GitHubUpdater`: check GitHub Releases, download with redirect checks, verify the release asset's sha256 digest, validate the zip and the app inside, and replace the installed app atomically. Code signatures are checked with the Security framework; Developer ID apps must satisfy the installed app's designated requirement. Updates that need a newer macOS or another CPU are refused before the swap.
- `UpdateController`: menu items, dot badge on the status item, notifications, confirmation dialog, download progress, relaunch and "updated" notice. English and Simplified Chinese strings.
- `updater-doctor`: checks that a repository's releases can be installed.
- Example menu bar app and a GitHub Actions release template.
