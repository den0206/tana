<p align="center"><img src="app/AgentSweep/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Agent Sweep"></p>

# Agent Sweep

[![macOS checks](https://github.com/den0206/agent-sweep/actions/workflows/macos.yml/badge.svg)](https://github.com/den0206/agent-sweep/actions/workflows/macos.yml)
[![Release](https://github.com/den0206/agent-sweep/actions/workflows/release.yml/badge.svg)](https://github.com/den0206/agent-sweep/actions/workflows/release.yml)

[English](README.md) | **日本語**

Claude Code / Codex がMacに保存するデータを調査・整理するアプリです。ストレージ使用量や会話を確認し、整理対象をゴミ箱へ移動できます。最近移動した項目はアプリから復元できます。

## 必要環境

macOS 26.0 以降。公式CIで生成する配布物はApple Silicon向けです。

Development: Xcode 27 / Swift 6.4 (`.swift-version`: `6.4.0`).

## インストール

配布準備中です。公開後は [GitHub Releases](https://github.com/den0206/agent-sweep/releases) から `AgentSweep-X.Y.Z.dmg` を取得し、`AgentSweep.app` を `/Applications` に移動します。Mac App Storeでの配布も予定しています。

## 機能

- Agent・分類ごとのストレージ使用量
- 会話のプレビューとファイル詳細
- 利用中のデータを確認し、整理対象をレビュー
- ゴミ箱への移動と、既存ファイルを上書きしない復元
- 英語・日本語の画面

## プライバシーと安全性

App Sandboxを使い、アクセスするAgentフォルダをユーザーが選択します。ゴミ箱への移動前に、対象の確認と安全性の再検証を行います。Agentの設定やデータベースは保護対象です。会話のプレビューはメモリ内に保持します。復元記録にはファイルパスを保存します。保存期間やリソース上限は [design.md](design.md) を参照してください。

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

`release/Ver_X.Y.Z` をpushすると、テスト、DMGの署名・公証、Mac App Store用パッケージのアップロード、このリポジトリへの `vX.Y.Z` の公開を行います。App Storeの審査提出は手動です。事前にSecretsの設定と配布前確認を済ませてください。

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

## 開発状況

v0.1を開発中です。配布用署名、配布版でのSandbox動作、一部のGUI操作は未検証です。[進捗](docs/PROGRESS.md) を参照してください。
