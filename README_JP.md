<p align="center"><img src="app/Tana/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="tana"></p>

<h1>tana <small>(Agent Cleaner)</small></h1>

[![macOS checks](https://github.com/den0206/tana/actions/workflows/macos.yml/badge.svg)](https://github.com/den0206/tana/actions/workflows/macos.yml)
[![Release](https://github.com/den0206/tana/actions/workflows/release.yml/badge.svg)](https://github.com/den0206/tana/actions/workflows/release.yml)

[English](README.md) | **日本語**

Claude Code / Codex / Cursor がMacに保存するデータを調査・整理するアプリです。ストレージ使用量や会話を確認し、整理対象をゴミ箱へ移動できます。最近移動した項目はアプリから復元できます。

<p align="center">
  <img src="media/tana-demo.gif" width="720" alt="tanaの操作デモ">
</p>

## 必要環境

macOS 26.0 以降。公式CIで生成する配布物はApple Silicon向けです。

Development: Xcode 27 / Swift 6.4 (`.swift-version`: `6.4.0`).

## インストール

配布準備中です。公開後は [GitHub Releases](https://github.com/den0206/tana/releases) から `Tana-X.Y.Z.dmg` を取得し、`Tana.app` を `/Applications` に移動します。Mac App Storeでの配布も予定しています。

## 機能

- Agent・分類ごとのストレージ使用量
- 会話のプレビューとファイル詳細
- 利用中のデータを確認し、整理対象をレビュー
- ゴミ箱への移動と、既存ファイルを上書きしない復元
- 英語・日本語の画面

## プライバシーと安全性

App Sandboxを使い、アクセスするAgentフォルダをユーザーが選択します。ゴミ箱への移動前に、対象の確認と安全性の再検証を行います。Agentの設定やデータベースは保護対象です。会話のプレビューはメモリ内に保持します。復元記録にはファイルパスを保存します。保存期間やリソース上限は [design.md](design.md) を参照してください。

tanaへの改名に伴いBundle IDが変わります。旧アプリのフォルダアクセス許可と整理・復元記録は引き継がれないため、tanaでAgentフォルダを選び直してください。旧アプリの保存データとゴミ箱内の項目は残ります。以前に移動した項目は旧アプリまたはFinderから復元してください。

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

`release/Ver_X.Y.Z` をpushすると、テスト、DMGの署名・公証、Mac App Store用パッケージのアップロード、このリポジトリへの `vX.Y.Z` の公開を行います。App Storeの審査提出は手動です。事前にSecretsの設定と配布前確認を済ませてください。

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

## 開発状況

v0.1を開発中です。配布用署名、配布版でのSandbox動作、一部のGUI操作は未検証です。[進捗](docs/PROGRESS.md) を参照してください。
