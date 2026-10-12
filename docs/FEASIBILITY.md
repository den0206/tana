# Feasibility Verification Record

`design.md` §45 の検証記録。session ID・project名・本文は記録せず、件数・容量・構造のみを残す。

## 2026-10-12 Safety correction

以下の調査記録にあるSafe / Review候補は、現在の削除許可を意味しない。

- Codex `.tmp/git-*` はUnknownへ変更。HEADのmtimeは作成時刻の目安にすぎず、1時間を超えるGit commandの終了を証明しない。任意内容のHEADと未知の空directoryも旧preflightを通るため、名前だけで用途・内容を保証できない。
- `current` 未参照のdaemon releaseはUnknownへ変更。旧版とは限らず、更新準備中の新版や実行中の旧daemonの利用を除外できない。
- 現在の同梱ProviderにはCleanupを許可するSafe ruleはない。Safe Cleanup engineはテスト専用Providerと隔離した疑似Trashで検証する。会話本体の手動整理は下記の別操作。
- CleanupPlanは暫定500 unit / 10,000 entry / accounting上4MiB。entryごとに256 byteとpathのUTF-8 byte数の2倍、unitにもpathと固定overheadを計上する。RSSの保証ではなく、Sandboxでの測定は未完了。
- Claudeのagent-memory・tasks・uploads・paste-cacheの用途を分類し、保護する。plans・session-env・shell-snapshots・todosは用途を表示し、削除許可はUnknownのままとする。

## Environment

| 項目 | 値 |
|---|---|
| 実施日 | 2026-10-07 |
| macOS | 26.7.1 (25G241) / arm64 |
| Xcode / Swift | Xcode 27.0 / Swift 6.4 |
| Claude Code | 2.1.292 |
| Codex CLI / app-server daemon | 0.160.1 |
| 実行形態 | 非Sandbox（Terminalから実行）。Sandbox build の検証は未実施 |
| 実データの扱い | `~/.claude` / `~/.codex` の metadata（path構造・size・mtime・lock状態）のみ。本文・認証ファイルは開いていない |

検証には一時的なSwift / Pythonコードを使った。lock照会（`fcntl(F_GETLK)`）、テスト用のlock保持、lstat付き列挙・集計、boundedなJSONL先頭読み取りの計測である。コードとsynthetic dataは検証後に削除した。

## Summary

| §45 項目 | 状態 | 要点 |
|---|---|---|
| Sandbox / access | 一部成立 | 許可前の存在確認は可能、一覧は不可（§6）。bookmark の流れは未確認 |
| Agent activity | 一部成立 | Codexは `thread-writer-locks` を副作用なく照会できる。lockのlifecycleと非daemon経路は未確認。Claudeは根拠候補のみ |
| Safe candidates | 要設計判断 | 大きなSafe候補はCodexのdirectory単位のデータで、§14の「regular file単位のみ」と衝突する |
| Session relationships | 成立（構造上） | Claude / Codexとも、本文を読まずにファイル名のIDで紐付けられる |
| Provider consistency | 未検証 | Agentを実行するテストは今回行わない |
| Concurrent changes | 未検証 | Cleanup実装のspikeが必要 |
| Resource bounds | 成立（条件付き） | `autoreleasepool` を必須にすればboundedにできる |
| Platform coverage | 未検証 | macOS 26.7.1 の非Sandboxのみ |

## 1. Storage Survey

### Codex (`~/.codex`, 約2.9GB / regular file 13,011件)

| path | 容量 | 件数 | 分類案 | 備考 |
|---|---|---|---|---|
| `packages/app-server-daemon/releases/<version>/` | 約1.9GB | 6 version | 現行以外はSafe候補 | `current` symlinkが参照する1versionを除く5versionで約1.55GB。各versionはdirectory（多数のfile） |
| `sessions/YYYY/MM/DD/rollout-<ts>-<thread-id>.jsonl` | 約551MB | 135 | Review | 30日超が38件。Codex側に自動削除はない |
| `.tmp/` | 約231MB | 11,840 | Unknown（要調査） | `marketplaces/`・`plugins/`（約226MB）と多数の `git-XXXXXX/` 一時clone |
| `logs_2.sqlite` / `thread_history_1.sqlite` | 各約98MB | - | Protected | DB本体。WAL / SHMを伴う |
| `cache/` | 約49MB | 9 | Safe候補（要確認） | hash名のJSON cache。同種の古い世代が残る（例: 約17MBの旧catalog） |
| `plugins/` | 約35MB | 606 | Protected | インストール済みplugin |
| その他 | 小 | - | Protected / Unknown | `config.toml`・`auth.json`・`hooks.json`・`*.backup`・`installation_id`・`state_5.sqlite` など |

### Claude Code (`~/.claude`, 約327MB / regular file 3,755件)

| path | 容量 | 件数 | 分類案 | 備考 |
|---|---|---|---|---|
| `projects/<encoded-cwd>/<session-id>.jsonl` | 約214MB | 92 | Review | 最大約70MB。30日超は0件（`cleanupPeriodDays` 既定30日の自動削除と一致） |
| `projects/<encoded-cwd>/<session-id>/subagents/` | 約4MB | 38 | Review（session専用） | `agent-<id>.jsonl` と付随JSON |
| `projects/<encoded-cwd>/<session-id>/tool-results/` | 約5MB | 51 | Review（session専用） | txt / 画像 |
| `projects/<encoded-cwd>/memory/` | 小 | 10 | Protected | project共有memory |
| `file-history/<session-id>/<hash>@v<n>` | 約14MB | 922 | Review（session専用） | |
| `plugins/` / `skills/` | 約87MB / 約8MB | - | Protected | |
| `paste-cache/`・`telemetry/`・`cache/` | 約3MB | - | Unknown / Safe候補 | 小さい |
| `ide/*.lock`・`daemon/control.key` | 小 | - | Protected（内容を開かない） | 接続用の秘密値を含む可能性がある |
| `~/.claude.json`（root外） | 約112KB | 1 | Protected | |

### 所見

- Claude の session は Agent 自身が30日で削除しており、本アプリで整理できるのは30日以内のsessionに限られる。
- 最大のSafe候補は Codex の旧 daemon release（約1.55GB）である。ただし directory 単位であり、§14 の「directory丸ごとのTrash移動はしない」と衝突する。regular file 単位で移動すると、壊れた release directory が残る。
- `.tmp/` は用途を確認できるまでUnknownとする。ただし次の2つは用途を確認した。
  - `.tmp/plugins`・`.tmp/marketplaces`（約205MB）は plugin 同期のソースであり、Protected とする。
  - `.tmp/git-*`（約1,350 directory、合計約28KB）は Safe とする。Codex の `codex-rs/core-plugins/src/git_policy.rs` が、git コマンド1回分の `GIT_DIR` として `git-` 接頭辞の TempDir を作り、終了時に削除する。中身は `HEAD` と空の `objects/`・`refs/` だけで、データを持たない。残っているのは途中終了で削除されなかったものと判断する。実行中のコマンドと衝突しないよう、`HEAD` の更新から1時間未満のものは Unknown とする。`HEAD` 以外の file があれば Unknown とする。Cleanup は directory 単位（§14 の rule 限定移動）で行う。
- 生成画像（`generated_images/<thread-id>/`）や Claude の `tool-results/` は、thread の成果物や会話から参照される出力で、再生成できない。そのため Safe ではなく、session 関連として Review（稼働を確認するまでは Unknown）とする。

## 2. Agent Activity

### Codex

- app-server daemon（`packages/app-server-daemon/releases/<v>/bin/codex`）が1日以上常駐していた。daemonの有無やprocessの不在は終了根拠にならない。
- 現在開いている rollout に書き込んでいたのは daemon だけだった。TUI と Cursor 拡張内の codex は SQLite を開いているだけだった。
- `thread-writer-locks/<thread-id>.lock`（0 byte）について:
  - 8件のlock fileはすべて daemon が開いていた
  - `F_GETLK` で8件すべてが `locked`（pid=-1、`flock` 由来）と判定できた
  - daemon が開いていた rollout 4件は、すべて同じIDのlockを持っていた
  - lock 8件のうち4件は、対応する rollout がまだなかった
  - 直近2時間に更新された rollout 7件のうち、3件（subagent の rollout）にはlockがなかった。開いていたのは第三者の閲覧アプリだけだった
- `fcntl(F_GETLK)` は macOS で `flock` lock も検出できた（synthetic で確認）。open は `O_RDONLY | O_NOFOLLOW` だけで、lockは取得しないため副作用がない。Sandbox 下でも、許可済み root 内のファイルで動作することを確認した（§5）。

未確認:

- lock の作成・解放のタイミング。終了した thread で lock file が削除されるのか、残るのか
- subagent thread・`codex exec`・IDE拡張の独自app-serverなど、daemonを通らない書き込み経路でもlockを取るか
- lockがないことを「書き込みが終わった」根拠にできるか

現時点の判定案: lockを保持中ならIn Use。lockがないことは根拠として未成立なのでUnknown（Cleanup不可）。

### Claude Code

- 検証時に Claude Code は動いていなかった。そのときの `sessions/`・`session-env/`・`shell-snapshots/` は空だった。
- `ide/*.lock`（IDE連携）と `daemon/` がある。lockの内容は秘密値を含む可能性があるため開いていない。
- 稼働中に `sessions/` などへ何が作られるか、lock を取るかは未確認。現時点で終了根拠はない。

## 3. Session Relationships

本文を読まずに、ファイル名のIDだけで紐付けを確認した。

- Claude
  - `projects/<cwd>/<id>/` の sidecar directory 21件は、すべて同じIDの session 本体を持つ
  - `file-history/<id>` 33件は、すべて session ID と一致した（孤立0件）
  - 同じIDの session が複数の project にあるケースは0件
- Codex
  - rollout のファイル名にある thread ID が、lock と `tui-thread-reference-capabilities/<id>`（47件中46件が一致）に対応する。SQLite 内の参照は確認していない
  - subagent の rollout は先頭の `session_meta` に `parent_thread_id` を持つ（親子関係はbounded inspectionで抽出できる）
  - `session_index.jsonl` は `id` / `thread_name` / `updated_at` を持つ共有indexで、Protected とする
- Codex の `state_5.sqlite` などの DB metadata と rollout の整合性（Trash に移動した後の一覧・再開）は未検証。

## 4. Resource Bounds

測定は `swiftc -O`、peak RSS は `getrusage` の `ru_maxrss` を使った。

| ケース | 結果 |
|---|---|
| synthetic 200,400 entries / 200k files を列挙（lstat付き、集計のみ） | 約2.3秒（約88k items/s） |
| 同上、`autoreleasepool` なし | peak RSS 64.8MB（件数に比例して増加） |
| 同上、1,000件ごとに `autoreleasepool` | peak RSS 8.2MB |
| 実 `~/.codex`（21,983 entries） | 1.7秒 / 14.4MB（poolなし） |
| 実 `~/.claude`（4,799 entries） | 0.29秒 / 10.2MB（poolなし） |
| 100MB の改行なしrecordを含むJSONL、読み取り上限1MB / record上限64KB | 0.006秒 / 6.8MB |
| 同上、読み取り上限256MB | poolなし 106.5MB、poolあり 6.1MB |
| 150MB の改行なしfile、読み取り上限1MB | 6.8MB。途中で切れたrecordは完全なrecordと扱わない |

所見:

- `FileManager.DirectoryEnumerator` の URL と `FileHandle.read(upToCount:)` の Data は autorelease pool に溜まる。結果を保持しなくてもメモリが増えるため、batch ごとの `autoreleasepool` を必須にする。
- 読み取り上限があれば、改行のない巨大なrecordでもメモリはboundedに保てる。

暫定の上限値（Sandbox build で再計測するまでの初期値）:

| 定数 | 暫定値 | 根拠 |
|---|---|---|
| `MAX_SCANNED_ITEMS` | 500,000 | 約6秒。実データ（約27k entries）の約18倍 |
| `MAX_BATCH_SIZE` | 1,000 | autoreleasepool の単位と一致させる |
| `MAX_CONTENT_INSPECTION_BYTES` | 1MB / file | 先頭の `session_meta` の抽出には十分 |
| `MAX_CONTENT_RECORD_BYTES` | 64KB | |
| `MAX_PREVIEW_BYTES` | 256KB | 表示用。要UI確認 |

## 5. Sandbox (partial)

`app/AgentSweep` を App Sandbox の entitlement（`app-sandbox` / `files.user-selected.read-write` / `files.bookmarks.app-scope`）付きで ad-hoc 署名の Debug build にし、`AgentSweep --sandbox-probe` で確認した。

| 項目 | 結果 |
|---|---|
| Sandbox の適用 | 適用されている（`APP_SANDBOX_CONTAINER_ID` あり） |
| `NSHomeDirectory()` | app container を返す。実際のhomeは `getpwuid` で取得できた |
| 許可前の `lstat` / `fileExists`（`~/.claude`・`~/.codex`） | 成功する。存在確認は許可前にできる |
| 許可前の中身の一覧 | 拒否される |
| NSOpenPanel で許可したフォルダの bookmark | 保存でき、別プロセス（再起動後）の probe で3件とも解決できた |
| Sandbox 内での lock 照会（`fcntl(F_GETLK)`） | 許可済み root 内で動作した（Codex の lock 8件を検出） |

未確認: bookmark が失効した場合の再選択。

## 6. Open Issues

1. Codex のlock lifecycleと、daemonを通らない経路の確認。Agentを実行するテストが必要。
2. Claude の稼働根拠。Claude Code を動かしながらの観測が必要。
3. Provider consistency（Trash移動後の一覧・再開・復元）は未検証。
4. Sandbox で bookmark が失効した場合の再選択（§5）。
5. directory 単位の移動（`design.md` §14 で条件付き採用を決定済み）の実装と、旧 release を Trash に移した後の Codex daemon の挙動確認。

## 2026-10-12 手動の会話履歴整理

`design.md` §47の合意により、機械的な終了証明を前提とする通常Cleanupとは別に、ユーザーがリスクを確認して本体をゴミ箱へ移動する方式を追加。
Claudeの本体JSONL、Codexの通常・アーカイブ済みrollout JSONLだけを対象とし、関連file・共有履歴・DBは残す。
CodexのDB / indexは更新しないため一覧に項目が残る場合がある。参照関係のある別の会話にも影響しうることを画面に示す。
初期選択OFF、実行前の手動確認、変更・symlink・hard link・稼働lock検出時の拒否をsynthetic dataで検証する。
Core 37 test / 6 suiteとSandbox設定のDebug buildが成功。終了保証、実Agentの一覧・再開・復元、署名済みSandbox Trash動作は未検証。確認checkboxを終了証明とは扱わない。

参照: [Claudeのsession保存・再開](https://code.claude.com/docs/en/sessions)、[Codex rolloutとstate DBの実装](https://github.com/openai/codex/blob/main/codex-rs/rollout/src/state_db.rs)。
