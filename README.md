<p align="center"><img src="app/Tana/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="tana"></p>

<h1>tana <small>(Agent Cleaner)</small></h1>

[![macOS checks](https://github.com/den0206/tana/actions/workflows/macos.yml/badge.svg)](https://github.com/den0206/tana/actions/workflows/macos.yml)
[![Release](https://github.com/den0206/tana/actions/workflows/release.yml/badge.svg)](https://github.com/den0206/tana/actions/workflows/release.yml)

**English** | [日本語](README_JP.md)

Inspect and clean up local Claude Code / Codex / Cursor data on macOS. Review storage usage and conversations, move eligible items to Trash, and restore recently moved items.

<p align="center">
  <img src="media/tana-demo.gif" width="720" alt="tana demo">
</p>

## Requirements

macOS 26.0 or later; official CI builds target Apple Silicon.

Development: Xcode 27 / Swift 6.4 (`.swift-version`: `6.4.0`).

## Install

Distribution is being prepared. Once published, download `Tana-X.Y.Z.dmg` from [GitHub Releases](https://github.com/den0206/tana/releases) and move `Tana.app` to `/Applications`. Mac App Store distribution is also planned.

## Features

- Storage usage by agent and category
- Conversation previews and file details
- Cleanup review with activity checks
- Move to Trash and restore without overwriting existing files
- English and Japanese interface

## Privacy and safety

The app uses App Sandbox and asks you to select agent folders. Cleanup requires review and validation before moving files to Trash. Agent configuration and database files are protected. Conversation previews stay in memory. Restore records contain file paths; see [design.md](design.md) for retention and resource limits.

The rename to tana changes the Bundle ID. Existing folder permissions and cleanup/restore records are not transferred from the previous app container; select agent folders again in tana. Existing data and items in Trash are left in place. Restore older items with the previous app or Finder.

## Development

```bash
swift test --package-path app/TanaCore
python3 scripts/check-localizations.py
CONFIG=debug bash scripts/build-app.sh
open .build/debug/Tana.app
```

VS Code / Cursor: install CodeLLDB, select **Run tana Debug.app**, then press **F5**.

| | Release | Debug |
|---|---|---|
| Display name | tana | tana Debug |
| Bundle ID | `com.den0206.tana` | `com.den0206.tana.debug` |
| Bundle | `.build/release/Tana.app` | `.build/debug/Tana.app` |

[Development Guide](docs/DEVELOPMENT.md)

## Release

```bash
CONFIG=release bash scripts/build-app.sh
```

Push `release/Ver_X.Y.Z` to run tests, sign and notarize a DMG, upload a Mac App Store package, and publish `vX.Y.Z` in this repository. App Store review submission is manual. Configure secrets and complete release checks first.

[Release Guide](docs/RELEASE.md) · [App Store Readiness](docs/APP_STORE.md) · [Changelog](CHANGELOG.md)

## Documentation

- [Technical design](design.md)
- [Feasibility / Sandbox verification](docs/FEASIBILITY.md)
- [UI design](docs/UI_REDESIGN.md)

## Project layout

```text
app/Tana/               SwiftUI macOS app
app/TanaCore/           Swift package and core tests
app/Config/             Sandbox entitlements
scripts/                Build, validation, packaging
.github/workflows/      CI and release
.vscode/                Debug configuration
docs/                   Development and release guides
```

## Status

Version 0.1 is in development. Distribution signing, release Sandbox behavior, and remaining GUI checks are not yet verified. See [progress](docs/PROGRESS.md).
