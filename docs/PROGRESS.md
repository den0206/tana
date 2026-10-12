# Progress (temporary)

> 一時的な進捗メモ。v0.1 完成時、または内容を `design.md` / `docs/FEASIBILITY.md` に移した時点で削除する。

最終更新: 2026-10-12

## 現在地

v0.1 の実装中。Scan・分類・表示、4関門の安全モデル（`design.md` §48）による Cleanup、アプリからの復元まで実装した。
macOS CIで Core 全テストと署名なしSwiftUI Debug buildを検証する。最新結果はPRのチェックを参照。過去の署名済みSandbox Debug build検証は `FEASIBILITY.md` を参照。リデザイン後の画面操作は未確認。

## 実装済み

| 領域 | 内容 | 主なファイル |
|---|---|---|
| Build | F5（CodeLLDB）で Debug build と起動。`scripts/build-app.sh` | `.vscode/`, `scripts/` |
| Sandbox / フォルダ許可 | entitlements、実 home の取得、security-scoped bookmark、誤ったフォルダの拒否 | `Services/BookmarkStore.swift`, `Utilities/RealHome.swift` |
| Scan | pull 型の `ScanSession`（batch、autoreleasepool、取消、件数上限）。Agent 単位で結果を置き換える | `Services/ScanService.swift` |
| 分類 | Claude Code / Codex の path ルール。symlink は Protected。本体のない関連 file は孤立として Safe | `Providers/*.swift` |
| 静止判定 | 会話と未確認 file は24時間、Safe 項目は7日変更がなければ対象。Codex の lock 保持中・照会不能は In Use | `Providers/AgentProvider.swift`, `Security/ActivityProbe.swift` |
| セッション情報 | 会話本体の先頭を上限つきで読み、project の場所と最初の発言の冒頭（120文字）を抽出。メモリ内のみ | `Services/SessionHead.swift` |
| 集計 | 全件を集計。一覧は Agent × 区分ごとに上位500件。会話単位の集計（会話全体の区分で数える） | `Services/ScanResultStore.swift` |
| Cleanup | Safe 項目、会話単位（本体 + 専用関連フォルダ）、ユーザーが確認した未確認 file。Plan 時と移動直前に同じ検証。単位内の1件でも落ちれば単位ごと移動しない | `Services/CleanupService.swift`, `Services/CleanupBatchSession.swift` |
| 復元 | 移動先を記録（path のみ・直近20回・30日）し、単位ごとに元へ戻す。上書きしない | `Services/RestoreStore.swift`, `Features/Cleanup/RecentlyMovedView.swift` |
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
| Sandbox: bookmark 失効時の再選択、配布用署名の build | 未確認 | |
| 画面: 共通Review の確認・Stop・部分失敗、Recently moved、未確認 file の確認 | 未操作 | |

## 実データでの見込み（2026-10-12、読み取り専用の Plan）

- Claude Code: 会話 96件・209MB。Safe は `cache/` の2件・0.3MB。
- Codex: 会話 238件・489MB、旧 release 3版・約1,003MB、`.tmp/git-*` 458件。
- cache 類は毎日書き換わるため、利用中の環境ではほぼ In Use になる。

## 未実装（v0.1 の残り）

1. セッションの冒頭プレビュー（`MAX_PREVIEW_BYTES` 256KB、操作したときだけ）
2. Cleanup History（集計のみ、直近100回、手動で消去）
3. 署名済み Sandbox build での resource 上限の再測定（`ResourceLimits` は暫定値）
4. Codex のサブエージェント会話を親の会話の下にまとめる表示

## メモ

- 空の `session-env/<id>` フォルダは Scan に現れないため残る（容量は0）。
- `.tmp/git-*` は `HEAD` 以外の file があれば拒否するが、`HEAD` の内容と空フォルダの名前は検査していない。
- 一覧に出る file は区分ごとに容量の大きい500件まで。漏れた分は合計にだけ含まれる。

## UI リデザインの検証（2026-10-12）

- 旧 Settings / Inspector / Agent 別 Restore / 日数メニュー / HTML モックは置き換え後に削除。
- 仕様の正本は `UI_REDESIGN.md`。ネイティブ型検査とbuildはGitHubのmacOS runnerで成功。リデザイン後の描画・Sandbox操作の実機確認は未実行。
- Linux 上の Swift 6.2 で全 Swift ファイルを構文検査。Core の Linux 向け一時コピーで63テスト成功。Darwin→Glibc、statのfield、autoreleasepool、Trash API、ディレクトリURL比較、volume属性を一時コピーだけで置換。macOS固有のlock・volume判定4テストは除外し、原本のテストは削除・skipしていない。
- AppModel はOS APIをスタブ化した一時コピーで Swift 6 / MainActor の型検査を通過。これはAppKit / SwiftUIのネイティブ型検査ではない。
- `.github/workflows/macos.yml` で macOS 26 の Core 全テストと署名なしSwiftUI buildを実行。全67テスト・SwiftUI build成功（[CI](https://github.com/den0206/agent-sweep/actions/runs/38215044746)、macOS 26.6.2 / arm64）。Sandbox / 描画の実機確認は別途必要。

## タイトル取得状態と回帰テスト（2026-10-12）

- タイトルの取得済み・ユーザーテキストなし・読み取り上限・解析不能・未対応形式・読取不能を区別。会話一覧・詳細・確認シートで共通表示。
- 先頭1MiB・1record 64KiBの上限を厳密化。LF / CRLF・末尾改行なしを扱い、上限で切れたrecordを解析しない。symlink・FIFO等は開いて読まない。
- Codexでmetadataがない場合にも最初のユーザー発言を保持。取得状態は分類・静止期間・Cleanup可否には影響しない。
- 独自の合成データによる22回帰テストを追加。Unicode、破損、byte/record境界、読取不能、非通常file、繰り返しscan・取消、保持上限後の会話集計を検証。
- Linux向け一時コピーのタイトル関連27テスト（既存5＋追加22）と全42ファイルのSwift構文検査に成功。ネイティブの全テスト・SwiftUI buildはPRのmacOS CIで確認する。
