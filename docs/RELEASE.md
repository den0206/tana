# Release Guide

[参照リポジトリ](https://github.com/den0206/ai-m-thinking) と同じく、`release/Ver_X.Y.Z` ブランチから、このリポジトリのGitHub ReleasesとMac App Store Connectへ配布します。Release専用リポジトリは使いません。App Storeの審査提出は手動です。

## 配布前の準備

- [App Store Readiness](APP_STORE.md) と [進捗](PROGRESS.md) の未検証項目を確認する。
- `CHANGELOG.md` の `[Unreleased]` に英語のリリースノートを書く。
- 下記SecretsをGitHub repository settingsに登録する。
- App Store Connectに `com.den0206.tana` のmacOSアプリを作成する。

Xkeysのアプリ `com.den0206.tana` にtanaのMac App Store用プロファイルを取り込む。鍵・証明書はチーム共通のものを選び、次の9項目を書き出す。

| Secret | 内容 |
|---|---|
| `APPLE_TEAM_ID` | Apple Developer Team ID |
| `BUILD_CERTIFICATE_BASE64` | Rebornと共通のDeveloper ID Applicationの .p12 |
| `P12_PASSWORD` | 上記 .p12の保存済みパスワード |
| `MAS_CERT_P12` | I-m-Thinkingと共通のApple Distribution＋Mac Installer Distributionの .p12（2027/10/03期限） |
| `MAS_CERT_PASSWORD` | 上記 .p12の保存済みパスワード |
| `BUILD_PROVISION_PROFILE_BASE64` | `com.den0206.tana` のMac App Store用プロファイル |
| `ASC_KEY_ID` | App Store Connect Team API key ID |
| `ASC_ISSUER_ID` | API issuer ID |
| `ASC_KEY_P8_BASE64` | Reborn・I-m-Thinkingと共通のTeam APIキーの .p8のbase64 |

Xkeysの「CI 用の Secret ファイルを作成…」で2つの .p12を選ぶ。Developer IDは既定の変数名のまま、App Store用の変数名を `MAS_CERT_P12`、そのパスワードを `MAS_CERT_PASSWORD` に変更して名前の重複を避ける。パスワードは両方とも非空が必要。2027/10/09期限のnandemo用証明書は、このプロファイルとは一致しないため選ばない。

.envは秘密鍵を含むためgitに追加せず、GitHubへの登録後に削除する。

```sh
gh secret set --repo den0206/tana --env-file '/保存先/Tana.ci-secrets.env'
```

両配布経路で `APPLE_TEAM_ID` を使う。一時KeychainのパスワードはCI内で生成する。署名用IDは指定Teamの証明書から用途別に1件ずつ検出し、0件・複数件なら停止する。プロファイルのTeam・Bundle ID・期限・Apple Distributionとの一致もビルド前に確認する。公証とApp StoreアップロードにはTeam APIキーを使用する。

旧 `MACOS_CERT_P12`・`MACOS_CERT_PASSWORD`・`MACOS_SIGN_IDENTITY`・`NOTARY_APPLE_ID`・`NOTARY_TEAM_ID`・`NOTARY_PASSWORD`・`MAS_SIGN_IDENTITY`・`MAS_INSTALLER_IDENTITY`・`MAS_PROVISIONING_PROFILE`・`ASC_KEY_P8` は新CIでは使わない。新CIの成功を確認してから削除する。`MAS_CERT_P12`・`MAS_CERT_PASSWORD`・`ASC_KEY_ID`・`ASC_ISSUER_ID` は引き続き必要。

## 実行

```bash
git switch -c release/Ver_0.1.0
git push origin release/Ver_0.1.0
```

1. ブランチ名・Secrets・既存タグ・CHANGELOGを確認。
2. 翻訳チェックとSwift Coreテスト。
3. 一時Keychainへ証明書をimport。
4. Developer ID署名とHardened Runtimeを有効にしたRelease appを生成。
5. appを公証し、ticketをstaple、署名とGatekeeperを検証。
6. appとApplicationsリンクを含むDMGを生成し、署名・公証・staple。
7. Mac App Store用archiveを作成し、Xcodeで署名済みpkgをexport。
8. pkgをApp Store Connectへアップロード。
9. `vX.Y.Z` のGitHub ReleaseにDMGとCHANGELOGのノートを添付。
10. mainの `CHANGELOG.md` で `[Unreleased]` を `## [X.Y.Z] - YYYY-MM-DD` へ移し、`[skip ci]` 付きでmainへ自動コミット。
11. App Store Connectで処理完了を確認し、ビルド・掲載情報を選択して手動で審査へ提出。

公開DMGはApple Silicon向けです。App Sandboxは両方の配布経路で有効です。GitHub Releasesの閲覧範囲はリポジトリの公開設定に従います。

## バージョンと再実行

アプリのバージョンはブランチの `X.Y.Z`、ビルド番号は `run_number.run_attempt` です。既存の `vX.Y.Z` は上書きしません。公開後の修正は新しいpatch versionを使います。公開前に失敗した場合はworkflow全体を再実行できますが、App Storeへのアップロード済みビルドは残り、再実行では新しいビルド番号になります。

リリースノートは `[Unreleased]` に手で書き、CIが `scripts/release-changelog.py` で切り出す。GitHub Releaseの本文は公開するブランチの `[Unreleased]`、mainへの反映は公開時点のmainの `[Unreleased]` を使う。release ブランチを切った後にmainへ項目を足すと、その項目も今回の版に移るため、公開が済むまで足さない。mainへのpushに失敗した場合は、ローカルで `python3 scripts/release-changelog.py cut X.Y.Z YYYY-MM-DD` を実行してコミットする。同じ版は二度移さない。App Storeの「新機能」は自動入力しないため、2回目以降の版で手入力する。

## ローカル確認

```bash
SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
MARKETING_VERSION=0.1.0 BUILD_NUMBER=1 CONFIG=release bash scripts/build-app.sh
bash scripts/make-dmg.sh .build/release/Tana.app .build/Tana-0.1.0.dmg
codesign --verify --strict .build/release/Tana.app
```

ローカルの既定buildはad-hoc署名で、公証しません。公開配布にはRelease workflowを使用します。

App Storeパッケージだけを生成する場合は、`MAS_TEAM_ID` に `APPLE_TEAM_ID` と同じ値を設定し、`MAS_SIGN_IDENTITY` と `MAS_INSTALLER_IDENTITY` に各証明書の署名名、`MARKETING_VERSION`、`BUILD_NUMBER`、profileのファイルパスを示す `PROVISIONING_PROFILE` を設定し、`bash scripts/build-appstore.sh` を実行します。出力は `.build/appstore/export/` です。このスクリプト単体ではアップロードしません。
