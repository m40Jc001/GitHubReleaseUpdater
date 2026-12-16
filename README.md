# GitHubReleaseUpdater

**Auto-update (self-update) for macOS apps distributed outside the Mac App Store, straight from GitHub Releases. No Apple Developer account, no notarization required, no appcast, no signing keys.**
A small Swift package and Sparkle alternative for ad-hoc signed or Developer ID signed apps, menu bar apps, and side projects that ship a `.zip` on GitHub Releases.

[![CI](https://github.com/m40Jc001/GitHubReleaseUpdater/actions/workflows/ci.yml/badge.svg)](https://github.com/m40Jc001/GitHubReleaseUpdater/actions/workflows/ci.yml)
[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fm40Jc001%2FGitHubReleaseUpdater%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/m40Jc001/GitHubReleaseUpdater)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fm40Jc001%2FGitHubReleaseUpdater%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/m40Jc001/GitHubReleaseUpdater)
[![SwiftPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen.svg)](https://swift.org/package-manager/)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey.svg)](LICENSE)

[中文说明](README.zh-CN.md)

<p align="center"><img src="docs/images/update-flow.gif" width="560" alt="Menu shows Update to 1.0.1, the user confirms, the app relaunches as 1.0.1"></p>

```swift
// Keep it in a property of your app delegate so it lives as long as the app.
updates = UpdateController(configuration: .init(repository: "you/YourApp"))
updates.makeMenuItems().forEach(menu.addItem)   // version, "Check for Updates…", auto-check toggle
updates.start()                                  // checks once a day, never steals focus
```

Tag a release `v1.2.0`, attach `YourApp.zip`, and every installed copy offers the update, downloads it with a progress bar, verifies it, swaps the app and relaunches.

## Why another updater?

Most macOS self-update libraries assume your app is signed with a paid Developer ID. Many small tools aren't: they are built with `swift build`, signed ad-hoc (`codesign -s -`), and published as a zip on GitHub Releases. Those apps usually end up with a hand-written updater that downloads over HTTP redirects without checking anything.

GitHubReleaseUpdater uses the **sha256 digest GitHub publishes for every release asset** as the trust anchor, so an ad-hoc signed app can update itself safely. If your app *is* signed with a Developer ID, an update must also satisfy the installed app's designated requirement (same team, checked cryptographically by the Security framework).

|  | GitHubReleaseUpdater | [Sparkle](https://github.com/sparkle-project/Sparkle) | [mxcl/AppUpdater](https://github.com/mxcl/AppUpdater) | [s1ntoneli/AppUpdater](https://github.com/s1ntoneli/AppUpdater) |
|---|---|---|---|---|
| Ad-hoc signed / no Developer ID | ✅ | Possible, needs EdDSA keys | ❌ rejected by design | Unclear ("not sure what would happen") |
| Release source | GitHub Releases | Self-hosted appcast XML | GitHub Releases | GitHub Releases |
| Extra keys or files to maintain | None | EdDSA key pair + appcast | None (optional attestations) | None |
| Package format | `.zip` | zip, dmg, pkg… | `.dmg` only | archive with semver file name |
| Integrity check without Developer ID | GitHub sha256 digest | EdDSA signature | n/a | Code-sign identity match |
| Several apps in one repository | ✅ tag prefixes | via separate appcasts | ❌ | ❌ |
| Built-in UI | Menu items, badge, notifications | Full update UI | ❌ | SwiftUI settings view |

If you already run Sparkle with a Developer ID and an appcast, keep it. This package is for apps where that setup is too much.

## Features

- **Safe downloads**: HTTPS only, every redirect must stay on `github.com` / `*.githubusercontent.com`, and the file must match the release asset's sha256 `digest`.
- **Safe extraction**: rejects `..` and absolute paths in the zip, symlinked apps or executables, and symlinks that point outside the app.
- **Right app, right version**: the new app must have the same bundle identifier, its `CFBundleShortVersionString` must equal the tag, and its code signature must be valid (strict, all architectures, nested code). Developer ID apps also check the designated requirement.
- **Runs on this Mac**: refuses an update whose `LSMinimumSystemVersion` is newer than the user's macOS or whose executable has no slice for the CPU (Rosetta counts), because there is no old copy to go back to.
- **Atomic replace**: everything happens in a temporary folder next to the app, extracted without the quarantine flag; the installed app is only swapped after every check passes. A failure before the swap leaves the installed app untouched.
- **Release picking that matches reality**: skips drafts, pre-releases, other products' tags and releases without your asset; reads up to 1,000 releases (10 pages of 100).
- **No focus stealing**: background checks only add a dot to your menu bar icon, change the menu item to "Update to 1.2.0…", and post one notification. The dialog appears after the user clicks.
- **Progress and confirmation**: "Downloading Update… 42%" in the menu, and "Updated to 1.2.0" after the relaunch.
- **`updater-doctor`**: a command that checks your releases before your users hit a broken one.
- English, Simplified Chinese and Brazilian Portuguese UI strings included; every string can be replaced.

## Installation

Swift Package Manager:

```swift
.package(url: "https://github.com/m40Jc001/GitHubReleaseUpdater.git", from: "0.3.0")
```

Then add `GitHubReleaseUpdaterUI` (ready-made menu items, dialogs and notifications) or only `GitHubReleaseUpdater` (core API, no UI) to your target. In Xcode: *File › Add Package Dependencies…* and paste the URL.

What changed in each version: [CHANGELOG.md](CHANGELOG.md).

## Quick start

![The update flow in the example app: menu item, confirmation dialog, relaunched app](docs/images/update-flow.png)

*Screenshots of [`Examples/MenuBarDemo`](Examples/MenuBarDemo) finding this repository's `demo-v1.0.1` release, and the 1.0.1 build afterwards.*

### 1. Add the update menu

```swift
import GitHubReleaseUpdater
import GitHubReleaseUpdaterUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var updates: UpdateController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)

        updates = UpdateController(configuration: UpdaterConfiguration(repository: "you/YourApp"))
        updates.statusItem = statusItem            // optional: dot badge while an update waits

        let menu = NSMenu()
        updates.makeMenuItems().forEach(menu.addItem)
        statusItem.menu = menu

        updates.start()
    }
}
```

SwiftUI apps can call the same object from a button:

```swift
Button("Check for Updates…") { updates.checkForUpdates() }
```

### 2. Publish a release

Build your app, then zip it so the `.app` sits at the top level or inside one folder:

```sh
ditto -c -k --keepParent YourApp.app YourApp.zip
gh release create v1.2.0 YourApp.zip --notes "What changed"
```

That's all the convention there is:

| Rule | Default | Change with |
|---|---|---|
| Tag is a version with a prefix | `v1.2.0` (also `v1.2`, `v1.2.0-beta.1`) | `tagPrefix: ""` for `1.2.0`, `tagPrefix: "myapp-v"` for monorepos |
| Asset file name | `<CFBundleExecutable>.zip`, usually `<AppName>.zip` | `assetName: "Whatever.zip"`; for names that change per release use `{version}` or `{tag}`: `"YourApp-{version}.zip"` matches `YourApp-1.2.0.zip` |
| Zip contains exactly one `.app` | top level or one folder deep | — |
| Same bundle identifier as the installed app | required | — |
| `CFBundleShortVersionString` equals the tag version | required, including `-beta.1` on pre-releases | — |
| Published, not draft or pre-release | required | `includePrereleases: true` |

GitHub adds the sha256 `digest` to every uploaded asset automatically; you don't have to do anything for it. Assets uploaded before June 2025 have no digest; upload them again to a new release.

To automate releases with GitHub Actions, start from the ready-to-edit workflow in [`Templates/release.yml`](Templates/release.yml).

### 3. Check the release with `updater-doctor`

Download the prebuilt universal binary (Apple silicon and Intel, macOS 12+) and run it:

```sh
curl -fsSL https://github.com/m40Jc001/GitHubReleaseUpdater/releases/latest/download/updater-doctor-macos-universal.tar.gz | tar xz
./updater-doctor --repo you/YourApp --asset YourApp.zip --bundle-id com.you.YourApp --download
```

The binary is not notarized. Downloaded with `curl` as above it runs as is; if you download the archive in a browser, clear the quarantine flag first: `xattr -d com.apple.quarantine updater-doctor`. From a clone of this repository, `swift run updater-doctor --repo you/YourApp --asset YourApp.zip --bundle-id com.you.YourApp --download` does the same.

Example output:

```
Releases of you/YourApp
  ✓ read 12 release(s)
    v1.2.0: eligible (version 1.2.0)
    v1.2.0-beta.1: skipped: pre-release (use --prereleases to include)
Newest eligible release
  ✓ v1.2.0 → version 1.2.0
  ✓ sha256 digest 9f2c…
Package contents
  ✓ sha256 matches, no unsafe paths, no symlinks leading outside the app
  ✓ YourApp.app: version 1.2.0, bundle id com.you.YourApp
  ✓ code signature valid, team: none (ad-hoc)
```

It catches the classic mistake of bumping the tag but not `CFBundleShortVersionString`, which would make every user's update fail.

## Core API without UI

```swift
let updater = GitHubUpdater(configuration: .init(repository: "you/YourApp"))

if let update = try await updater.checkForUpdate() {          // nil when up to date
    print("New version \(update.version), \(update.size) bytes")
    print(update.releaseNotes ?? "")
    try await updater.install(update) { fraction in print(fraction) }
    try updater.relaunch()                                    // reopens the app after it quits
    await MainActor.run { NSApp.terminate(nil) }
}
```

All failures throw `UpdaterError` with a readable `localizedDescription`.

## Configuration

```swift
UpdaterConfiguration(
    repository: "you/YourApp",     // required
    assetName: "YourApp.zip",      // default: "<CFBundleExecutable>.zip"; "YourApp-{version}.zip" or "YourApp-{tag}.zip" for versioned names
    tagPrefix: "v",                // "" for bare tags, "cli-v" when one repo ships several apps
    includePrereleases: false,
    maxPages: 10                   // pages of 100 releases to scan
)
```

`UpdateController` options:

```swift
UpdateController(
    configuration: config,
    strings: .automatic,                     // .english, .simplifiedChinese, .brazilianPortuguese, or a preset with fields changed
    relaunch: .reopenApp,                    // or .launchAgent(label: "com.you.agent") for login agents
    checkInterval: 24 * 3600
)
updates.alertIcon = NSImage(named: "AppIcon")
updates.onUpdated = { version in print("now running \(version)") }
updates.start(handleNotificationClicks: false)  // if your app has its own UNUserNotificationCenterDelegate;
                                                // then forward responses to updates.handleNotificationResponse(_:)
```

## FAQ

### How do I add auto-update to a macOS app without a paid Apple Developer account?

Sign the app ad-hoc (`codesign --force --deep --sign - YourApp.app`), publish it as a zip on GitHub Releases, and add `UpdateController` as shown in [Quick start](#quick-start). The GitHub sha256 digest replaces the signature check that Sparkle or a Developer ID would otherwise provide.

### Is this a Sparkle alternative? When should I use Sparkle instead?

For apps that ship on GitHub Releases, yes. Use Sparkle if you need delta updates, DMG or PKG installers, release channels, or you host updates somewhere other than GitHub.

### Can't I just host a Sparkle appcast on GitHub Releases?

You can, but you still generate and guard an EdDSA key pair and regenerate the appcast for every release. This package reads the Releases API directly, so a tag and a zip are the whole release process.

### Does it work with notarized / Developer ID apps?

Yes. If the installed app is signed with a Team ID, an update is only installed when it satisfies the installed app's designated requirement, which in practice means the same team and certificate type. A Team ID typed into an ad-hoc signature does not pass.

### Does it work with SwiftUI?

Yes. Create the `UpdateController` once (for example in an `NSApplicationDelegateAdaptor`), call `start()`, and use `Button("Check for Updates…") { updates.checkForUpdates() }`. To show the state in your own views, set `updates.onStateChange` or read `updates.state`. [`Examples/SwiftUIDemo`](Examples/SwiftUIDemo) shows the whole setup.

### Can I use it in a sandboxed or Mac App Store app?

No. Sandboxed apps cannot replace their own bundle, and Mac App Store apps are updated by the App Store.

### Will users have to grant permissions again after an update?

For ad-hoc signed apps, possibly. macOS ties privacy permissions (Accessibility, Screen Recording, Microphone…) to the app's code signature, and an ad-hoc signature changes with every build, so the system may ask again after an update. Apps signed with a Developer ID keep their permissions.

## Security model

What is verified before the installed app is touched:

1. The asset URL and every redirect are HTTPS on `github.com` or `*.githubusercontent.com`.
2. The downloaded file's sha256 equals the `digest` the GitHub API reports for that asset. Releases without a digest are refused, not skipped.
3. Zip entries contain no absolute paths or `..`; after extraction the app and its executable are not symlinks, resolve inside the work folder, and contain no symlink leading outside the app.
4. Bundle identifier and version match, and the code signature is valid. For Developer ID signed apps the update must also satisfy the installed app's designated requirement, checked with `SecStaticCodeCheckValidity`, so a forged Team ID field is rejected.
5. The update can run here: its `LSMinimumSystemVersion` is not newer than this macOS and its executable has a slice for this CPU.

Before the release list is read, the repository is checked against the one seen on the first update check. The first check stores the repository's numeric GitHub ID in the app's `UserDefaults` (`GitHubReleaseUpdater.repositoryID.<owner/name>`); later checks stop with an error if `owner/name` now belongs to a repository with another ID, for example one created by someone else after the owner renamed or deleted the account. A renamed repository keeps its ID, so updates continue through GitHub's redirect. This costs one extra API request per check and needs no setup.

What it does **not** protect against: for ad-hoc signed apps, someone who controls your GitHub account (or a token with write access to releases) can publish a malicious release with a valid digest. That is the same trust you already place in GitHub when users download your app the first time. Developer ID apps are also protected by the designated-requirement check, so an attacker would need your signing certificate too. Protect the account with 2FA and limit tokens that can publish releases.

The repository ID check is trust on first use: it cannot help if the name was already taken over before an installed copy first checked for updates, or after the app's preferences are deleted. A transferred repository keeps its ID, so whoever you transfer it to can publish updates.

Limitations:

- The app is not test-launched before the swap, and there is no automatic rollback. If a release crashes on launch, publish a fixed one; the old copy is not kept.
- `ditto` extracts the archive; file modes and extended attributes beyond what is checked above are left as they are in the zip.

Not supported: sandboxed apps (they cannot replace their own bundle) and apps installed somewhere the user cannot write to. Apps running from App Translocation get a clear error asking the user to move the app to Applications.

## Using it with AI coding assistants

The repository includes [`llms.txt`](llms.txt), a compact description of the API and release rules written for Claude, ChatGPT, Copilot, Cursor and similar tools. Point your assistant at it, for example:

> Add auto-update to my macOS app with https://github.com/m40Jc001/GitHubReleaseUpdater. Read its llms.txt first.

## Example

[`Examples/MenuBarDemo`](Examples/MenuBarDemo) is a complete menu bar app. `./build-app.sh 1.0.0` builds an ad-hoc signed `MenuBarDemo.app` and the release zip.

[`Examples/SwiftUIDemo`](Examples/SwiftUIDemo) is the same for a SwiftUI app with a regular window: `UpdateController` lives in an `NSApplicationDelegateAdaptor`, "Check for Updates…" sits in the app menu, and a small `ObservableObject` wrapper shows the live update state and the automatic-check toggle.

## Used by

- [GUI4OCRMyPDF](https://github.com/pddd/GUI4OCRMyPDF): a SwiftUI front end for OCRmyPDF (auto-update added by [@eduardomozart](https://github.com/eduardomozart))

Shipping GitHubReleaseUpdater in your app? Open a pull request to add it here.

## Requirements

- macOS 12 or later
- Swift 5.9 or later (Xcode 15+)
- The app's executable is a Mach-O binary (any Swift, Objective-C, Electron or Tauri app)
- A public GitHub repository (the unauthenticated API allows 60 requests per hour per IP; one daily check uses one request per 100 releases)

## Contributing

Issues and pull requests are welcome. Run `swift test` before sending a change; the tests build real zips and ad-hoc signed apps, so they need macOS. See [CONTRIBUTING.md](CONTRIBUTING.md). Questions and "I added it to my app" posts go to [Discussions](https://github.com/m40Jc001/GitHubReleaseUpdater/discussions); security problems to a [private report](SECURITY.md).

If this package saved you from writing your own updater, a ⭐ helps other people find it.

## License

MIT. See [LICENSE](LICENSE).

This is an independent open-source project. It is not affiliated with or endorsed by GitHub, Inc. or Apple Inc.; GitHub, macOS and Mac App Store are trademarks of their respective owners.
