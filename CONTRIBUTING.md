# Contributing

Thanks for helping. Bug reports, questions and pull requests are all welcome.

## Questions and ideas

Use [Discussions](https://github.com/m40Jc001/GitHubReleaseUpdater/discussions) for "how do I…" questions and ideas that aren't a concrete bug yet. If you integrated the package into an app, feel free to post it under *Show and tell*.

## Reporting a bug

Open an issue with the bug template. Most update failures are release-shaped, so please include the output of:

```sh
swift run updater-doctor --repo OWNER/NAME --asset YourApp.zip --bundle-id com.you.YourApp --download
```

Security problems go through a [private report](https://github.com/m40Jc001/GitHubReleaseUpdater/security/advisories/new), not a public issue. See [SECURITY.md](SECURITY.md).

## Making a change

1. Fork, branch from `main`.
2. `swift build` and `swift test` must pass. The tests build real zips and ad-hoc signed apps, so they need macOS with Xcode 15 or later.
3. Add or update tests for behavior changes. Anything touching download, extraction or signature checks needs a test that fails without the change.
4. Keep the public API small; new options should have a sensible default so existing integrations keep working.
5. Update `README.md`, `README.zh-CN.md`, `llms.txt` and `CHANGELOG.md` when user-visible behavior changes.

CI runs the same build and tests on every pull request.

## Translations

UI strings live in `Sources/GitHubReleaseUpdaterUI/UpdaterStrings.swift`. A pull request adding a language preset is very welcome.

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE) and that you will follow the [Code of Conduct](CODE_OF_CONDUCT.md).
