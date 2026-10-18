# Progress (temporary)

> 一時的な進捗メモ。v0.1 完成時、または内容を `design.md` / `docs/FEASIBILITY.md` に移した時点で削除する。

最終更新: 2026-10-18

## 現在地

v0.1.0 の配布準備中（CHANGELOG 反映済み）。Scan・分類・表示、4関門の安全モデル（`design.md` §48）による Cleanup、アプリからの復元、オンボーディング、日英対応、署名・公証・App Store アップロードの CI まで実装した。
macOS CIで Core 全テストと署名なしSwiftUI Debug buildを検証する。過去の署名済みSandbox Debug build検証は `FEASIBILITY.md` を参照。UI の仕様は `UI_REDESIGN.md`。

## 実装済み

| 領域 | 内容 | 主なファイル |
|---|---|---|
| Build | F5（CodeLLDB）で Debug build と起動。`scripts/build-app.sh` | `.vscode/`, `scripts/` |
| Sandbox / フォルダ許可 | entitlements、実 home の取得、security-scoped bookmark（stale は検証のうえ自動で作り直す）、誤ったフォルダの拒否 | `Services/BookmarkStore.swift`, `Utilities/RealHome.swift` |
| Scan | pull 型の `ScanSession`（batch、autoreleasepool、取消、件数上限）。Agent 単位で結果を置き換える | `Services/ScanService.swift` |
| 分類 | Claude Code / Codex の path ルール。symlink は Protected。本体のない関連 file は孤立として Safe | `Providers/*.swift` |
| 静止判定 | 会話と未確認 file は24時間、Safe 項目は7日変更がなければ対象。Codex の lock 保持中・照会不能は In Use | `Providers/AgentProvider.swift`, `Security/ActivityProbe.swift` |
| セッション情報 | 会話本体の先頭を上限つきで読み、project の場所と最初の発言の冒頭（120文字）を抽出。メモリ内のみ | `Services/SessionHead.swift` |
| 集計 | 全件を集計。一覧は Agent × 区分ごとに上位500件。会話単位の集計（会話全体の区分で数える） | `Services/ScanResultStore.swift` |
| Cleanup | Safe 項目、会話単位（本体 + 専用関連フォルダ）、ユーザーが確認した未確認 file。Plan 時と移動直前に同じ検証。単位内の1件でも落ちれば単位ごと移動しない | `Services/CleanupService.swift`, `Services/CleanupBatchSession.swift` |
| 復元 | 移動先を記録（path と Agent フォルダの device/inode のみ・直近20回・30日）し、単位ごとに元へ戻す。上書きしない。フォルダを削除して追加し直しても照合できる | `Services/RestoreStore.swift`, `Features/Cleanup/RecentlyMovedView.swift` |
| Cleanup History | Agent ごとの件数・容量・区分別の集計のみ。直近100件・256KiB、schema version 付き、手動で消去 | `Services/CleanupHistory.swift`, `Features/Cleanup/CleanupHistoryView.swift` |
| 会話の閲覧 | 吹き出しから本文を開き、上限つきのページ単位で読む（Load More / Load to End）。左に Agent、右にユーザー。表示とメモリ内のみ | `Services/TranscriptReader.swift`, `Features/Agents/TranscriptView.swift` |
| オンボーディング | 初回のフォルダ許可とスキャン開始。サイドメニューから再表示 | `Features/Onboarding/` |
| 会話検索・HeatMap | 題名と project の場所で検索（メモリ内のみ）、日別容量の HeatMap | `Features/Agents/`, `Features/HeatMap/` |
| 配布 | `release/Ver_X.Y.Z` の push で署名・公証した DMG、App Store へのアップロード、CHANGELOG の反映 | `.github/workflows/release.yml`, `scripts/` |
| 画面 | Paper Lime の Overview（日数スライダー・フォルダ設定）、Agent（4タブ・会話吹き出し・ファイルツリー）、複数Agentの共通Review、Recently moved、詳細ポップオーバー | `Features/`, `Theme/` |

## Cleanup の対象

| 対象 | 区分 | 単位 |
|---|---|---|
| Codex 旧 daemon release（`current` と直前の1版を除く） | Safe | release フォルダ |
| Codex `.tmp/git-*`、`cache/`、`models_cache.json` | Safe | フォルダ / file |
| Claude `cache/`、`shell-snapshots/`、`debug/`、旧版の `todos/` `statsig/` `logs/` `image-cache/` | Safe | file |
| 本体のない関連 file | Safe | ID ごとのフォルダ |
| 会話（Claude / Codex） | Review、Agent 一覧は初期選択 OFF（Overview は日数で選択） | 本体 + 専用関連フォルダ |
| rule に当たらない file、Claude `telemetry/` `plans/` | Unknown。選択と確認があれば移動可 | file |

## 検証状況

| 項目 | 状態 | 記録 |
|---|---|---|
| Sandbox: 許可前の存在確認、bookmark の再起動後の解決、lock の照会 | 確認済み | FEASIBILITY §5 |
| Sandbox: `trashItem` による移動と復元（同一起動内・再起動後） | 確認済み（合成フォルダ、ad-hoc 署名） | FEASIBILITY 2026-10-12 |
| Codex: 旧 release を移動した状態での daemon の起動・再起動・更新確認 | 確認済み（0.162.1） | FEASIBILITY 2026-10-12 |
| Codex: 新版を実際に取得する更新 | 未確認 | |
| Codex: rollout がない thread の一覧・再開（§48 検証1） | 未確認。DB / index は更新しない | design §48 D4 |
| Claude: 放置した session への再入力、Trash から戻した会話の再開（§48 検証3・4） | 未確認 | |
| Sandbox: bookmark 失効時の自動更新と再選択、配布用署名の build | 未確認（自動更新は実装済み） | |
| 画面: Overview、Agent 画面の4タブ、確認シートの確認段階、空の Recently moved | 確認済み（署名なし Debug build、実データ） | |
| 画面: 会話の閲覧（ページ送り・折りたたみ・変更検知の表示） | 未操作。Core のページ送りはテストのみ | |
| 画面: 確認シートの実行・Stop・部分失敗、復元、未確認 file のリスク確認、スキャン中・途中終了の表示 | 未操作 | |

## 実データでの見込み（2026-10-12、読み取り専用の Plan）

- Claude Code: 会話 96件・209MB。Safe は `cache/` の2件・0.3MB。
- Codex: 会話 238件・489MB、旧 release 3版・約1,003MB、`.tmp/git-*` 458件。
- cache 類は毎日書き換わるため、利用中の環境ではほぼ In Use になる。

## 未実装（v0.1 の残り）

なし。resource 上限は2026-10-18に Sandbox build で再計測し確定（FEASIBILITY §4）。

## メモ

- 空の `session-env/<id>` フォルダは Scan に現れないため残る（容量は0）。
- `.tmp/git-*` は `HEAD` 以外の file があれば拒否するが、`HEAD` の内容と空フォルダの名前は検査していない。
- 一覧に出る file は区分ごとに容量の大きい500件まで。漏れた分は合計にだけ含まれる。
