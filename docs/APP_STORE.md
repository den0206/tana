# App Store Readiness

配布前の確認項目です。完了状況の実測記録は [FEASIBILITY.md](FEASIBILITY.md) と [PROGRESS.md](PROGRESS.md) を参照してください。

- `com.den0206.tana` のApp ID、App Store Connectレコード、署名証明書、profileを準備。
- 配布用署名でSandbox・フォルダ選択・bookmarkの再解決と失効時の再選択を確認。
- 実データでCleanup・キャンセル・部分失敗・再起動後の復元を確認。検証には復元可能なデータを使用。
- 使用中・確認不能・保護対象のデータが移動されないことを確認。
- 会話プレビューと大量データでのリソース上限を確認。（スキャンは2026-10-18にSandbox buildで確認済み。FEASIBILITY §4）
- Privacy manifest、App Privacy、サポートURL、プライバシーポリシー、スクリーンショット、説明、審査向けフォルダ許可手順を準備。
- 配布条件・ライセンスを決定。現在このリポジトリにLICENSEはありません。
- App Store Connectでアップロード済みビルドの処理完了を確認し、バージョンへ紐付けて審査へ提出。

DMGとApp Store版は同じRelease Bundle IDを使います。両方を同時にインストールする運用は想定せず、利用者には一方を選んでもらいます。

## 公開サイト・提出用URL

既存のFirebase Hostingプロジェクト `nademo-site` を共用する。原本は
[`secondary-simulator/site/tana/`](https://github.com/den0206/secondary-simulator/tree/main/site/tana)
で管理し、このリポジトリにはコピーを置かない。日本語と英語の内容を揃えて更新する。

2026-10-15: 日英8ページを作成済み。全ページのローカルリンク、390px・1200px幅での
表示、ヘルプメニューを含むDebugビルドと日本語翻訳を確認済み。
ユーザーによるFirebaseへの公開後、日英全8ページとCSS・アイコンのHTTPS 200、
原本との内容一致、言語切替を含む内部リンク10件の応答を確認済み。
既存nademoの紹介・サポート・プライバシー・規約・QR案内、`app-ads.txt`、
Universal Links設定もHTTPS 200と原本との一致を確認済み。以下を提出用URLとして使用できる。

| App Store Connectの項目 | 日本語 | English |
| --- | --- | --- |
| マーケティングURL | https://nademo-site.web.app/tana/ | https://nademo-site.web.app/tana/en/ |
| サポートURL | https://nademo-site.web.app/tana/support.html | https://nademo-site.web.app/tana/en/support.html |
| プライバシーポリシーURL | https://nademo-site.web.app/tana/privacy.html | https://nademo-site.web.app/tana/en/privacy.html |
| 利用規約（サイト内の案内） | https://nademo-site.web.app/tana/terms.html | https://nademo-site.web.app/tana/en/terms.html |

提供者の表記は「tanaの開発者」、問い合わせ先は `mac.pop@icloud.com`。
アプリの「ヘルプ」メニューからサポート、プライバシーポリシー、利用規約を開ける。
リンク先の言語はアプリの言語に合わせる。

App Privacyは、現行のアプリ実装とPrivacy manifestに基づき「データを収集しない」で
回答する想定。アプリ外へ送信しないローカルのフォルダ許可、整理履歴、復元記録と、
Web配信や任意の問い合わせメールで扱う情報を区別する。SDKや通信機能を追加した場合は
ポリシー・manifest・App Privacyの回答を一緒に見直す。提出前に実際のビルドと回答を照合する。

公開時は原本リポジトリで `firebase deploy --only hosting --project nademo-site` を実行する。
Firebaseへの自動デプロイは設定されていないため、GitHubへのpushだけではFirebaseに反映されない。
この操作はサイト全体を公開するため、最新の原本を使い、nademoのページ、`app-ads.txt`、
`/.well-known/apple-app-site-association` が保たれることを確認する。
公開後に全8ページのHTTPS応答、言語切替、問い合わせ先を確認してから提出用URLとして登録する。
App Store公開前の紹介ページには、利用できないダウンロードリンクを置かない。

## 掲載情報の反映

掲載文・キーワード・URL・著作権・審査用メモ・年齢制限の回答（`age_rating.json`）は `appstore/` で管理し、App Store Connect APIで反映する。
「このバージョンの新機能」は `appstore/<locale>/whats_new.txt` に書く。最初の版にはこの欄がないため、空なら送らない。版を上げるたびに書き直す。
名前・サブタイトル・プロモーション用テキスト・説明は文字数、キーワードは100バイトまでを反映前に確認する。

```sh
bash scripts/appstore-metadata.sh          # appstore/ → App Store Connect
bash scripts/appstore-metadata.sh --pull   # App Store Connect → appstore/（読み取りのみ）
```

バージョンを省略すると編集中のバージョンを使う（`--pull` はなければ最新）。
新しいバージョンを作った直後など、編集中のバージョンの番号を変える場合だけ `X.Y.Z` を付ける。

App Store Connectの画面で直した場合は `--pull` で取り込み、`git diff` を確認してコミットする。

`ASC_KEY_ID`・`ASC_ISSUER_ID` は環境変数か `.secret`、`.p8` は `ASC_KEY_P8`（パス）、環境変数か `.secret` の `ASC_KEY_P8_BASE64`、
`~/.appstoreconnect/private_keys`・`~/Downloads` の `AuthKey_<id>.p8` の順に使う。XkeysのCI用.envは `set -a; source <.env>; set +a` で読み込める。
審査の連絡先は更新のたびに必須のため、保存済みの値を送り直す。`.secret` の `REVIEW_FIRST_NAME`・`REVIEW_LAST_NAME`・`REVIEW_PHONE`（+81形式）・`REVIEW_EMAIL` があればそれを優先する。
カテゴリ（`primary_category.txt`・`secondary_category.txt` のID）と第三者コンテンツなしの申告も設定する。
スクリーンショット、App Privacy（データを収集しない）、価格・配信地域、審査提出は画面で行う。
輸出コンプライアンスはInfo.plistの `ITSAppUsesNonExemptEncryption = NO`（標準の暗号化のみ）で申告する。

## tana rename

The release Bundle ID is `com.den0206.tana` (Debug: `com.den0206.tana.debug`). Register the new App ID, create a matching provisioning profile, and update the App Store Connect app record and release credentials before distribution. The previous app container is not migrated automatically.
