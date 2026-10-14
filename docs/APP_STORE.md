# App Store Readiness

配布前の確認項目です。完了状況の実測記録は [FEASIBILITY.md](FEASIBILITY.md) と [PROGRESS.md](PROGRESS.md) を参照してください。

- `dev.den0206.tana` のApp ID、App Store Connectレコード、署名証明書、profileを準備。
- 配布用署名でSandbox・フォルダ選択・bookmarkの再解決と失効時の再選択を確認。
- 実データでCleanup・キャンセル・部分失敗・再起動後の復元を確認。検証には復元可能なデータを使用。
- 使用中・確認不能・保護対象のデータが移動されないことを確認。
- 会話プレビューと大量データでのリソース上限を確認。
- Privacy manifest、App Privacy、サポートURL、プライバシーポリシー、スクリーンショット、説明、審査向けフォルダ許可手順を準備。
- 配布条件・ライセンスを決定。現在このリポジトリにLICENSEはありません。
- App Store Connectでアップロード済みビルドの処理完了を確認し、バージョンへ紐付けて審査へ提出。

DMGとApp Store版は同じRelease Bundle IDを使います。両方を同時にインストールする運用は想定せず、利用者には一方を選んでもらいます。

## tana rename

The release Bundle ID is `dev.den0206.tana` (Debug: `dev.den0206.tana.debug`). Register the new App ID, create a matching provisioning profile, and update the App Store Connect app record and release credentials before distribution. The previous app container is not migrated automatically.
