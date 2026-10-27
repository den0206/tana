# tana — AI Agent Cleaner for macOS
## UI / Architecture Design — Swift-only Edition

- Status: v0.1 in progress — Scan / Paper Lime UI, Cleanup under the four-gate safety model (§48: Safe items, conversation units, user-confirmed unverified files) and in-app restore implemented; GUI behavior and a release-signed Sandbox build not yet verified
- Target: macOS GUI application / macOS 26+
- Distribution: signed/notarized DMG on this repository’s GitHub Releases + Mac App Store from v0.1 (see docs/RELEASE.md)
- Primary Agents: Claude Code / Codex / Cursor（§50）
- Primary Stack: Swift / SwiftUI / Swift Concurrency
- Reference App: `den0206/aI-m-Thinking`
- UI References: CleanMyMac / Pearcleaner / AppCleaner / CleanAgent

---

# 1. Product Goal

Claude Code、CodexなどのローカルAI Coding Agentが生成・蓄積するデータを調査し、

- どのAgentがどれだけストレージを利用しているか
- 何のためのファイル・ディレクトリなのか
- 削除して安全か
- 削除すると何を失う可能性があるか

をユーザーに明示した上で、安全に整理できるmacOS GUIアプリを提供する。

一般的なMac Cleanerではなく、

> AI Coding Agent専用のInspector / Cleaner

として設計する。

Agent自身にも保持期間による自動削除がある（例: Claude Codeの `cleanupPeriodDays`、既定30日）。
本アプリはその設定を変更せず、保持期間内のデータや自動削除対象外のデータの把握・選択的整理を価値とする。
対応versionごとに、Agent自身の自動削除と本アプリの対象が重なる範囲を記録する。

---

# 2. Technical Direction

MVPは **Swift-only** で実装する。

Rust Core、独自Helper Process、Swift ↔ Rust IPCは使用しない。

最低対応OSは **macOS 26**。v0.1からMac App Store / App Sandboxに対応する。

外部CLI（`claude` / `codex` 等）の実行はMVPでは行わない。
Sandbox下の子processは親のSandboxを継承し、ユーザーがインストールしたCLI本体や依存runtimeを読めない可能性が高い。
また状態照会にも副作用がある（例: Codex `thread/list` のmetadata repair）ため、App Store審査上のリスクも含めて採用しない。
稼働確認はアプリ自身がAuthorized Root内のmetadataから行える範囲に限定し、確認不能はIn UseとしてCleanupを禁止する（§21、§48）。

採用技術:

```text
Swift
SwiftUI
Swift Concurrency
Observation
FileManager
URLResourceValues
FileHandle
NSWorkspace
NSOpenPanel
Security-scoped Bookmark
OSLog
```

理由:

- macOS専用アプリである
- UI・Sandbox・Trash・BookmarkなどmacOS APIとの連携が中心
- Claude Code / Codexのファイル整理はSwiftのみで十分実装可能
- Rustを導入するとIPC、helper process、署名、sandbox、終了管理などが増える
- 単一プロセスの方がSecurity Modelを理解しやすい
- App Store対応を単純化できる
- 保守対象言語をSwiftに一本化できる

Rustは将来、

- 数百万ファイル規模のscan
- cross-platform CLI
- reusable scanning engine
- Swift実装で実測上の性能問題が発生

した場合のみ再検討する。

---

# 3. Non-Negotiable Engineering Principles

本プロジェクトでは、**ストレージ管理・メモリ管理・セキュリティを最優先事項として徹底する。**

これらは後から行う最適化ではなく、設計・実装・レビュー・リリース判定における必須条件とする。

利便性や新機能のために以下の原則を弱めてはならない。

---

## 3.1 Storage Management

本アプリ自身のストレージ使用量も厳格に管理する。

原則:

1. 不要なcacheを無制限に生成しない。
2. Scan結果を全量永続保存しない。
3. Transcriptやsession内容をコピーして保存しない。
4. Cleanup履歴は集計情報のみ直近100回分を保存し、古いものから削除する。ユーザーによる履歴消去も可能とする。
5. Diagnostic Logには件数または容量上限を設定する。
6. Temporary fileを作成する場合は必ずcleanup pathを持つ。
7. アプリ終了後に不要なtemporary dataを残さない。
8. 大容量ファイルをApp Supportへ複製しない。
9. Scan時に対象ファイルを丸ごとcacheしない。
10. 永続ストレージ増加量をテストする。
11. 設定は `UserDefaults` の真偽値だけを保存する: `onboardingCompleted`、`scanOnLaunch`（起動時の自動Scan、既定はOff）。pathや結果は保存しない。

保存可能:

```text
scan timestamp
agent ID
category
aggregate size
cleanup result
rule ID
error code
```

原則保存禁止:

```text
prompt
assistant response
reasoning
source code
tool input
tool output
complete transcript
credential
token
secret
session content
```

---

## 3.2 Memory Management

入力データ量に応じてメモリ使用量が無制限に増加する実装は禁止する。

原則:

1. ファイル全体を `Data(contentsOf:)` で読み込まない。
2. Directory scanはstreaming / incrementalに実装する。
3. Scan結果を小さなbatchでUIへ反映する。
4. 巨大JSONL / log / sessionを一括parseしない。
5. UIに不要なartifactは解放可能にする。
6. Queue / bufferに最大件数を設定する。
7. cancellationでfile handle / task / bufferを解放する。
8. unbounded `Array` / `Dictionary` / task生成を禁止する。
9. MainActor上で重いfilesystem処理を行わない。
10. 繰り返しScanしてもRSSが継続増加しないことを確認する。

Resource Bound候補:

```text
MAX_SCAN_DEPTH
MAX_SCANNED_ITEMS
MAX_RESULT_ITEMS
MAX_BATCH_SIZE
MAX_BATCH_BYTES
MAX_RESULT_BYTES
MAX_METADATA_QUEUE
MAX_CONTENT_INSPECTION_BYTES
MAX_CONTENT_RECORD_BYTES
MAX_PREVIEW_BYTES
MAX_TRANSCRIPT_PAGE_BYTES
MAX_TRANSCRIPT_RECORD_BYTES
MAX_TRANSCRIPT_PAGE_MESSAGES
MAX_TRANSCRIPT_MESSAGE_CHARS
MAX_TRANSCRIPT_LOADED_MESSAGES
MAX_AUTHORIZED_ROOTS
MAX_PLAN_ITEMS
MAX_DIRECTORY_ITEMS
MAX_DIAGNOSTIC_ENTRIES
MAX_DIAGNOSTIC_BYTES
MAX_CONCURRENT_ROOT_SCANS
MAX_CONCURRENT_INSPECTIONS
MAX_HISTORY_ENTRIES = 100
MAX_HISTORY_BYTES
```

履歴以外の実値は、実装前の実現性検証とbenchmarkで決定する。
queueだけでなく、artifact store・選択集合・関連ファイル集合・CleanupPlan・履歴の各recordにも上限を適用する。
可変長のpath・説明についてもbyte上限を持つ。
上限なしは禁止し、検証結果と採用値を記録してから製品実装へ進む。
CleanupPlanの暫定上限は500 unit、全directory合計10,000 entry、path・fingerprint・collection overheadを保守的に計上した4MiB。directory snapshotの列挙中にも残り予算を適用する。これはRSSの実測上限ではなく、署名済みSandboxでの再測定は未完了。超過した対象は移動せず、Reviewで除外件数を表示する。

列挙・集計の上限（`MAX_SCANNED_ITEMS`）と、メモリ内に保持する結果の上限（`MAX_RESULT_ITEMS` / `MAX_RESULT_BYTES`）は分けて扱う。
集計はregular fileごとのArtifactを保持せずに加算し、保持する結果はsession / category単位に集約する。
保持上限に達しても列挙・集計は続け、個別一覧の表示だけを省略として明示する。
`MAX_RESULT_ITEMS` は Agent × Safety ごとに適用する（暫定500件）。小さいSafe対象が、大きいsessionに押し出されて一覧から消えないようにするため。
Scan は Agent 単位で実行でき、再Scanでは対象Agentの結果だけを置き換える。
`MAX_SCANNED_ITEMS` 等の列挙上限に達したら停止し、`incomplete` と停止理由・調査済み範囲を表示する。
集計は調査済みファイルだけの値であり、総使用量とは表示しない。
未調査部分に依存する紐付けや終了判定は成立したと扱わず、該当対象のCleanupを禁止する。

---

## 3.3 Security

本アプリはファイルを削除可能なため、通常のViewerより厳格なSecurity Modelを採用する。

原則:

1. root権限を要求しない。
2. Privileged HelperをMVPでは使用しない。
3. Full Disk Accessを前提にしない。
4. Authorized Root外へアクセスしない。
5. symlinkをデフォルトでfollowしない。
6. path traversalを許可しない。
7. credentialsの内容を読まない。
8. configurationを自動削除しない。
9. unknown fileを削除候補にしない。
10. permanent deleteをMVPに実装しない。
11. CleanupはmacOS Trashへの移動のみとする。
12. shell rc / PATH / aliasを変更しない。
13. Agent設定を書き換えない。
14. Agent CLIをwrapper化しない。
15. Cleanup直前にfile identityを再検証する。
16. Cleanup直前の再検証でScan後の変更を検出した対象は移動しない。
17. 稼働中と検出した、または静止を確認できないsessionは移動しない（§48）。
18. Security-scoped accessは必要最小限のscopeとする。
19. User consentなしにアクセス範囲を拡張しない。
20. 不明なケースでは削除しない。

対象とする脅威は通常のAgent動作による同時更新事故。
同一ユーザー権限の悪意あるprocessによるpath差し替えを完全に防ぐ保証は持たない。
標準Trash APIでは、再検証から移動までの競合を原子的に排除できるとは約束しない。
検出できた変更・稼働と確認不能を拒否し、Agent終了要求と直前検証で事故を低減する。

---

## 3.4 Fail-Closed Cleanup

判定不能な場合は操作を禁止する。

```text
Known Safe / Known Review
    ↓ explicit selection + verified eligibility
Cleanup Candidate

Unknown
    ↓
Do Not Clean (unless the user ticks the file and confirms the risk, §48)
```

次の場合は必ずCleanup対象外とする。

```text
unknown schema
unknown path
permission anomaly
symlink ambiguity
file changed after scan
active file
invalid fingerprint
rule mismatch
provider failure
activity unverified
association unverified
```

優先順位:

> 削除できないことより、誤って削除することの方が重大。

---

## 3.5 Least Privilege

単一Swiftプロセス内でも責務を分離する。

```text
ScanService
  read metadata by default
  bounded content inspection

ClassificationEngine
  classify
  never mutate files

CleanupService
  build cleanup plan
  preflight validation

TrashService
  only component allowed to move files to Trash
```

Trash操作を `TrashService` に集中させる。
これは単一process内のコード上の責務分離であり、ServiceごとのOS権限分離ではない。
ScanServiceをOSによってread-onlyに隔離する保証は持たない。
App Sandboxとユーザー選択したrootでprocess全体のアクセス範囲を制限する。
必要なbounded content inspectionは§12に従う。

---

## 3.6 Privacy by Design

MVPは原則完全ローカル処理とする。

行わない:

```text
cloud scan
remote file analysis
transcript upload
credential upload
filename telemetry
behavior telemetry
LLM safety classification
```

Safety判定はローカルの決定論的Rule Engineで行う。

---

## 3.7 Resource Lifecycle

すべてのresourceに明確なlifecycleを持たせる。

```text
Acquire
Use
Release
```

対象:

```text
security-scoped resources
file handles
directory enumerators
scan tasks
buffers
temporary files
diagnostic buffers
```

特にSecurity-scoped URLは、

```swift
startAccessingSecurityScopedResource()
```

と

```swift
stopAccessingSecurityScopedResource()
```

を必ず対にする。

---

## 3.8 Review Gate

PR / Release Reviewでは必ず確認する。

### Storage

- 新しい永続データが増えていないか
- cache上限があるか
- cleanup policyがあるか
- transcript等を複製していないか

### Memory

- 大容量ファイルを一括readしていないか
- unbounded collectionがないか
- Taskを無制限生成していないか
- batch / chunk処理になっているか
- cancellation時にresourceが解放されるか

### Security

- 権限要求が増えていないか
- Authorized Root外へ出られないか
- symlink処理は安全か
- credential内容を読んでいないか
- Protected対象をCleanupできないか
- TOCTOU対策が維持されているか

通過しない変更はmergeしない。

---

# 4. Product Principles

1. 自動削除しない
2. 未知のファイルを削除候補にしない
3. 設定・認証情報を保護する
4. Permanent Deleteを実装しない
5. macOS Trashへ移動する
6. Agent設定を書き換えない
7. root権限を要求しない
8. Full Disk Accessを前提にしない
9. ファイル内容を必要以上に読まない
10. ストレージ使用量に上限またはcleanup policyを持つ
11. メモリ使用量にresource boundaryを持つ
12. Cleanup対象はRuleで説明可能にする
13. Security上不明なケースは削除しない
14. Least Privilegeを徹底する

UX:

```text
Scan
↓
Understand
↓
Review
↓
Move to Trash
```

---

# 5. Application Type

常駐型ではなく通常のmacOS Window Appとする。

アプリ終了時:

```text
Main App       stopped
Background Job none
CPU            0
RAM            0
```

MVP非対応:

```text
MenuBarExtra
Launch at Login
Background Scan
Always-on Monitoring
FSEvents continuous monitoring
```

---

# 6. High-Level Architecture

```text
┌──────────────────────────────────────┐
│           Tana.app             │
│              Swift                   │
│                                      │
│ SwiftUI                              │
│ AppModel                             │
│ ScanService                          │
│ Agent Providers                      │
│ ClassificationEngine                 │
│ SecurityValidator                    │
│ CleanupService                       │
│ TrashService                         │
│ BookmarkStore                        │
└──────────────────┬───────────────────┘
                   │
                   ▼
            Local File System
```

独自Helper / IPC / 常駐process / 外部CLI実行は使用しない。

---

# 7. Service Architecture

```text
ScanService
  │
  ├── ClaudeCodeProvider
  │
  ├── CodexProvider
  │
  └── CursorProvider
  │
  ▼
ClassificationEngine
  │
  ▼
Artifact Store (bounded, in-memory)
  │
  ▼
CleanupService
  │
  ▼
SecurityValidator
  │
  ▼
TrashService
```

---

# 8. AgentProvider

Agent固有知識をProviderへ隔離する。

```swift
protocol AgentProvider: Sendable {
    var id: AgentID { get }

    /// 標準保存先の候補。アクセス許可前のため存在確認は行わない。
    func defaultRootCandidates(
        homeDirectory: URL
    ) -> [URL]

    /// Authorized Root内のmetadataから検出する。
    func detect(
        root: AuthorizedRoot
    ) async -> AgentDetection

    func classify(
        metadata: FileMetadata,
        root: AuthorizedRoot
    ) -> ArtifactClassification

    /// session本体と専用関連fileの紐付け。bounded content inspectionを含む。
    func associate(
        session: Artifact,
        context: ScanContext
    ) async throws -> SessionAssociation

    /// 対応versionの根拠で稼働状態を判定する。根拠がなければ `.unverified`。
    func activityStatus(
        session: SessionAssociation,
        context: ScanContext
    ) async -> AgentActivityStatus
}
```

`AuthorizedRoot` はユーザー選択とBookmarkStoreから生成し、Providerは生成しない。
Providerが返すのは保存先の候補URLだけである。
`associate` / `activityStatus` はファイル横断の情報を使うため、1fileごとの `classify` とは分ける。

実装:

```text
ClaudeCodeProvider
CodexProvider
CursorProvider
```

Providerは、既知の保存形式・分類rule・session関連ファイルの紐付け・終了確認根拠を定義する。
未知の形式はUnknownとして表示し、自動提案から除外する。個別regular fileの手動選択とリスク確認による例外は§48に従う。
MVP後に追加したAgentはCursorのみ（§50）。それ以外の新Agent用Providerは用意しない。

---

# 9. ScanService

MVPは具体的な `ScanService` を使用する。
将来のRust差し替えだけを目的とした `AgentScanning` protocolは導入しない。
AgentProviderはClaude Code / Codex / Cursorの3実装で共有する。

ScanはUI / MainActorから分離したactorで所有し、enumerator・file handle・scoped accessのlifecycleを管理する。
MainActorから、次の有限batchを必要になった時だけ取得するpull型とする。
`AsyncThrowingStream(unfolding:)` を使用する場合も、producerを独立に先行実行しない。
UIが現在のbatchを処理してから次を要求し、全件の先行生成を避ける。

`DirectoryEnumerator` のURLと `FileHandle.read(upToCount:)` のDataはautorelease poolに溜まる。
結果を保持しなくてもRSSが件数・読み取り量に比例して増えるため、列挙はbatchごと、読み取りはchunkごとに `autoreleasepool` で囲む。
実測では、200k件の列挙でpeak RSSが64.8MBから8.2MBに、256MBの読み取りでは106.5MBから6.1MBに下がった（`docs/FEASIBILITY.md` §4）。

---

# 10. Scan Event

```swift
enum ScanCompletion: Sendable {
    case complete
    case incomplete(ScanStopReason)
    case cancelled
}

enum ScanEvent: Sendable {
    case started
    case agentStarted(AgentID)
    case artifacts([Artifact])
    case progress(ScanProgress)
    case agentCompleted(AgentID, ScanCompletion)
    case completed(ScanSummary, ScanCompletion)
}
```

`artifacts` は `MAX_BATCH_SIZE` / `MAX_BATCH_BYTES` 内。
`ScanSummary` は集計と調査範囲のみで、全Artifactを複製しない。
UIのArtifact Storeにも `MAX_RESULT_ITEMS` / `MAX_RESULT_BYTES` を適用する。
上限・読取エラー・permission拒否等で範囲を調査できなかった場合は未完了とし、UIに明示する。

continuation型の `AsyncThrowingStream` は既定bufferがunbounded。
有限bufferも要素を捨てる方式であり、`yield` はconsumerを待つbackpressureではない。
Artifact・完了イベントの欠落は許可せず、単なるbuffer制限だけでboundedを満たしたとは扱わない。

---

# 11. Filesystem Scan

基本API:

```text
FileManager.DirectoryEnumerator
URLResourceValues
```

取得するmetadata:

```text
isRegularFile
isDirectory
isSymbolicLink
fileSize
contentModificationDate
creationDate
fileResourceIdentifier
```

可能な限りmetadataだけで分類する。
再帰列挙はAuthorized Root内に限定し、隠しファイルも対象とする。
重複・包含するrootから同じpathを二重列挙しない。

主表示はregular fileの論理サイズを合計する。
親directoryの集計値と子fileを重ねて加算しない。
異なるhard link pathはdirectory entryごとの論理サイズとして計上するため、共有実体のサイズとは一致しない。
identityや保護対象との共有関係を確認できないhard linkはCleanup不可とする。
割り当て容量・APFS共有block・snapshotを考慮した実解放量はMVPでは算出しない。
Trash移動成功量も同じ論理サイズ定義とする。

---

# 12. Content Inspection / Session Preview

通常の一覧は、session ID・project・日時・容量・用途・削除影響などのmetadataを表示する。
本文は、ユーザーが開いたsessionについてだけ、ページ単位のbounded readで読む（2026-10-12改訂。旧方針の「全文閲覧・ページ送りはMVPで実装しない」を置き換える）。
全文検索はMVPでは実装しない。

会話の閲覧（Transcript）:

- 会話一覧の吹き出しを押すと、その会話の本文を開く。左にAgent、右にユーザーの吹き出しで表示する。選択は一覧の丸印と閲覧画面の Select で行い、吹き出しのタップでは選択しない。
- 先頭から1ページずつ読む。1ページは読み取り1MiB・1record 256KiB・20メッセージまで。続きは Load More、Load to End（1回の操作で最大200ページ）で読む。
- 次のページの位置はbyte offsetと、そのfileのdevice・inodeで持つ。fileが置き換わった・offsetより短くなった場合は読み進めず「変更あり」とし、先頭から読み直させる。追記は続きとして読む。
- 1recordの上限を超えるrecordは本文を保持せずに読み飛ばし、件数を表示する。読み飛ばし中にページ上限に達しても、次のページは読み飛ばしの続きから始め、ページごとに必ず前進する。
- 末尾の改行のないrecordは、解析できた場合だけ表示する。解析できなければ書き込み途中の可能性として表示し、破損とは扱わない。
- 表示するのは対応済みschemaのユーザー・Agentの発言と、Agentが呼んだtoolの名前だけ。toolの入力と結果、thinking、sidechain（サブエージェント）、meta、Agentが差し込んだ文脈（`system-reminder`・Codex の AGENTS.md と文脈ブロック等）は表示しない。Codex は `response_item` だけを使い、同じ発言の `event_msg` を二重に表示しない。
- 1メッセージは4,000文字まで保持し、超えた分は省略を明示する。吹き出しでは長いメッセージを8行に折りたたみ、Show more で展開する。toolの名前は1メッセージ12件まで。
- メモリに保持するメッセージは閲覧中の1会話につき最大300件。超えた古いページは解放し、「先頭から読み直す」操作を出す。総数はファイル全体を読まないと分からないため、進捗は読み取ったbyteの割合で示す。
- 読み取りはmain actorの外で行い、security-scoped accessはページの読み取りの間だけ開始する。閲覧画面を閉じた時・別projectへ移った時・再スキャンで対象が消えた時に読み取りを取り消し、本文を解放する。
- 本文はcache・永続化・ログ・診断・復元記録に残さない。Cleanupの可否や分類には影響させない。symlink・通常file以外は読まない。

例外として、一覧でsessionを見分けるために、Scan時に各会話本体の先頭からprojectの場所（`cwd`）と最初のユーザー発言の冒頭を抽出する（2026-10-12合意）。
読み取りは先頭1MiB・1record 256KiBまで、題名は1行120文字までとし、必要な値が揃った時点で読み取りを止める。
抽出した値はScan結果とともにメモリ内にだけ保持し、復元記録・履歴・診断には書き出さない。
抽出結果は `SessionTitleStatus` に保持し、取得済み・完全に読めたがユーザーテキストなし・読み取り上限・解析不能・未対応形式・読取不能を区別する。
画像だけの発言もあるため、タイトルがないことを「メッセージなし」と表示しない。部分取得なら取得できたタイトルと理由を併記する。
未知の record 種別は、タイトルを取得できなかった場合だけ未対応形式とする。Codex が先頭に差し込む AGENTS.md と文脈ブロックはタイトルにしない。
状態は会話一覧・詳細・確認シートで共通とし、Cleanupの可否には影響させない。
LF / CRLF、最後に改行のない完全recordも扱う。1record上限を超える行は丸ごと読み飛ばして上限到達を記録し、総byte上限を超えてreadしない。
読取不能・symlink・通常file以外は空の会話と扱わない。

紐付けに内容検査が必要な場合は、対応済みschemaの識別子など必要なfieldだけをboundedに抽出する。
会話本文を紐付けのためにcache・永続化・ログ出力しない。
上限内で必要なschema / 関係を確認できなければ、紐付け不能として操作を禁止する。

読み取り総byte数、JSONLの1record、表示byte数それぞれに上限を設定する。
巨大な改行なしrecordでもbufferを無制限に増やさない。
途中で切れたrecordを完全なJSONとして解釈せず、プレビューの省略・上限到達を表示する。
文字数・文字列・関連IDの集合もboundedとする。

禁止:

```swift
Data(contentsOf: largeFileURL)
String(contentsOf: largeFileURL)
```

`FileHandle.read(upToCount:)` 等でincrementalに読み、handleを必ず解放する。
CredentialsやProtected Fileの内容は開かない。
本文はメモリ内の表示にだけ使用し、ファイル詳細を閉じた時や対象変更時に解放する。
診断・履歴・永続cacheには残さない。

---

# 13. Authorized Root

```swift
struct AuthorizedRoot: Identifiable, Sendable {
    let id: UUID
    let agent: AgentID
    let url: URL
}
```

対象は内蔵ディスク上の通常のローカル保存先のみ。
外付けdisk・network share・cloud同期 / File Provider管理領域はMVP対象外。
保存先の種別を確認できない場合も操作を禁止する。

標準保存先をフォルダ選択UIで案内し、カスタム保存先も手動追加可能とする。
環境変数やAgent設定で保存先を変更できるため、全保存先の自動発見は保証しない。
各Agentに複数rootを登録可能とし、件数はboundedとする。
容量表示は「許可された保存先内」の値と明示する。

Artifactの所属rootを保持し、Cleanup直前にもroot identityとアクセス範囲を再検証する。
単なるpath文字列prefixだけで配下判定しない。
紐付け先が許可root外にある場合は自動でscopeを拡張せず、未許可と表示する。

---

# 14. Symlink Policy

```text
Do not follow symbolic links.
```

配下のsymlinkはUnknown / Protectedとして表示可能だが、辿らずCleanup不可とする。
root自体がsymlinkの場合は実体directoryをユーザーに明示選択してもらい、それをAuthorized Rootとする。
選択だけで許可範囲を自動拡張しない。
Cleanup直前は対象とparent経路のsymlink / root差し替えも再確認する。

原則としてdirectory丸ごとのTrash移動は行わない。
sessionに紐付く既知のregular fileを個別に列挙・選択・検証して移動する。
これにより、新しく加わったUnknown / Protected / Activeな子を一緒に移動する操作を避ける。

例外として、directory単位で意味を持つことをruleで定義した対象に限り、directory単位の移動を認める。
例: Codexの旧daemon release（`packages/app-server-daemon/releases/<version>/`。実測で約1.55GB、`docs/FEASIBILITY.md` §1）。
file単位で移動すると壊れたdirectoryが残るため、この種の対象はdirectory単位で扱う。

directory単位の移動の条件:

- ruleが対象directoryのpath patternと、除外条件（例: `current` symlinkが指すrelease）を明示している
- 対象directory自体がsymlinkではなく、配下のsymlinkは相対pathで、その対象directoryの外を指しえないものに限る
- 配下を `MAX_DIRECTORY_ITEMS` 以内で全件列挙できる。上限を超えたら移動しない
- 配下に、Protected / Unknown / In Useと判定されるfileがない
- 列挙した全entryについてfingerprintを取り、直前に再列挙して件数・identity・size・mtime・ctimeが一致する
- 一致しない、または列挙できない場合は移動しない
- 移動はTrashServiceが `trashItem(at:resultingItemURL:)` をdirectoryに1回だけ呼ぶ
- 再列挙から移動までのraceは残る。file単位の場合と同様に、完全な排除は保証しない

---

# 15. Artifact Model

```swift
struct Artifact:
    Identifiable,
    Hashable,
    Sendable {

    let id: UUID
    let agent: AgentID
    let rootID: UUID
    let url: URL
    let displayName: String
    let category: ArtifactCategory
    let sizeBytes: Int64
    let modifiedAt: Date?
    let safety: SafetyLevel
    let explanation: ArtifactExplanation
    let fingerprint: ArtifactFingerprint?
}
```

---

# 16. Safety Level

```swift
enum SafetyLevel: String, Sendable {
    case safe
    case review
    case protected
    case unknown
    case inUse
}
```

UI:

```text
Safe
Review Required
Protected
Unknown
In Use
```

区分とCleanup可否は§48の4関門（識別・静止・単位・復元）で決める。
Safeは、既知ruleで再取得可能、またはどこからも参照されていないと確認でき、4関門を通過した対象に限定する。Agent 画面では初期選択OFF（Overview の一括提案には含める）。
古いmtime、`cache`という名前だけをSafeの根拠としない。静止期間は必要条件であり、ruleの一致が先である。
会話（本体と専用関連file）は削除による損失があるためReview Required、初期選択OFFとする。4関門を通過すれば通常のCleanupで選択できる。
lock保持中、静止期間内の変更、またはlockの照会不能はIn UseとしてCleanup不可。ruleに一致しない・用途未確認の対象はUnknownとし、手動選択とリスク確認の場合だけ移動できる（§48）。
稼働状態の照会不能は In Use、用途の識別不能は Not verified として理由を表示する。
Safety表示とは別に、現在のpreflightに通ることが実行条件となる。

`inUse` は分類ruleの結果ではなく、`activityStatus` による実行時状態をSafety表示へ反映したものである。
ruleによる分類（safe / review / protected / unknown）は変えず、稼働状態が解消されたら再scanで再評価する。

Safe条件を満たす対象が実データに存在するかは未検証。
Claude Code / Codexの対応versionごとに、Safe候補のpath・用途・再生成根拠・典型容量を§45で確認する。
Safe候補がほぼ存在しない場合、Overview / Reviewの表示例とMVPの価値を見直す。

---

# 17. Fingerprint / TOCTOU

```swift
struct FileTimestamp: Hashable, Sendable {
    let seconds: Int64
    let nanoseconds: Int32
}

struct ArtifactFingerprint: Hashable, Sendable {
    let deviceID: UInt64
    let inode: UInt64
    let fileType: UInt32
    let sizeBytes: Int64
    let modifiedAt: FileTimestamp
    let metadataChangedAt: FileTimestamp
}
```

`lstat` 等のnon-follow metadataからdevice / inode / typeを取得する値型を使用する。
timestampは取得元の精度を落とさず比較する。
必要なidentity / timestampを取得できないArtifactはfingerprintなしとしてCleanup不可。

Foundationの `fileResourceIdentifier` はopaque objectであり、`String(describing:)` への変換によるidentity比較は行わない。
scan情報を再起動後に再利用せず、CleanupPlanは同じscan lifecycle内でのみ有効とする。

直前にroot・parent経路・対象種別・identity・size・mtime・ctimeを再検証する。
一致は他のpreflightへ進む条件であり、Cleanupの十分条件ではない。
不一致 / 取得失敗は移動しない。
metadata比較は内容の同一性証明や、標準Trash APIに対する原子的なcheck-and-moveではない。
同時更新事故を低減する設計として検証し、TOCTOU完全排除を保証しない。

---

# 18. Classification Engine / Rules

具体的な `ClassificationEngine` がProviderのruleを適用する。
単一実装のためだけの `ArtifactClassifying` protocolは導入しない。

RuleはID・version・対応保存形式・根拠・削除影響を持つ。
アプリに同梱し、アプリ更新で追加する。remote rule配信はMVPでは行わない。

例:

```text
codex.config.user.v1
codex.auth.v1
codex.log.v1
claude.session.review.v1
```

未知schema / path / rule mismatch / provider failureはUnknownとして自動提案から除外する。手動の例外でも静止・identity・root・pathの検証は省略しない（§48）。
対応Agent version / 保存形式ごとに、一覧・再開・再起動・部分移動・復元を検証した範囲を記録する。
単なるfile移動を、Agentの公式session削除と同じ整合性がある操作とは扱わない。

---

# 19. CleanupService / Session Cleanup

具体的な `CleanupService` が、明示選択されたArtifactからboundedなCleanupPlanを作成・検証する。
直接Trash操作は行わず、単一実装用の `CleanupServing` protocolは導入しない。
Planはscan ID・root ID・rule version・fingerprintと、sessionごとの関連集合を保持する。
再scan / rule変更 / root変更時はPlanと選択を無効化し、改めてReviewする。

会話は、本体とそのsession専用と確認できた関連fileを1単位として選択・検証・移動する（§48）。
単位内の1件でもpreflightに落ちた場合は、その単位を丸ごと移動しない。
各fileの紐付け根拠・用途・容量・移動後に失う機能をReviewに表示する。
親子sessionや関連fileを、ユーザーに見せず自動追加しない。
紐付け不能・未許可・未調査・共有用途の対象は追加しない。
設定・認証情報・共有memory・未知のデータは保護する。

明示的にProtectedとする例:

```text
~/.claude.json            (root外。project履歴・設定を含む。scan対象外)
~/.claude/settings*.json
~/.claude/.credentials*   (内容を開かない)
~/.codex/config.toml
~/.codex/auth.json        (内容を開かない)
~/.codex/*.sqlite / *.sqlite-wal / *.sqlite-shm
~/.codex/session_index.jsonl / installation_id / hooks.json / *.backup
~/.claude/ide/*.lock / daemon/control.key   (秘密値を含む可能性があるため内容を開かない)
~/.claude/projects/*/memory/                (project共有memory)
```

具体的なpathは対応versionごとに§45で確認し、ruleに記録する。

Claudeのsubagent / tool result / file-history等は、対応形式の紐付け根拠と専用性を検証したfileだけ対象にする。
CodexはrolloutとDB metadata / 子thread等に関係があり、Trash移動で公式 `thread/delete` と同じ整合性は保証しない。
DBやAgent設定を修正せずに残した場合の一覧・再開・再起動の挙動を、対応versionごとに先に検証する。
公式の永久削除や設定更新を伴う操作に自動で切り替えない。

UIの操作名は「選択した会話・関連ファイルをゴミ箱へ移動」。
Agent内の履歴一覧から完全に除去されることや、すべての関連データがなくなることを検証なしに約束しない。

---

# 20. TrashService / Partial Results

具体的な `TrashService` だけが `FileManager.trashItem(at:resultingItemURL:)` を呼ぶ。
個別regular file、または§14の条件を満たすrule定義済みdirectoryを、直前検証後に1件ずつ移動する。
Permanent Delete API、rule定義のないdirectoryの移動、アプリ内UndoはMVPでは提供しない。

複数件の移動はtransactionではなく、sessionの関連fileが一部だけ移動される場合がある。
移動の直前検証でunitが1件でもSkippedになったら、同じ単位の残りのunitも移動せずSkippedにする。会話本体を残したまま関連fileだけを動かさない。
Trash操作で失敗したら新しいitemの開始を停止し、結果を次に分ける。

```text
Moved
Failed
Skipped by preflight
Not attempted
```

ユーザー取消も次のitemを開始しない。
実行中の同期Trash操作は完了結果を確定し、それまでの成功を取消によって巻き戻したとは表示しない。
全選択file成功の場合だけ全体の成功と表示し、部分移動の場合はsessionごとの状態を明示する。
移動成功量は成功したfileの論理サイズ合計。
再試行は再scan・再選択・再Reviewを必要とする。

復元はアプリから単位ごとに行える（§48）。FinderのTrashからの手動復元も引き続き可能。
`trashItem` が返す移動先URLと元pathの対を復元記録として保存し、元の場所へ戻す。
アプリは対象のコピーを保持しない。容量はユーザーがTrashを空にした時点で回収され、その後は復元できない。
元の場所に別のfileがある場合、Trash内の実体がない場合は、その単位を復元せず理由を表示する。上書きはしない。
元の場所との衝突、関連fileの一部復元、Agentの再認識まで含めて、対応versionで挙動を検証する。
復元記録はpathのみ・直近20回・30日・1MiBで失効・手動消去可能とし、本文は保存しない。1MiBを超える場合は古い回から記録を外す（Trash内の項目はFinderから戻せる）。
実行中の保存は1秒に1回までと終了時に行う。強制終了で失うのは直近1秒分の記録だけで、その項目はTrashに残りFinderから戻せる。

---

# 21. Cleanup Preflight / Agent Activity

対象AgentのCLI・IDE連携・Desktop・background sessionを終了してからCleanupするよう要求する。
ユーザーの終了確認だけ、mtimeの古さだけ、アプリ一覧だけでは終了済みと判定しない。静止の確認を、終了確認済みとは表示しない。
Provider別に、対応version・保存形式の終了確認根拠を定義し、署名済みSandbox buildで検証する。
idle / notLoaded / process不在を、他の稼働経路まで終了した証明とは扱わない。

Sandbox下の観測制約:

- `NSWorkspace.runningApplications` はGUI appのみで、CLI process（node等）は見えない
- 他processの情報・引数・open file（lsof相当）の取得は制限される
- 同じ保存先へIDE拡張・Desktop・SSH / devcontainer経由のsessionも書き込む

このため、全稼働経路の終了を機械的に証明できない可能性が高い。
観測できる根拠は、Authorized Root内のlock file・mtime・sizeの変化等のmetadataに限られる。
このため終了の証明は要求せず、観測できるmetadataによる「静止」を条件とする（§48、2026-10-12合意）。

```text
会話（本体 / 専用関連file）
  lockを保持していない、かつ単位内の全fileが24時間以上変更されていない
Safe項目（旧daemon release / 一時directory / 孤立した関連file）
  ruleの条件を満たし、かつ7日以上変更されていない（旧releaseはversion条件による）
lockを照会できない / metadataを取得できない
  In Useと扱いCleanup不可
上記以外
  Cleanup不可
```

静止は終了の証明ではない。Agent終了の要求は表示するが、ユーザー確認は静止条件の代替にしない。
残るリスク（放置されたsessionへの再入力等）はTrashからの復元で補う。

確認済みの根拠（Codex 0.160.1、非Sandbox。`docs/FEASIBILITY.md` §2）:

- Codexはapp-server daemonが常駐するため、process不在は根拠にならない
- `~/.codex/thread-writer-locks/<thread-id>.lock` は書き込み中のthreadについて `flock` で保持される
- `fcntl(F_GETLK)` は `flock` 由来のlockも検出でき、lockを取得しない照会として使える
- lock保持中はIn Useとする。lockがないことだけでは根拠とせず、静止期間と併せて判定する
- Claude Codeにはlockに当たるものがなく、静止期間だけで判定する

```text
CleanupPlan / explicit user selection
↓
Agent exit requested and provider-specific activity recheck
↓
Scan / rule / root version check
↓
Authorized Root and storage scope check
↓
Parent path / symlink / file type check
↓
File identity / size / mtime / ctime check
↓
Session association / protected state check
↓
Permission / scoped access check
↓
TrashService (per file)
```

preflightに失敗したfileは移動せずskipとする。
終了確認や紐付けがsession全体で成立しない場合は、そのsessionの選択fileをすべて対象外とする。
plan全体を検証した後も、実際に移動する各fileを直前に再検証する。
Agent再起動を原子的に阻止できるとは保証しない。
実現性が成立しなければ要件を再協議する。2026-10-12の再協議の結果は§48に記録する。

---

# 22. App Store / Sandbox / First Launch

v0.1からMac App Store対応を必須とし、App Sandboxを有効にする。
Direct配布の追加はMVPの必須要件ではない。
Cleanup用に次のentitlementとsecurity-scoped bookmarkを使用する。

```text
com.apple.security.app-sandbox
com.apple.security.files.user-selected.read-write
com.apple.security.files.bookmarks.app-scope   (再起動後のbookmark解決に必要)
```

network系entitlementは要求しない。

初回起動時に保存済みrootがない場合だけ、紹介・フォルダ許可・初回スキャンの3画面を表示する。
フォルダ許可は後回しにでき、完了・スキップをアプリ設定に保存する。既存rootがある場合も完了扱いにし、後からrootを全解除しても再表示しない。
認識済みかつアクセス可能なrootが1つ以上ある場合だけ最終画面へ進め、明示的なボタン操作で最初のscanを開始する。
サイドメニューの「使い方を見る」から先頭画面を再表示できる。保存済みrootと完了状態は維持し、scan中・Cleanup中は再表示を無効にする。

Sandbox下の `FileManager.homeDirectoryForCurrentUser` / `NSHomeDirectory()` はapp container内を返す。
標準保存先の案内には `getpwuid(getuid())` 等で実際のhome directoryを取得し、`NSOpenPanel.directoryURL` の初期値にだけ使う。
このpathへの直接アクセスは行わない。

```text
Access not granted
↓
NSOpenPanel (directories only, hidden files visible)
↓
User selects each Agent root / optional custom roots
↓
Validate local storage and real directory
↓
Security-scoped bookmark
↓
BookmarkStore
↓
Acquire scoped access during scan / cleanup
↓
Release access when all dependent work ends
```

標準の `.claude` / `.codex` / `.cursor` 等へ案内するが、home全体の選択は求めない。
許可前は「アクセス未許可」と表示し、フォルダ選択を取消した場合はscanしない。
Sandbox下でも、許可前に標準保存先の存在確認（`lstat` / `fileExists`）はできる。中身の一覧はできない（`docs/FEASIBILITY.md` §5）。
許可前は「Found — access not granted」または「Access not granted」と表示する。
Agentのデータだと判定する（Detected）のは、許可後に中身を確認できた場合だけとする。
必要なアクセス追加はユーザー同意を必須とする。
Full Disk Access・root権限に依存しない。

---

# 23. BookmarkStore

具体的な `BookmarkStore` がroot ID / Agent IDとbookmarkをboundedに保存する。
各Agentに複数rootを登録できる。PathのコピーDBを別途持たず、bookmarkをsource of truthとする。

解決時にstale・取得不能・権限拒否を確認する。
staleのbookmarkは、アクセスを開始でき、追加時と同じ検証（folderの検証とAgentの検出）を通る場合だけ作り直して保存する。通らなければ再選択を求める。
アクセスの有効性が確認できないbookmarkではscan / cleanupを進めず、再選択を求める。
開始したsecurity-scoped accessは成功・失敗・取消の全経路で終了する。
依存taskや実行中のTrash操作が終わる前にscopeを解放しない。
rootの解除・変更・アクセス失効時は関連結果・選択・CleanupPlanを無効化する。

---

# 24. UI Direction

テーマは Paper Lime。ライト配色・システムフォント。現行の画面仕様と資源上限は `docs/UI_REDESIGN.md`、色と部品は `Theme/Palette.swift` を正本とする。

---

# 25. Navigation Structure

Overview / Claude Code / Codex / Recently moved の4画面。
⌘, は Overview のフォルダ設定へ移動する。

---

# 26. Root View

`NavigationSplitView` の Sidebar と Detail の2列。
Cleanup は共通の1シート、ファイル詳細は一覧に重ねるパネル。

---

# 27. UI Directory Structure

```text
app/Tana/
├── App/                   (TanaApp / AppModel)
├── Navigation/            (AppRoute / RootView)
├── Features/
│   ├── Overview/          (OverviewView / FolderAccessSection)
│   ├── Agents/            (AgentDetailView / ConversationsPane / AgentContentList / FileDetailPopover)
│   └── Cleanup/           (CleanupReviewView / RecentlyMovedView)
├── Theme/                 (Palette / ボタン / 選択チェック)
├── Services/              (BookmarkStore / SandboxProbe)
├── Utilities/
└── PrivacyInfo.xcprivacy
```

---

# 28. Full Repository Layout

App Store向けの署名・entitlement・Info.plist・Privacy Manifestは `app/Tana.xcodeproj` で管理する。
UI非依存のModel / Provider / Service / Securityと回帰テストは local Swift Package `app/TanaCore` に分離する。
`docs/FEASIBILITY.md` に検証記録、`docs/PROGRESS.md` に未検証項目を記録する。Swift-only。

---

# 29. View Structure

RootView の Detail は OverviewView / AgentDetailView / HeatMapView / RecentlyMovedView。
AgentDetailView は ConversationsPane と、他3タブ用の AgentContentList。
確認・進捗・結果は共通 CleanupReviewView の各フェーズで表示する。

---

# 30. Overview

日数スライダー、週次集計、推定移動量、Agent 別集計、フォルダ許可設定を表示。
初回・スキャン中・部分結果を区別する。会話なし・24時間以内のみなら日数操作を無効化し、Safe の移動は可能。
会話の古さは本文と専用関連ファイルの最新更新日時。日数に合う会話と Safe を提案し、Not verified は含めない。

---

## 30.1 HeatMap

サイドメニューから開く日別容量の画面。サイドメニューは概要、エージェント（Claude Code / Codex）、分析（HeatMap）に分け、エージェントと分析には見出しを表示する。各Agentのメニュー項目は既存のAgentアイコンを表示する。
Paper Lime配色・概要カード・年別ヒートマップ・日別内訳・容量の多い日の構成を使う。

- 現在残っている調査済みファイルの論理サイズを、各ファイルの最終更新日で集計する。過去の総使用量や日ごとの増加量ではない。
- 表示一覧の保持上限とは独立して、スキャンで読めた全Artifactを加算する。会話の関連ファイルも、それぞれの最終更新日で数える。
- 今年を含む直近10暦年、Agent別・日別の容量と件数のみメモリ内に保持する。1年最大366日×10年×Agent数の上限で、path・本文・履歴は保存しない。
- 年とAgentの切り替え、日付選択、日別内訳、容量の多い上位4日の選択を提供する。年の選択肢は表示中のAgentに調査済みファイルがある年のみとし、選択年が対象外になった場合は最新の計測年を表示する。計測データがなければ年の選択は表示しない。色の境界は0 / 50 MB未満 / 150 MB未満 / 300 MB未満 / 300 MB以上。
- 日付は集計のタイムゾーンで扱う。日時不明・直近10年より前・未来の日付は別途件数と容量を明示する。
- アクセス未許可・未スキャン・スキャン中・取消・読取不能などの部分結果を区別する。再スキャンは対象Agentの集計を置き換え、フォルダ設定変更時は既存結果とともに破棄する。

---

# 31. Scan Result

容量は許可された保存先内の論理サイズ。上限・読取不能・取消の結果は部分集計と調査範囲を明示する。
Overview は推定量、確認シートは再検証済みの実際の移動対象量。除外数と上限を表示する。
Trash 移動を解放容量と呼ばない。

---

# 32. Agent Detail

Conversations / Safe to remove / Not verified / Kept。
会話はプロジェクト一覧＋日付区切りの吹き出し。内訳は種別ごとの bounded な合計。
吹き出しを押すと本文を開き、ページ単位で読む（§12）。
本文のある会話は使用中でも Conversations に表示し、使用中・静止期間内は選択不可。
本文のない関連ファイルはファイルツリーに残す。

---

# 33. Cleanup Selection

Safe・会話・Not verified はいずれも初期選択OFF。Overview の一括提案だけが Safe を自動で含める。
Overview の日数操作で条件に合う会話を選択済みにできる。
Protected / In Use は選択不可。Unknown はユーザーの明示選択とリスク確認の場合のみ移動できる（§48）。

---

# 34. Cleanup Review

両 Agent を1つの確認シートにまとめ、Agent ごとに内訳と対象量を表示する。
実行は Claude Code → Codex。各計画の資源上限と preflight を維持する。
移動失敗・Stop は全 Agent の残りを停止し、成功・skip・失敗・未実行を表示する。
復元記録は Agent ごとに保存。閉じた後に試行した Agent をまとめて再スキャンする。

---

# 35. File Detail and Recently Moved

ファイル詳細はポップオーバー。path、容量、日時、分類、根拠、移動単位、Reveal in Finder。
復元は Recently moved に統合。Trash の消失と権限などによる確認不能を区別する。
Put Back は上書きせず、復元記録の消去には確認を要求する。条件は§48 D5。

---

# 36. Concurrency Model

Filesystem scanはMainActor外で実行する。

```text
MainActor
  UI / AppModel

Background Tasks
  ScanService
  metadata reading
  bounded content inspection

MainActor
  batched UI updates
```

scan actorはMainActorから分離し、filesystem処理がMainActorへ戻らないことを検証する。
`async` を付けただけでbackground実行を満たしたとは扱わない。
UIはpull型の有限batchを順に反映する。
`Task.detached` の乱用は避け、structured concurrencyを基本とする。

同時並列数にも上限を持つ。
1つの `DirectoryEnumerator` は逐次に消費する。
並列化はroot単位のscanと、session単位のbounded content inspectionに限定する。

候補:

```text
MAX_CONCURRENT_ROOT_SCANS = 2...4
MAX_CONCURRENT_INSPECTIONS = 4...8
```

実値はbenchmarkで決定する。

---

# 37. Cancellation

ユーザーがScanを停止した場合:

```text
Cancel Scan
↓
Task cancellation
↓
Stop enumeration
↓
Close FileHandle
↓
Release buffers
↓
Stop security-scoped access
↓
UI returns to stable state
```

キャンセル後にbackground scanが残らないことをテストする。
既に返した結果は取消済みの調査範囲として表示する。
再scanでは古い選択・Planを引き継がず、新しいscan IDと結果でReviewする。

Cleanup取消は§20の通り、次のfile操作を開始しない方式とする。
ウィンドウを閉じる際も、実行中の操作結果を確定する前に終了やscope解放を行わない。
失敗・取消・結果画面終了時もboundedな診断以外の一時結果を解放可能にする。

---

# 38. Diagnostics

Diagnosticはmetadataのみ。

記録可:

```text
scan started
scan completed
agent ID
rule ID
artifact counts
aggregate sizes
error codes
timings
```

記録禁止:

```text
prompt
response
reasoning
source code
tool output
credentials
auth tokens
full transcript
```

Diagnostic bufferは件数・byte数ともboundedにする。
可変長のerror messageをそのまま保存せず、定義済みerror codeへ変換する。
個別filename / path・本文・秘密をOSLogにも出力しない。
永続診断を追加する場合は容量上限と保持期間を検証・定義してから採用する。
Cleanup Historyは集計のみ直近100回分、古いものから削除し、手動消去可能とする。

History保存先:

```text
<App Container>/Library/Application Support/History/cleanup-history.json
```

- 1件は §3.1 の保存可能項目のみの固定schema（schema version付き）
- 書き込みは一時fileへの書き出し後にatomic replace。一時fileは失敗時も削除する
- 読込失敗・未知schema version時は破棄して空から再開し、error codeのみ記録する
- 件数 `MAX_HISTORY_ENTRIES = 100` とfile byte上限を両方適用する

---

# 39. Testing Strategy

## Unit

```text
Provider classification
Safety rules
Authorized Root
Symlink policy
Fingerprint
Cleanup plan
Preflight
```

## Integration

```text
synthetic Claude directory
synthetic Codex directory
large directory
permission denied
changed file
symlink escape
active file
cleanup to Trash
```

## Resource

```text
100k+ metadata entries
repeated scans
cancellation
huge JSONL
memory plateau
temporary storage growth
```

## Security

```text
Protected cannot be selected
Unknown cannot move without explicit selection and risk confirmation
credential not opened
root escape rejected
symlink escape rejected
detected changes rejected
identity unavailable rejected
active / unverified session rejected
unknown association rejected
partial scan does not imply complete associations
```

TOCTOUを完全排除したというtest名や保証は用いず、検出可能な変更・root / parent差し替えを拒否することを確認する。
部分移動・取消・同名fileの再生成・Finder復元・Agent再起動後の一覧と再開も検証する。
macOS 26とリリース時の最新対応macOSで、署名済みSandbox buildを実機検証する。

---

# 40. MVP Scope

Agents:

```text
Claude Code
Codex
Cursor（§50。会話のReview移動と表示のみ。Safeなし）
```

Features:

```text
Agent detection
Manual Scan
Storage usage
Artifact classification
Safe / Review / Protected / Unknown / In Use
Filters
File Detail Popover / bounded, paged transcript view（§12）
Reveal in Finder
Activity status display (In Use / Unknown)
Cleanup Review (rule-verified categories only)
Move to Trash (rule-verified categories only)
Cleanup History
Overview のフォルダ設定
```

v0.1は§45のスコープ候補Aを採用する。
Cleanupの対象は§48の対象カタログに従い、4関門を通過したものに限る。
Safe（旧daemon release・`.tmp/git-*`・孤立した関連file・cache類）とReview（会話単位）を同じCleanupで扱う。会話本体だけを別操作で移動する旧方式は廃止した。
Cleanup対象の追加には、ruleの根拠・保存形式・Trash移動後と復元後のAgent挙動の検証を必要とする。
Planの作成時に、移動直前と同じpreflightを実行し、通らない対象はReviewに表示しない。

v0.1以降に回すもの:

```text
Codex DB / index synchronization (§48 D4)
Cleanup of caches and logs whose purpose is not yet verified
```

---

# 41. Non-Goals for MVP

```text
Rust
background daemon
menu bar app
automatic deletion
app-managed undo
transcript search
external / network / cloud-managed storage
remote cleanup-rule delivery
permanent deletion
Full Disk Scan
duplicate finder
system cache cleaner
memory cleaner
malware scanner
AI classifier
Gemini
Kiro
OpenCode
```

---

# 42. Definition of Done

Version 0.1は以下を満たした場合のみ完成とする。

## Functionality

- Claude Code / Codexを検出できる
- Agent別storageを表示できる
- Artifactを分類できる
- Safety Levelを表示できる
- Cleanup前に対象を確認できる
- Trashへ移動できる
- Finderで表示できる
- macOS 26以降のApp Store Sandbox構成で動作する
- 許可rootの手動追加とアクセス未許可の初回フローがある
- sessionと関連fileを表示し、会話単位でCleanup・復元できる（§48）
- 本文は操作時だけ、ページ単位でboundedに読む（§12）
- 上限到達 / 取消 / 読取不能の未完了状態と調査範囲を表示する
- 途中失敗 / 取消で移動済み・失敗・skip・未実行を区別する
- Cleanup対象categoryについて、Finderからの復元後のAgent挙動を対応versionごとに検証する

## Storage

- Transcriptを永続保存しない
- Scan結果を無制限保存しない
- Diagnostic dataがbounded
- Temporary fileを残さない
- Cleanup Historyは集計のみ直近100回、手動消去可能
- 復元記録はpathのみ・直近20回・30日・1MiBで失効、手動消去可能

## Memory

- 大容量ファイルを一括readしない
- Scan queueがbounded
- 並列Task数がbounded
- cancellationでresourceを解放する
- 繰り返しScanでRSSが増え続けない

## Security

- Authorized Root外へ出ない
- symlink escape不可
- credential内容を読まない
- Protected fileをCleanup不可
- Unknown fileは手動選択とリスク確認なしではCleanup不可
- Active / 静止を確認できないfileをCleanup不可
- 紐付け不能・未許可の関連fileをCleanup不可
- 各fileを移動する直前のidentity / root / parent / 変更検証あり
- TOCTOU完全排除を保証しない
- root不要
- Full Disk Access非前提
- Permanent Deleteなし
- Agent設定を書き換えない
- Trash操作を単一Serviceへ集中
- 外部CLIを実行しない
- category別の静止条件と§48の検証項目を対応versionごとに確認済み
- ruleはアプリ同梱、未知の保存形式はCleanup不可

## Feasibility Gate

v0.1で提供する機能とCleanup対象categoryについて、§45の検証が成立していること。
終了の証明は要求しない。会話単位のCleanupは§48の4関門と検証項目に従う。

---

# 43. Final Design Principle

本アプリでは、

> **Storage, memory, and security are first-class product requirements.**

を最重要原則とする。

Cleanerという性質上、

- ストレージを整理するアプリ自身が不要なストレージを消費しない
- 大量のAgentデータを扱うアプリ自身がメモリを浪費しない
- ファイルを削除できるアプリ自身が過剰な権限を持たない

ことを必須とする。

優先順位:

```text
Data Safety
Resource Bounds
Least Privilege
Recoverability
Explainability
Simplicity
```

これらを弱める変更は通常の機能変更ではなく、

```text
Security / Architecture Change
```

として扱い、明示的な設計レビューを必須とする。

---

# 44. Rust Adoption Policy

Rustは現時点では導入しない。

Swift-only実装をまず完成させる。

Rust導入を再検討する条件:

```text
1. Swift Scannerで実測上のperformance bottleneckが発生
2. memory boundsをSwiftで満たせない
3. 数百万file規模を主要ユースケースとして扱う
4. cross-platform CLIとの共通Coreが必要
5. fuzzing等を含む専用parser engineが必要
```

「性能が良さそうだから」という理由だけでは追加しない。

追加による、

```text
complexity
IPC
process management
signing
sandbox
attack surface
maintenance cost
```

も含めて判断する。

MVPの標準構成は **Swift-only** とする。

---

# 45. Pre-Implementation Feasibility Gate

製品仕様はレビュー済みだが、実装可能性は未実証。
`Implementation-ready` とは扱わず、以下を実証してから製品実装に進む。
検証結果と未検証項目は `docs/FEASIBILITY.md` に記録する。

| 検証 | 合格条件 / 記録する根拠 |
|---|---|
| Sandbox / access | 署名済みApp Sandbox buildで標準・カスタムroot選択、`bookmarks.app-scope` による再起動後のbookmark解決、失効・再選択、Trash、scope解放が成立する。実home取得と、許可前に保存先の存在確認ができるかも記録する |
| Agent activity | Claude Code / Codexそれぞれについて、Authorized Root内のmetadata（lock file・mtime・size変化等）で得られる終了根拠と、観測できない経路（CLI process・IDE・Desktop・SSH / devcontainer）を記録する。§21のcategory別要件を満たすかを判定し、稼働・未知version・根拠不足は拒否する |
| Safe candidates | 対応versionごとにSafe条件を満たすpath・用途・再生成根拠・典型容量を実データ相当のsynthetic環境で確認する |
| Session relationships | 対応形式ごとに本体と専用関連fileの根拠を確認。設定・認証・共有memory・未許可・未知対象を巻き込まない |
| Provider consistency | 通常移動・一部移動・再起動・一覧・再開・同名再生成・Finder手動復元の挙動が説明可能。CodexのDB metadataを更新せず成立する範囲も実証する |
| Concurrent changes | root / parent / 対象の差し替え、scan後の変更、活動再検出を拒否。直前検証と標準Trash API間の残存raceを記録する |
| Resource bounds | 巨大JSONL / 改行なしrecord / 多数関連file / 多数root / repeated scan / cancellationでメモリ・queue・保存量がbounded。scan・batch・record・preview・plan・診断の具体的上限を測定して決定する |
| Platform coverage | 最低対応のmacOS 26と、リリース時の最新対応版で署名済みSandbox buildを実機確認する |

検証はsynthetic dataを基本とし、通常のユーザーsessionで破壊的な試行を行わない。
結果は対応Agent version / 保存形式 / macOS / entitlement / 観測範囲 / 副作用 / 制約とともに記録する。

終了確認は成立しないと判断し、2026-10-12に再協議して§48の4関門へ切り替えた。
ユーザーの終了checkbox、古いmtimeだけを単独の根拠としない点は維持する。
Trashのみ・設定変更なし・確認不能禁止を黙って弱めない。

再協議時のスコープ候補（いずれも安全原則は弱めない）:

```text
A. v0.1はInspector（容量把握・分類・Reveal in Finder）と、§21で根拠を実証できたcategoryのCleanupに限定する。
   session Cleanupは根拠を実証できたAgent / versionから後続versionで追加する
B. Direct配布（非Sandbox）を追加し、process観測が可能な構成でのみsession Cleanupを提供する
C. 上記が不成立ならCleanupを持たないInspectorとしてリリースする
```

---

# 46. Research References

一次資料で確認した制約と、今後の実証が必要な部分を区別する。

- [Apple App Sandbox file access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox): フォルダ選択・bookmark・security-scoped access。
- [Apple Trash API](https://developer.apple.com/documentation/foundation/filemanager/trashitem%28at%3Aresultingitemurl%3A%29): 個別URLの同期Trash操作。batch transactionやexpected identity指定を提供するAPIではない。
- [Apple secure file operations](https://developer.apple.com/library/archive/documentation/Security/Conceptual/SecureCodingGuide/Articles/RaceConditions.html): pathを検証してから操作する間のrace。
- [Apple fileResourceIdentifier](https://developer.apple.com/documentation/foundation/urlresourcevalues/fileresourceidentifier): opaque identifier。文字列化比較の契約はない。
- [Swift SE-0314](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0314-async-stream.md): AsyncStreamのbuffer / drop / yieldの性質。
- [Swift AsyncThrowingStream implementation](https://github.com/swiftlang/swift/blob/main/stdlib/public/Concurrency/AsyncThrowingStream.swift): continuation型の既定unbounded bufferとpull型unfolding。
- [Apple APFS overview](https://developer.apple.com/documentation/foundation/about-apple-file-system): clone / snapshot / sparse file / shared blockと容量計算の制約。
- [Apple storage guidance](https://support.apple.com/en-ie/102624): Trashに移しただけでは空き容量が増えない。
- [Claude directory reference](https://code.claude.com/docs/en/claude-directory): 保存データ・関連用途・削除時の損失。cacheという名前だけで再生成可能とは扱わない。
- [Claude session documentation](https://code.claude.com/docs/en/agent-sdk/sessions): transcriptによるsession再開。
- [Claude agent view](https://code.claude.com/docs/en/agent-view): `agents --json` による状態照会。外部CLI実行はMVPで採用しない（§2）。
- [Codex App Server](https://learn.chatgpt.com/docs/app-server): 公式 `thread/delete` はrollout・関連metadata・子threadを扱う。`thread/list` は既定でmetadata repairを行うため、純粋なread-only照会と仮定しない。外部CLI / App Server実行はMVPで採用しない（§2）。

# 48. クリーンの安全モデル（2026-10-12合意）

安全の根拠を「Agentが終了したことの証明」から、次の4関門に切り替える。
Sandboxではprocessを観測できず、証明を要求する設計ではCleanup対象が0件になるためである。
§16 / §19 / §20 / §21 / §33 / §40 / §45の該当箇所はこの節に合わせて改訂済み。検証の記録は `docs/FEASIBILITY.md` に残す。

| 関門 | 条件 |
|---|---|
| 識別 | 同梱ruleがpathの形・用途・失うものを定義している。一致しないものはUnknown |
| 静止 | lockを保持していない、かつ対象の全fileが静止期間のあいだ変更されていない。照会できない場合はIn Use |
| 単位 | 会話は本体と専用関連fileを1単位で動かす。1件でも関門に落ちたら単位ごと動かさない |
| 復元 | Trashへの移動のみ。移動先を記録し、アプリから単位ごとに元へ戻せる |

4関門すべてを通った対象だけを動かす。fail-closed（§3.4）は維持する。

例外（2026-10-12合意）: Unknownのfileは「識別」を満たさないが、ユーザーが1件ずつ選び、Reviewでリスクを確認した場合に限り移動できる。
- 自動選択・一括提案には含めない。一覧で選択したものだけをPlanに入れ、確認がなければCleanupSessionが拒否する。
- 単位は個別のregular fileのみ。24時間の静止、root・path・symlink・hard link・fingerprintの検証、Trash移動と復元記録は他と同じ。
- Protected（設定・認証・DB・memory・plugin・共有履歴・symlink）とIn Useは、この例外でも選択できない。

決定事項:

- D1: 4関門に切り替える。会話本体だけを別操作で移動する旧方式は廃止する。
- D2: 静止期間は会話が24時間、Safe項目が7日。経過日数による一括選択は Overview の1日〜最古の会話のスライダー（7 / 30 / 90 / All）で行う。会話の古さは本文と専用関連fileの最新日時。
- D3: 会話の単位は、本体とIDで紐付く専用関連file。共有memory・履歴・DBは含めない。Reviewに内訳を表示する。
- D4: v0.1はCodexのDB / indexに触れない。一覧情報と内容の写し（`thread_history_1.sqlite`）がDBに残ることをReviewに明記する。検証1の結果で再判断する。
- D5: `trashItem` の移動先URLと元pathを復元記録として保存し、単位ごとに戻す。pathとAgent folderのdevice/inodeのみ・直近20回・30日・1MiBで失効・手動消去可。folderを削除して追加し直した場合（root IDが変わる）は、device/inodeが一致するrootへ戻す。アプリはコピーを持たず、Trashを空にした後は復元できない。
- D6: Codexの旧daemon releaseは、`current` と直前の1版を残し、それより低いversionをSafeとする。静止期間は適用しない（file の mtime は導入時刻であり、古さではなくversionで識別するため）。検証2のうち起動・再起動・更新確認が通ったため有効にした（`docs/FEASIBILITY.md`）。
- D7: 設定file（`~/.claude.json` / settings）の掃除は扱わない。
- D8: Cursorには検証済みのSafe ruleがない。cursor-agentの旧版はCodex D6と同じ形（`.local/bin/cursor-agent` のsymlinkが指す版と直前の1版を残す）だが、移動後に再取得・起動できるかを検証するまではUnknownとする（§50）。

対象カタログ:

| 対象 | 区分 | 根拠 | 単位 |
|---|---|---|---|
| Codex 旧daemon release | Safe | `current` より低いversion、かつ直前の1版ではない。再取得できる | release directory |
| Codex `.tmp/git-*` | Safe | `HEAD` と空の `objects/`・`refs/` だけの構造、かつ7日以上変更なし | directory |
| 孤立した関連file | Safe | 同じIDの会話本体がどこにもない、かつ7日以上変更なし | IDごと |
| Claude 会話 | Review | 本体 + `<id>/subagents`・`tool-results` + `file-history/<id>` + `session-env/<id>`。全fileが24時間静止 | 会話 |
| Codex 会話 | Review | rollout + `generated_images/<id>`。lockなし、かつ24時間静止 | thread |
| Codex `cache/`・`models_cache.json` | Safe | 欠落時はcache missとして再取得する（codex-rsのsource。TTLは5分〜3時間）。7日以上変更なし | file |
| Claude `cache/`・`shell-snapshots/`・`debug/`・旧版の `todos/` `statsig/` `logs/` `image-cache/` | Safe | 公式directory referenceが「削除しても失うものなし」と記載。7日以上変更なし | file |
| Claude `telemetry/`・`plans/` | Unknown | telemetryは公式資料に記載なし。plansはAgentには不要だがユーザーが読み返しうる | — |
| Cursor 会話 | Review | `projects/<slug>/agent-transcripts/<id>/<id>.jsonl`。lockの根拠なし、24時間静止 | 会話（本体のみ） |
| Cursor の cache・log・cursor-agent 旧版・`agent-tools/`・`terminals/` | Unknown | 再生成・再取得を未検証（§50） | — |
| DB、`.tmp/plugins`、設定、認証、memory、履歴、symlink | Protected | 現行どおり | — |

実装前の検証（synthetic dataと隔離した `CODEX_HOME` / 疑似Trashで行う）:

1. Codex: rolloutがないthreadを一覧・再開したときの挙動。DB行が消えるか、壊れた項目として残るか。
2. Codex: 旧releaseをTrashへ移した状態でdaemonの再起動・更新が正常に進むか。→ 0.162.1で起動・再起動・更新確認（更新なし）は正常。新版を実際に取得する更新は未確認。
3. Claude: 1日以上放置した開いたままのsessionに入力したとき、移動済みJSONLのpathに何が書かれるか。
4. Trashから元のpathへ戻した会話を、各Agentが一覧・再開できるか。
5. 署名済みSandbox buildで、`trashItem` の移動先URLから元へ戻せるか。→ ad-hoc署名のSandbox Debug buildで、同一起動内・再起動後とも成功（`docs/FEASIBILITY.md`）。配布用署名では未確認。

やらないこと: 永久削除、Trashを空にする操作、定期実行、worktreeとbuild生成物の削除、ユーザー定義の除外リスト、mtimeだけを根拠にしたSafe判定。

# 49. UI リデザイン（2026-10-12）

現行仕様は `docs/UI_REDESIGN.md`。
両 Agent の対象は1つの確認シートにまとめる。失敗・Stop で全 Agent の残りを停止する。
安全モデルは§48を維持し、日数判定と対象量の表示をスキャン集計・確認計画で統一する。

# 50. Cursor（2026-10-20）

Cursor IDE / cursor-agent のデータを、Claude Code・Codexと同じ `AgentProvider` で扱う。Providerは1つ（`CursorProvider`）で、rootの中身から種類を判別する。

| root | 必須 | 判別 | 主な中身 |
|---|---|---|---|
| `~/.cursor` | 必須（標準の案内先） | `ide_state.json` / `cli-config.json` / `skills-cursor` のいずれか | 会話（`projects/<slug>/agent-transcripts/`）、tool出力、端末出力、拡張機能 |
| `~/Library/Application Support/Cursor` | 任意（フォルダ設定で `~/.cursor` の下に折りたたんで表示し、登録後も同じ位置に出す） | `User/globalStorage` があり、`AgentStores` か `User/globalStorage/anysphere.*` がある | IDEの会話DB（`state.vscdb`）、cursor-agent本体、Electronのcache・log |

- 2つ目のrootは、許可しなくても1つ目だけで動く。Sandboxでは許可したfolderの中しか読めず、`~/.cursor` から2つ目へのsymlinkもないため、別に許可を求める。
- 会話: `agent-transcripts/<id>/<id>.jsonl` をReviewの会話単位とする。専用の関連directoryは定義せず、本体だけを移動する（空になった `<id>/` は残る）。同じdirectory内の他のfileは関連fileとし、本体がなければ孤立した関連fileとしてSafe。
- 会話の記録形式は `{"role", "message": {"content": [text | tool_use]}}` と `{"type": "turn_ended"}`。user発言の題名は `<user_query>` の中身。cwdは記録されないため、projectは `<slug>` で分ける。
- `Backups/`（未保存のエディタ内容）・`User/History/`（ローカル履歴）・`User/globalStorage`・`User/workspaceStorage`・Electronの状態file・Cookie等はProtected。Electronのcache・`logs/` はUnknown。
- IDEの会話（`state.vscdb` の `cursorDiskKV`）はDBのためProtected。開かず、容量だけを表示する（§48 D4と同じ扱い）。
- 稼働の根拠（lock）は見つかっていない。会話は静止期間（24時間）だけで判定する。
- Cursorの日次cleanup marker（`projects/.agent-data-cleanup-<date>`）はProtected。Cursor自身が会話を整理している可能性があるため、移動前後の挙動は未検証。
- 確認した版: Cursor 3.24 / cursor-agent 2026.10.01（実データはこのMac1台、会話2件）。
