<p align="center"><img src="app/AgentSweep/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Agent Sweep"></p>

# Agent Sweep

[![macOS checks](https://github.com/den0206/agent-sweep/actions/workflows/macos.yml/badge.svg)](https://github.com/den0206/agent-sweep/actions/workflows/macos.yml)
[![Release](https://github.com/den0206/agent-sweep/actions/workflows/release.yml/badge.svg)](https://github.com/den0206/agent-sweep/actions/workflows/release.yml)

**English** | [日本語](README_JP.md)

Inspect and clean up local Claude Code / Codex data on macOS. Review storage usage and conversations, move eligible items to Trash, and restore recently moved items.

## Requirements

macOS 26.0 or later; official CI builds target Apple Silicon.

Development: Xcode 27 / Swift 6.4 (`.swift-version`: `6.4.0`).

## Install

Distribution is being prepared. Once published, download `AgentSweep-X.Y.Z.dmg` from [GitHub Releases](https://github.com/den0206/agent-sweep/releases) and move `AgentSweep.app` to `/Applications`. Mac App Store distribution is also planned.

## Features

- Storage usage by agent and category
- Conversation previews and file details
- Cleanup review with activity checks
- Move to Trash and restore without overwriting existing files
- English and Japanese interface

## Privacy and safety

The app uses App Sandbox and asks you to select agent folders. Cleanup requires review and validation before moving files to Trash. Agent configuration and database files are protected. Conversation previews stay in memory. Restore records contain file paths; see [design.md](design.md) for retention and resource limits.

## Development

```bash
swift test --package-path app/AgentSweepCore
python3 scripts/check-localizations.py
CONFIG=debug bash scripts/build-app.sh
open .build/debug/AgentSweep.app
```

VS Code / Cursor: install CodeLLDB, select **Run Agent Sweep Debug.app**, then press **F5**.

| | Release | Debug |
|---|---|---|
| Display name | Agent Sweep | Agent Sweep Debug |
| Bundle ID | `dev.agentsweep.AgentSweep` | `dev.agentsweep.AgentSweep.debug` |
| Bundle | `.build/release/AgentSweep.app` | `.build/debug/AgentSweep.app` |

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
app/AgentSweep/          SwiftUI macOS app
app/AgentSweepCore/      Swift package and core tests
app/Config/             Sandbox entitlements
scripts/                Build, validation, packaging
.github/workflows/      CI and release
.vscode/                Debug configuration
docs/                   Development and release guides
```

## Status

Version 0.1 is in development. Distribution signing, release Sandbox behavior, and remaining GUI checks are not yet verified. See [progress](docs/PROGRESS.md).
