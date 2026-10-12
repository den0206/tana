# Progress (temporary)

> 一時的な進捗メモ。v0.1 完成時、または内容を `design.md` / `docs/FEASIBILITY.md` に移した時点で削除する。

最終更新: 2026-10-12

## 2026-10-12 修正

- 根拠不足の `.tmp/git-*` Safeと未参照daemon releaseのReviewをUnknownに変更。通常のSafe Cleanupについて、現在のProviderに削除許可対象はない。
- Claudeの共有subagent memory、task、attachment、paste履歴を明示分類・保護。session metadata・plans・legacy stateの用途説明を修正。
- Overviewの完了表示は、保持している全Agentの結果から判定し、過去の未完了・取消を維持する。
- CleanupPlanは全体で500 unit / 10,000 entry / accounting上4MiBに制限。上限超過は除外件数に含める。
- 以下の2026-10-07時点の実データ集計と実装表は履歴。Safe / Reviewの記述はこの修正で失効する。

## 会話履歴の手動整理

- Claude / Codexの会話本体を初期選択OFFで提示し、Agent終了・履歴喪失・参照影響・一覧残存の手動確認後にゴミ箱へ移動する。
- 「整理：会話履歴」は通常のSafe Cleanupとは別操作。関連file・DB・共有履歴は変更しない。
- 稼働lock検出・fingerprint変更・symlink・hard linkは拒否する。機械的な終了保証はなく、元の場所への復元後のAgent挙動は未検証。
- 永久削除・Direct版・外部CLIは追加していない。ゴミ箱を空にする操作はユーザーが行う。
- 検証: `swift test` 37件成功（6 suite、2026-10-12）。Sandbox設定のDebugアプリbuild成功。GUI・実Agentの一覧/再開/復元・実Trash移動は未確認。

## 現在地

v0.1（`design.md` §40、スコープ候補A）の実装中。
Scan・分類・表示と、Safe 対象の Cleanup（Trash 移動）まで実装した。
設計書・Core・アプリ・開発用 Skill はコミット済み。

## 実装済み

| 領域 | 内容 | 主なファイル |
|---|---|---|
| Build | F5（CodeLLDB）で Debug build と起動。`scripts/build-app.sh` | `.vscode/`, `scripts/` |
| Sandbox | entitlements、実際の home の取得、許可前の存在確認 | `app/Config/`, `Utilities/RealHome.swift` |
| フォルダ許可 | NSOpenPanel → security-scoped bookmark。誤ったフォルダは登録時にエラー（別 Agent のフォルダなら案内）。登録済みで認識できないフォルダは赤表示し、Scan から除外 | `Services/BookmarkStore.swift`, `App/AppModel.swift` |
| Scan | pull 型の `ScanSession`（batch 単位、autoreleasepool、キャンセル、件数上限） | `AgentSweepCore/Services/ScanService.swift` |
| Agent 単位の Scan | Agent ごとに Scan し、その Agent の結果だけを置き換える | `AppModel.startScan(agents:)` |
| 結果の保持 | 集計は全件。一覧は Agent × Safety ごとに上位500件 | `ScanResultStore.swift` |
| 分類 | Claude Code / Codex の path ルール。symlink は Protected。Codex の `.tmp/plugins`・`marketplaces`・`tmp/arg0`・`shell_snapshots` は Protected | `Providers/*.swift` |
| 稼働判定 | Codex の thread lock（`fcntl(F_GETLK)`）。Session と Session 関連が対象 | `ActivityProbe.swift`, `CodexProvider.swift` |
| Safe | `codex.git-staging.v1`（Codex `.tmp/git-*`。根拠は Codex のソース。更新から1時間未満は Unknown） | `CodexProvider.swift` |
| 画面 | Overview（Agent ごとの状態と Scan）、Agent 詳細（Can Be Removed / Check Before Removing / Not Verified Yet / Keep の4区分）、Inspector（縦並びで折り返し） | `Features/`, `Inspector/` |
| Cleanup | Safe のみ。Plan 作成時と移動直前に preflight（root、経路の symlink、fingerprint、ルールの一致、稼働）。directory 単位の移動（全 entry を検証、上限10,000件）。結果は Moved / Failed / Skipped / Not attempted。終了後にその Agent を再 Scan | `Services/CleanupService.swift`, `Features/Cleanup/` |

テスト: `AgentSweepCore` 30件（parameterizedな2ケースを含む）が成功（2026-10-12、`swift test`）。Debugアプリbuildも成功。

## 検証状況

| 項目 | 状態 | 記録 |
|---|---|---|
| Sandbox: 許可前の存在確認・一覧の拒否 | 確認済み | FEASIBILITY §5 |
| Sandbox: bookmark の再起動後の解決 | 確認済み | FEASIBILITY §5 |
| Sandbox: lock の照会 | 確認済み | FEASIBILITY §5 |
| Sandbox: `trashItem` による実際の移動 | 未確認 | アプリから Cleanup を1回実行して確認する |
| Sandbox: bookmark 失効時の再選択 | 未確認 | |
| Codex: lock がない thread = 書き込み終了か | 未確認（Agent を動かす検証が必要） | design §21 |
| Claude: 稼働の根拠 | 未確認。`~/.claude/sessions` は空で、lock に当たるものがない | design §21 |
| Codex 旧 daemon release を Trash に移した後の挙動 | 未確認（Agent を動かす検証が必要） | FEASIBILITY §1 |
| Trash から復元した後の Agent の挙動 | 未確認 | design §42 |

## 実データでの分類結果（2026-10-07、集計のみ）

- Claude Code: 約344MB。Not Verified Yet 約251MB（session 関連）、Keep 約92MB。Safe・Review はなし。
- Codex: Safe は `.tmp/git-*` 約1,350件（合計約28KB）。Review は旧 daemon release 約1.55GB。Unknown（not identified）は `cache` 約51MB など。

## 未実装（v0.1 の残り）

1. セッションの冒頭プレビュー（`MAX_PREVIEW_BYTES` 256KB、操作したときだけ）
2. Cleanup History（集計のみ、直近100回、手動で消去）
3. Filters（今は4区分のタイルで代用）
4. 署名済み Sandbox build での resource 上限の再測定（`ResourceLimits` は暫定値）

## 次の候補

- Sandbox で Cleanup を実際に1回実行し、`trashItem` の動作と Finder からの復元を確認する。
- Codex の旧 daemon release を検証し、Review の Cleanup 対象に加える（容量面で最も効果が大きい）。
## メモ

- 誤って Codex 用に登録した `~/.cargo` は、Settings または Overview の Remove で削除する。
- 古い container `~/Library/Containers/dev.agentsweep.AgentSweep`（空）が残っている。
- `app/AgentSweepCore/.build`・`.swiftpm` は build の生成物。
