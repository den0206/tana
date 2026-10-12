# UI リデザイン — 設計と実装案（2026-10-12 決定）

Agent Sweep の UI を作り直すための設計です。安全モデル（`design.md` §48 の4関門・分類・復元記録）は変えません。変えるのは見た目と、ユーザーが掃除する対象を選ぶ流れです。

HTML モックは `docs/mockups/index.html` をブラウザで開くと一覧で見られます。各モックは操作できます。数値と会話は見本です。

## 1. 決定事項

- テーマは「T1 Paper Lime」。生成りの紙色の背景に、ライム色を強調色として使います。黒の面は使いません。
- 画面は Overview / Claude Code / Codex / Recently moved の4つです。Settings シーンは廃止します。
- Overview では、スライダーで「直近 N 日の会話を残す」と決めてから、その場で Move to Trash を押せます。
- Agent 画面では、4種別をタブで選びます。会話はチャットの吹き出しで一覧し、他の3種別は既存のファイルツリーで表示します。
- Move to Trash シートは既存の `CleanupReviewView` と同じ内容で、見た目だけを新しいテーマに合わせます。
- 復元（Recently moved）は Agent ごとのシートをやめ、サイドバーの1画面にまとめます。

## 2. 画面構成とナビゲーション

```
NavigationSplitView
├─ Sidebar
│   ├─ Overview
│   ├─ AGENTS
│   │   ├─ Claude Code   (合計サイズ)
│   │   └─ Codex         (合計サイズ)
│   └─ Recently moved    (件数)
└─ Detail
    ├─ OverviewView
    ├─ AgentDetailView(agent)
    └─ RecentlyMovedView
```

`AppRoute` に `case recentlyMoved` を追加します。Inspector 列は廃止します。代わりにファイル詳細はポップオーバーで出します（§5.4）。

| 現在 | 新しい UI |
|---|---|
| Settings シーン（フォルダ設定・記録の消去） | フォルダは Overview 下部へ移し、記録の消去は Recently moved へ移す |
| Removability の4タイル | Agent 画面のタブ |
| 会話のツリー表示 | 吹き出し一覧（プロジェクトの一覧を左に置く） |
| 常設 Inspector | ファイル名を押すとポップオーバー |
| Agent ごとの Restore シート | サイドバーの Recently moved |
| シートの「Select Conversations」メニュー（7/30/90） | 廃止。Overview のスライダーと Agent 画面の選択で置き換える |
| By Safety の集計 | 廃止 |

## 3. ビジュアルトークン

`Color` の拡張としてアセットカタログに定義します。ダークモードは今回の対象外です（§9）。

| 名前 | 値 | 用途 |
|---|---|---|
| `paper` | `#f7f6f2` | 本文の背景 |
| `sidebar` | `#efede6` | サイドバーの背景 |
| `card` | `#ffffff` | カード・シートの面 |
| `line` | `#e2dfd6` | 区切り線・カードの縁 |
| `ink` | `#17181b` | 本文の文字 |
| `muted` | `#66655f` | 補足の文字 |
| `lime` | `#c8f560` | 強調（見出しの日数マーカー・ロゴ・未読バッジ） |
| `limeInk` | `#4a7a00` / 濃い方 `#2f5200` | ライム上の文字・リンク |
| `bubbleSelected` | `#e2f2b8` | 選択した会話の吹き出し |
| `check` | `#5e9600` | 丸チェックの塗り |
| `safe` | `#7cb518` | Safe to remove |
| `review` | `#e08a00` | 会話（Review） |
| `unknown` | `#8e63e0` | Not verified |
| `keep` | `#b9b6ad` | Kept（Protected / In Use） |

- アプリの文字はシステムフォントです。モックは Web 表示のために Geist を使っています。
- 角丸はカードとシートが 14〜16pt、ボタンが 10pt、吹き出しが 16pt です。チップは丸型です。
- 主ボタンと選択中のプリセットは `ink` の背景に `paper` の文字です（モックと同じ）。黒い面はこの小さな部品だけに限ります。危険な操作は文言で示し、赤い面は使いません。
- 影は控えめに、縁の線 1pt と薄い影だけを使います。

## 4. Overview

モック: `overview.html`（状態: `?scanState=firstRun` / `scanning` / `incomplete`）

### 4.1 構成

1. ヘッダー: 「Overview」、最終スキャン時刻、右に **Scan All Agents**（スキャン中は Cancel Scan）。
2. スライダーカード:
   - 見出し: 「直近 **N 日**（または N 週）の会話を残し、それより古い会話を Trash へ移す」。
   - 値が 14 日以上かつ 7 の倍数なら「N weeks」と表示します。
   - プリセット: `7 days` / `30 days` / `90 days` / `All`。`All` は 1 日を意味し、見出しを「24 時間より前の会話をすべて移す」に切り替えます。
   - 範囲は 1 日から最も古い会話の日数までです。最大値はユーザーごとに違います。
   - 週ごとの会話量の棒グラフを並べ、しきい値より古い棒をライムにします。
   - 下に移す量（会話の件数とサイズ）と、Safe 項目の件数とサイズを出します。
   - **Move to Trash…** を押すと、対象を選んだ状態でシートを開きます。
3. Agent ごとの行: 合計、会話、Safe の量。押すと Agent 画面へ移ります。
4. フォルダの状態（Settings から移したもの）: Agent ごとのフォルダ、許可状態、Choose / Reselect / Remove。

### 4.2 状態

| 状態 | 表示 |
|---|---|
| 初回（フォルダ未許可） | スライダーの代わりにフォルダを選ぶ案内を出す。Scan は無効 |
| スキャン中 | 件数つきの進行表示と Cancel Scan。スライダーは無効 |
| 途中で終了 / 許可切れ | 「部分的な集計です」と注意を出し、該当フォルダに Reselect を出す |
| 完了 | 通常表示 |

### 4.3 Move to Trash の対象

- 会話: `modifiedAt < now - N日` かつ静止期間（24 時間）を満たすもの。In Use は含めません。
- Safe 項目: すべて含めます（Safe の静止期間 7 日は Planner 側で判定済みです）。
- Not verified: 含めません（§48 のとおり、ユーザーが自分でチェックしたものだけです）。
- 対象が両 Agent にまたがる場合は、Agent ごとに順にシートを開きます（Claude Code → Codex）。1つ目のシートを閉じると次の Agent のシートを開きます。途中で Cancel した場合は残りも開きません。既存の `CleanupState` が Agent 単位なので、モデルはそのまま使えます。

## 5. Agent 画面

モック: `choose.html`（`?agent=codex`、`?startTab=safe|unknown|keep`、`?startTab=safe&startPop=f-sh1`）

### 5.1 ヘッダーと操作行

- タイトル（Claude Code / Codex）とフォルダのパス。
- タブ: **Conversations** / **Safe to remove** / **Not verified** / **Kept**。各タブに件数とサイズを付けます。
- 操作行: 合計サイズ、選択の要約（「12 conversations · 3 files」）、**Rescan**（この Agent だけを再スキャン）、**Move N Selected to Trash…**。
- 何も選んでいない場合、ボタンは「Move to Trash…」になり、既存と同じく Safe 全件と会話（未選択）でシートを開きます。

### 5.2 Conversations タブ

- 左: プロジェクトの一覧（プロジェクト名、会話数、サイズ）。先頭は「All projects」です。
- 右: 会話の吹き出しを新しい順に並べ、日付の区切りにはニュートラルな丸いチップを使います。
- 吹き出しの中身:
  - 左上に丸チェックがあります。選択すると吹き出しが `bubbleSelected` になります。
  - 本文は最初のユーザー発言（`SessionInfo.title`、最大 120 字）です。
  - メタ情報は吹き出しの中に入れます（時刻、プロジェクト、サブエージェントの有無）。右下にサイズを出します。
  - 「N files move with it」のトグルを押すと、添付ファイルのタイルを開きます。既定では閉じています。
- In Use の会話は灰色にし、鍵アイコンを付けて選択できなくします。
- 静止期間（24 時間）内の会話も同じく選択不可にし、「Active in the last 24 hours」と出します。
- ターン数は表示しません。`SessionHead` は先頭 1MB しか読まないので数えられないためです。

### 5.3 他の3タブ

既存の `AgentContentList` のファイルツリーをそのまま使い、見た目だけ合わせます。

| タブ | 初期選択 | 選択 |
|---|---|---|
| Safe to remove | 全選択 | 三状態チェック（フォルダ単位） |
| Not verified | 未選択 | 三状態チェック。移動時にリスク確認 |
| Kept | — | 選択不可。鍵アイコンと理由（Protected / In Use）を出す |

### 5.4 ファイル詳細ポップオーバー

ファイル名を押すと `.popover` で開きます。表示する項目は既存の `ArtifactInspectorView` と同じです（パス、サイズ、更新日時、分類、判定の根拠、移動の単位）。ほかに「Reveal in Finder」を置きます。

## 6. Move to Trash シート

モック: `choose.html?startSheet=review|running|done|partial`

既存の `CleanupReviewView` のフェーズ（preparing / reviewing / running / finished）と内容をそのまま使い、見た目だけを変えます。

- reviewing:
  - 種別ごとのグループ（会話、Safe、Not verified）と、行ごとのサイズを出します。
  - 会話の内訳（D3）も出します。
  - Codex の場合は D4 の注意（DB と `thread_history_1.sqlite` に写しが残ること）を出します。
  - Not verified を含む場合は、リスク確認のチェックを入れないと実行できません（`needsUnverifiedConfirmation`）。
  - 「Select Conversations」メニューは削除します。
- running: 進捗バー、各行の状態、**Stop**（`stopCleanup`）。
- finished:
  - 全件が移った場合は合計と「View in Recently moved」を出します。
  - 一部だけ移った場合は Skipped / Failed を行ごとに出し、理由（`CleanupSkipReason`）も出します。

## 7. Recently moved

モック: `restore.html`

- 掃除ごとのカード（日時、Agent、件数、サイズ）。展開すると単位ごとの行と **Put Back** が出ます。
- Trash から消えた単位は「Not in Trash」と表示し、Put Back を無効にします。
- 下部に「Records cover the last 20 cleanups and expire after 30 days」と **Clear Records…** を置きます。Clear Records は確認ダイアログを経由します。
- 記録がない場合は空の状態を出します。

## 8. SwiftUI の実装案

### 8.1 ファイル単位の変更

| ファイル | 変更 |
|---|---|
| `Navigation/AppRoute.swift` | `case recentlyMoved` を追加 |
| `Navigation/RootView.swift` | サイドバーに Recently moved を追加、Inspector 列を削除、テーマ色を適用 |
| `App/AgentSweepApp.swift` | `Settings { SettingsView() }` を削除 |
| `Features/Overview/OverviewView.swift` | 作り直す: `KeepDaysCard`（Slider + プリセット + 棒グラフ）、`AgentSummaryRow`、`FolderAccessSection` |
| `Features/Agents/AgentDetailView.swift` | `RemovabilityTile` を削除し、`AgentTabBar` + `AgentActionRow` に置き換え |
| `Features/Agents/ConversationsPane.swift`（新規） | `ProjectRail` + `SessionBubbleRow` + `SessionFilesTiles` |
| `Features/Agents/AgentContentList.swift` | 会話ツリーを削除し、Safe / Not verified / Kept のツリーだけ残す |
| `Features/Agents/FileDetailPopover.swift`（新規） | `ArtifactInspectorView` の中身を移す |
| `Features/Cleanup/CleanupReviewView.swift` | 見た目を変更し、Select Conversations メニューを削除 |
| `Features/Cleanup/RecentlyMovedView.swift`（新規） | `RestoreView` を全体1画面にし、Clear Records を移す |
| `Features/Settings/SettingsView.swift` | 削除（フォルダ設定部分は `FolderAccessSection` に移す） |
| `Inspector/ArtifactInspectorView.swift` | 削除（ポップオーバーへ移す） |
| `Theme/Palette.swift`（新規） | §3 の色、`LimeButtonStyle`、`PillStyle`、`RoundCheck` |

### 8.2 AppModel の API との対応

| UI の操作 | AppModel |
|---|---|
| Scan All Agents / Cancel Scan | `startScan(agents: AgentID.allCases)` / `cancelScan()` |
| Agent 画面の Rescan | `startScan(agents: [agent])` |
| 吹き出しやツリーのチェック | `cleanupSelection`（`cleanupGroupID(for:)` で単位 ID を引く） |
| Move N Selected to Trash… | `reviewCleanup(for: agent)` |
| Overview の Move to Trash… | 新規 `reviewCleanup(for:keepDays:)`（§8.3） |
| シートの実行 / Stop / 閉じる | `runCleanup()` / `stopCleanup()` / `closeCleanup()` |
| Put Back | `restore(groupID:in:)` |
| Clear Records… | `clearRestoreRecords()` |
| フォルダ選択・削除 | `addFolder(for:)` / `removeRoot(_:)` |
| 状態表示 | `scanState`、`lastCompletion`、`RootStatusLine` の `granted(detected:)` / `needsReselect` |

### 8.3 追加が必要なもの

1. **`reviewCleanup(for:keepDays:)`**
   - 既存の `reviewCleanup(for:)` と同じ流れで計画を作ります。
   - 違うのは `deselected` の初期化で、`selectConversations(olderThanDays:)` と同じ判定を使い、`keepDays` より古い会話を選択済みにします。
   - 両 Agent に対象がある場合のため、AppModel に `pendingSweepAgents: [AgentID]` を持たせます。`closeCleanup()` の後に次の Agent があれば、同じ `keepDays` でその Agent の `reviewCleanup` を開きます。Cancel したら列を空にします。
   - `selectConversations` 自体は UI から呼ばなくなります。内部用として残すか、この関数に統合します。
2. **最も古い会話の日数**: スライダーの最大値に使います。`ScanResultStore` の `SessionSummary.modifiedAt` の最小値から計算します。
3. **週ごとの会話量**: 棒グラフに使います。`SessionSummary` の `modifiedAt` と `bytes` を週ごとに集計します。
4. **会話ごとのファイル内訳**: 吹き出しのタイルに使います。
   - スキャン結果の `SessionSummary.fileCount` / `bytes` で件数と合計を出します。
   - 種別の内訳（subagents / tool-results / file-history / session-env、Codex では rollout / generated_images）は、`CleanupPlanner` が作る単位から取ります。ただし計画はシートを開くまで作られないので、**スキャン時に集計して持ちます**。
   - `SessionSummary` に `parts: [SessionPartKind: ScanTotal]` を追加し、`addToSession` で種別ごとの件数とバイト数を足します。
   - 持つのは種別ごとの合計だけで、ファイルの一覧は持ちません。会話1件あたりの増加は種別の数（最大5）に比例する一定量なので、メモリ上限（design §3.2）に影響しません。
   - 種別は Provider が相対パスから判定します。Claude は transcript / subagents / tool-results / file-history / session-env、Codex は rollout / generated_images です。
   - 吹き出しのタイルは種別ごとに1枚（名前・件数・サイズ）です。個々のファイルを見たい場合はシートの内訳（D3）で確認します。
5. **プロジェクトごとの集計**: `SessionInfo.projectID` / `projectPath` で会話をまとめます。
6. **In Use / 静止期間内の判定**: `SessionSummary.inUse` と `modifiedAt` で判定します。どちらも既にあります。

### 8.4 作業の順番

1. テーマ（`Palette.swift`、ボタンとチェックのスタイル）を作り、既存画面に当てる。
2. ナビゲーションを変える: Recently moved を追加し、Settings と Inspector を削除する。
3. Agent 画面のタブと、Safe / Not verified / Kept のツリーを作る。
4. Conversations タブ（プロジェクト一覧と吹き出し）を作る。
5. Overview を作り直す（スライダー、`reviewCleanup(for:keepDays:)`、フォルダ）。
6. シートの見た目を変え、Select Conversations メニューを削除する。
7. 各状態（初回・スキャン中・途中終了・一部失敗）をモックと突き合わせて確認する。

## 9. 決まっていないこと

決定済み: Overview から両 Agent を掃除するときは Agent ごとに順にシートを出す（§4.3）。会話ごとのファイル内訳はスキャン時に種別ごとの合計として持つ（§8.3）。

- ダークモードの配色。
- Settings を廃止した後の「⌘,」の扱い。Overview のフォルダ部分へ移動させるかどうか。

## 10. `design.md` §48 への影響

- D2: 一括選択は「7 / 30 / 90 日」から「1 日〜最も古い会話までのスライダー（プリセット 7 / 30 / 90 / All）」に変わります。静止期間（会話 24 時間、Safe 7 日）は変わりません。
- Overview から直接 Move to Trash できます。このとき Safe 項目も含めます。Not verified は含めません（§48 のとおり）。
- シートの Select Conversations メニューを廃止します。
- 復元はサイドバーの1画面に移ります。記録の条件（直近 20 回・30 日・手動消去可）は変わりません。
- Settings シーンを廃止し、フォルダ設定は Overview に、記録の消去は Recently moved に移します。
- Inspector はポップオーバーに置き換えます。
- Agent 画面ごとに Rescan を置きます。
