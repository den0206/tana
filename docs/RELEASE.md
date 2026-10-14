# Release Guide

[参照リポジトリ](https://github.com/den0206/ai-m-thinking) と同じく、`release/Ver_X.Y.Z` ブランチから、このリポジトリのGitHub ReleasesとMac App Store Connectへ配布します。Release専用リポジトリは使いません。App Storeの審査提出は手動です。

## 配布前の準備

- [App Store Readiness](APP_STORE.md) と [進捗](PROGRESS.md) の未検証項目を確認する。
- `CHANGELOG.md` の `[Unreleased]` に英語のリリースノートを書く。
- 下記SecretsをGitHub repository settingsに登録する。
- App Store Connectに `com.den0206.tana` のmacOSアプリを作成する。

| Secret | 内容 |
|---|---|
| `MACOS_CERT_P12` | Developer ID Application証明書・秘密鍵のp12をbase64化 |
| `MACOS_CERT_PASSWORD` | 上記p12のパスワード |
| `MACOS_SIGN_IDENTITY` | Developer ID Applicationの署名名 |
| `NOTARY_APPLE_ID` | 公証用Apple ID |
| `NOTARY_TEAM_ID` | 公証・Developer ID署名・App Store署名で共通のApple Developer Team ID |
| `NOTARY_PASSWORD` | Appleのアプリ用パスワード |
| `MAS_CERT_P12` | Apple DistributionとMac Installer Distributionの証明書・秘密鍵を含むp12のbase64 |
| `MAS_CERT_PASSWORD` | 上記p12のパスワード |
| `MAS_SIGN_IDENTITY` | Apple Distributionの署名名 |
| `MAS_INSTALLER_IDENTITY` | Mac Installer Distributionの署名名 |
| `MAS_PROVISIONING_PROFILE` | このBundle ID用Mac App Store Connect profileのbase64 |
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | API issuer ID |
| `ASC_KEY_P8` | API秘密鍵のp8ファイル本文 |

両方の配布経路で同じApple Developer Teamを使います。CIでは `NOTARY_TEAM_ID` を `TEAM_ID` と `MAS_TEAM_ID` に渡します。一時KeychainのパスワードはCI内でランダム生成するため、登録不要です。

証明書はKeychain Accessから秘密鍵込みで書き出します。署名名は `security find-identity -v -p codesigning` で確認します。証明書・profileの有効期限を確認し、別アプリのprofileを流用しないでください。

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
10. App Store Connectで処理完了を確認し、ビルド・掲載情報を選択して手動で審査へ提出。

公開DMGはApple Silicon向けです。App Sandboxは両方の配布経路で有効です。GitHub Releasesの閲覧範囲はリポジトリの公開設定に従います。

## バージョンと再実行

アプリのバージョンはブランチの `X.Y.Z`、ビルド番号は `run_number.run_attempt` です。既存の `vX.Y.Z` は上書きしません。公開後の修正は新しいpatch versionを使います。公開前に失敗した場合はworkflow全体を再実行できますが、App Storeへのアップロード済みビルドは残り、再実行では新しいビルド番号になります。

`CHANGELOG.md` はCIで変更・mainへ自動コミットしません。公開後に `[Unreleased]` の項目を `## [X.Y.Z] - YYYY-MM-DD` へ移して、次の変更のための空の `[Unreleased]` を残してください。

## ローカル確認

```bash
SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
MARKETING_VERSION=0.1.0 BUILD_NUMBER=1 CONFIG=release bash scripts/build-app.sh
bash scripts/make-dmg.sh .build/release/Tana.app .build/Tana-0.1.0.dmg
codesign --verify --strict .build/release/Tana.app
```

ローカルの既定buildはad-hoc署名で、公証しません。公開配布にはRelease workflowを使用します。

App Storeパッケージだけを生成する場合は、`MAS_TEAM_ID` に `NOTARY_TEAM_ID` と同じ値を設定し、Secrets表と同名の署名環境変数、`MARKETING_VERSION`、`BUILD_NUMBER`、profileのファイルパスを示す `PROVISIONING_PROFILE` を設定し、`bash scripts/build-appstore.sh` を実行します。出力は `.build/appstore/export/` です。このスクリプト単体ではアップロードしません。
