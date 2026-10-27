---
name: review-for-merge
description: tana の変更をマージ前にレビューし、design.mdとの整合、Sandbox、session関連ファイル、Trash、resource上限、必要な検証を確認する。レビューだけでは編集・コミットしない。
---

# tana のマージ前レビュー

[design.md](../../../design.md) を仕様の正として、変更箇所の呼び出し元・状態遷移・取消・解放・関連テストまで確認する。

## レビュー範囲

- Gitがある場合はstatus、staged / unstaged diff、関連untracked filesを確認する。比較元は指定を優先し、なければ存在するmainとの差分を使う。mainやGitがなければ対象ファイルを読んで範囲を明記する。
- AGENTS.md / CLAUDE.md / README.mdは存在するものだけ読む。未作成のtoolchainやスクリプトを必須コマンドとして扱わない。

## このPJで確認する点

- **配布・構成**: macOS 26以降、初回からApp Store / Sandbox、Swift-only。独自Helper / 常駐processなし。MVPでは外部CLIを実行しない（design §2）。
- **権限・境界**: 明示選択した内蔵の通常local rootのみ。read/write bookmark、失効、root / parent / symlinkの直前検証、全経路でのscope解放。root / Full Disk Accessに依存しない。
- **対象・紐付け**: 会話はReview・初期選択OFF。本体と専用関連directoryを1単位で提示・移動し、1件でも検証に落ちれば単位ごと移動しない（§48）。紐付け不能・共有memory・設定・認証・DBを巻き込まない。Unknownはユーザーの選択とReviewでの確認がある個別fileに限る。directory単位の移動は、ruleで定義した対象に限り§14の条件（全entryの列挙・検証、上限、直前の再列挙、外を指すsymlinkなし）を満たす場合だけ認める。
- **静止・変更確認**: 終了の証明は要求しない。静止期間（会話・Unknownは24時間、Safeは7日）とproviderのlock照会で判定し、照会不能はIn Use。mtimeや名前だけをSafeの根拠にしない。identity / type / size / mtime / ctime / rule / rootを各unit直前に検証し、TOCTOU完全排除や終了確認済みと誤記しない。
- **Trash・回復**: TrashServiceだけが標準Trash APIを使用。途中失敗と取消は後続を停止し、実行中操作の結果を確定。移動済み・失敗・skip・未実行を区別。再試行は再scan / Review。復元は記録した移動先から単位ごとに行い、上書きしない。DB更新なしでのAgent一覧・再開・復元の互換性根拠があるか。
- **resource・privacy**: pull型batch、bounded Task / queue / Artifact Store / Plan / JSONL record / preview / CLI出力。本文・credentialを診断や永続cacheへ残さない。永続化するpathは復元記録（直近20回・30日）だけ。会話の題名とprojectはメモリ内のみ。履歴は集計のみ直近100回。取消・対象変更・終了でresourceを解放する。
- **表示**: 未完了と調査範囲、論理サイズと移動成功量を正しく表示。未完了を総使用量、Trash移動を解放容量としない。本文は開いた会話だけページ単位のbounded read（design §12）で、閉じたら解放する。アクセシビリティを保つ。
- **実現性gate**: 設計§45の証拠と上限値が未確定なら、その部分を検証未完了と報告。安全要件を弱めて実装済み・リリース可能と扱わない。

## 検証と報告

変更に必要な既存build / test / 文書検証を実行する。Gitがあれば `git diff --check` も行う。
ユーザーに見える変更があるのに `CHANGELOG.md` の `[Unreleased]` に記載がなければ要修正とする（`python3 scripts/release-changelog.py notes` で確認できる）。
文書・Skillだけなら参照・手順・形式の整合を確認し、アプリbuildを要求しない。
filesystem / Trash / Agent照会はsynthetic dataと隔離した保存先で検証し、実ユーザーsessionで破壊的な試行をしない。
署名済みSandbox実機確認が必要な事項をunit test合格だけで検証済みとしない。

重大度順に、根拠のある指摘を `ファイル:行`・影響・修正案で報告する。
実行した検証と未確認事項を分け、「取り込み可 / 要修正 / 検証未完了」を示す。
指摘がなくても検証不足を明記する。レビューだけでは編集、stage、commit、push、公開を行わない。
