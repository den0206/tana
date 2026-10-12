# UI — Paper Lime

現行 UI の仕様。安全条件は `design.md` §48、実機検証の記録は `FEASIBILITY.md`、未検証項目は `PROGRESS.md` を参照してください。

## 画面とテーマ

- 2列の `NavigationSplitView`。Overview / Claude Code / Codex / Recently moved。
- Settings シーンと常設 Inspector は廃止。フォルダ設定は Overview、ファイル詳細はポップオーバー。
- ⌘, は Overview のフォルダ設定へ移動。
- ライト配色に固定。配色の正本は `app/AgentSweep/Theme/Palette.swift`。
- Paper `#f7f6f2`、Sidebar `#efede6`、Card `#ffffff`、Line `#e2dfd6`、Ink `#17181b`、Muted `#66655f`、Lime `#c8f560`、Selected bubble `#e2f2b8`。
- システムフォント、カード・吹き出しは16pt、ボタンは10ptの角丸。強調色だけで状態を伝えず、文言・アイコン・選択状態を併記。

## Overview

- Scan All Agents / Cancel Scan、最終スキャン時刻と状態を表示。
- 初回はフォルダ許可の案内。Agent ごとに Choose / Add Folder / Reselect / Remove。
- Reselect は登録 ID を保って bookmark を交換。古い復元記録と元フォルダの対応を維持。
- スライダーで直近 N 日を残す。1日〜最古の会話の日数（切り上げ）。プリセット7 / 30 / 90 / All。
- All は「24時間より前の会話すべて」。静止期間を短縮しない。
- 会話なし・全会話が24時間以内ならスライダーを無効化。範囲外のプリセットも無効化。Safe だけの移動は可能。
- 日数が14以上で7の倍数なら週表示。
- 棒グラフは会話容量の週次集計。最大26本、最後の区分に25週より古いものをまとめる。週単位の色は目安であり、正確な対象は下の推定値と確認シートで表示。
- 会話の古さは本文と専用関連ファイルの最新更新日時。`modifiedAt < now - N日`、全体が Review、24時間の静止を満たす会話を推定に含める。
- Safe は含める。Not verified は含めず、Agent 画面の手動選択も引き継がない。
- 容量は**推定**。保持・集計・計画の上限、読取不能、再検証で対象が減ることを説明。
- スキャン中は日数と移動操作を無効化。取消・途中終了は部分結果と調査範囲・理由を表示。

## Agent 画面

- Conversations / Safe to remove / Not verified / Kept の4タブ。件数と論理サイズ、Rescan、選択件数を表示。
- Conversations は本文が存在する会話すべてを最新更新日時の新しい順に表示。使用中の会話もこのタブにあり、選択不可。
- 左にプロジェクト一覧、右に日付区切りと吹き出し。最初のユーザー発言、時刻、ID、サブエージェント情報、容量を表示。
- 展開すると種別ごとのファイル件数と容量を表示。個別ファイル一覧や全本文は保持しない。
- 未知の日付・使用中・24時間以内の会話は選択不可。会話は初期選択OFF。
- 種別は Provider が path から取得。Claude は transcript / subagents / tool-results / file-history / session-env / other、Codex は rollout / generated_images。
- 他の3タブはファイルツリー。本文のない孤立関連ファイルはこちらに残す。会話を重複表示しない。
- Safe はスキャン完了時に一覧で選択可能なグループを初期選択。フォルダは三状態チェックで、一覧に保持されたグループだけを選ぶ。
- Not verified は未選択。明示的な選択と確認シートでのリスク確認が必要。
- Kept は選択不可。理由、使用状態、ルールはファイル詳細で確認。
- ファイル名の操作は詳細ポップオーバー。path、日時、容量、判定と根拠、移動の単位、Reveal in Finder を表示。

## 1つの確認シート

- Overview は両 Agent の対象を**1つのシート**にまとめる。Agent 画面はその Agent のみ。
- 準備は Agent ごとに順次行い、全計画ができたら確認へ進む。
- Agent → Conversations / Safe / Not verified の区分で表示。各行の選択と会話の移動内訳を確認できる。
- シートの量は検証済みの実際の移動対象。一括提案では計画外の Safe ファイル数と、検証・計画上限で除外された候補数を明示。フォルダ単位が含む未掲載ファイルは移動対象に数え、除外扱いにしない。
- 日数判定はスキャン集計と計画の両方で本文・専用関連ファイルの最新日時に統一。計画では関連ディレクトリの実際の snapshot を使う。
- Not verified のリスク確認なしでは実行不可。Overview からはそもそも計画へ入れない。
- Agent の CLI・IDE 拡張・アプリの終了を要求。Codex の DB / index を更新せず、一覧と内容の写しが残ることを明示。
- 実行は Claude Code → Codex。各 Agent の既存 preflight を維持。
- **移動の失敗または Stop は全 Agent の残りを停止**。検証による Skip はその対象を飛ばして続ける。
- 実行中は閉じられない。進捗、Stop、Moved / Skipped / Failed / Not attempted と理由を表示。
- 結果から Recently moved へ移動できる。シートを閉じた後、実際に試行した Agent をまとめて再スキャン。
- 復元記録は Agent ごと。別 Agent の対象や戻し先を混ぜない。

## Recently moved

- 全 Agent の復元記録を新しい順に表示。日時、Agent、グループ数、容量、失効日を持つカード。
- 展開すると元 path と関連フォルダ数、Put Back。
- Trash の存在は画面表示・アプリ再アクティブ化・Refresh status で照会する。
- 全単位の消失が確認された場合は Not in Trash、Put Back は表示しない。一部が存在する場合は部分状態を表示し、復元処理の再検証で既に戻った単位を除いて再試行できる。
- 権限不足などは確認不能として表示し、消失と断定しない。復元処理の再検証で失敗した場合は理由と Finder を案内。
- 復元は上書きしない。成功したグループは記録から除き、該当 Agent を再スキャン。
- 直近20回・30日・path のみ。Clear Records は確認ダイアログを経由。Trash の中身は消さない。

## 資源上限と検証

- ファイル一覧は Agent / Safety ごとに最大500件、会話集計は全体で最大10,000件。
- 会話は root ID と会話 ID で区別し、同じ会話 ID が別フォルダにあっても合算しない。
- 内訳は固定8種別の合計だけ。件数に比例したファイル配列は会話へ追加しない。
- 計画は Agent ごとに既存の500単位・10,000 snapshot エントリ・4MiBの計数上限。両 Agent のシートでは最大2計画。これは実測RSSの上限ではない。
- 回帰テスト: 日付の統一、関連ファイルの活動、スライダー端点、孤立ファイル、bounded な棒グラフ、Agent 間の失敗・Stop、復元記録の分離。
- macOS / Xcode での型検査・ビルド・画面操作・Sandbox 確認は実機検証が必要。Linux の構文検査や移植した Core テストで代替できない。
