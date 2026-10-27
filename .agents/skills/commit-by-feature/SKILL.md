---
name: commit-by-feature
description: tana の未コミット変更をレビューし、機能単位に分けてコミットする。コミット依頼時に使い、提案・レビュー・Skill作成だけではコミットしない。
---

# tana の機能単位コミット

[design.md](../../../design.md) を仕様の正とする。本PJのGitリポジトリだけを対象にする。

1. 作業先が本PJのリポジトリであることを確認する。
2. `git status --short`、staged / unstaged diff、関連untracked files、現在のbranch、直近のcommitを確認する。初回commit前は履歴がないことを許容する。対象指定があればその範囲に限定し、無関係なユーザー変更を含めない。変更がなければ終了する。
3. 実装・対応test・仕様変更を機能単位にまとめる。例は「Scan / Provider / 分類」「Sandbox / Bookmark / Preflight」「Session / Trash / 回復」「SwiftUI画面・状態」「文書・Skill・開発環境」。契約が相互依存する変更は同じcommitにし、後のcommitがないと壊れる分割や架空の中間状態を作らない。
   ユーザーに見える変更（機能・修正・挙動・上限）を含むグループは、`CHANGELOG.md` の `[Unreleased]` に英語の箇条書きを足し、同じcommitに含める。文書・Skill・開発環境・CIだけの変更には書かない。release workflowは `[Unreleased]` が空だと停止する。
4. グループと短い日本語の件名案を示す。既存の履歴があれば形式を合わせ、本文には理由と主な変更を書く。提案だけの依頼ならここで終了する。コミットまで依頼済みなら追加の確認を挟まず次へ進む。Skillの追加・更新依頼だけではコミットしない。
5. [review-for-merge](../review-for-merge/SKILL.md) を読み、対象の変更をレビューして必要な既存チェックを実行する。問題や必要なチェックの失敗・未実行があるグループはコミットせず理由を報告する。文書・Skillだけなら参照・形式の整合と `git diff --check` を確認し、アプリbuildや未作成のスクリプトを要求しない。
6. 対象file / hunkだけをstageし、`git diff --cached` と `git diff --cached --check` で今回のcommitに含まれる全内容を確認してcommitする。file内で分ける必要がある場合は対象hunkのpatchを作り `git apply --cached` を使う。既存staged変更を勝手に含めず、対象外が通常commitに混入する場合や対象外indexを保てない場合は停止する。
7. commit hash・件名・分割理由・検証結果・残ったstatusを報告する。実行失敗・未確認を成功扱いにしない。

認証情報、token、credential、ユーザーのtranscript / session / source codeコピー、実データ、trace / log / build生成物をコミットしない。秘密の値を出力しない。
`git add .` / `git add -A`、空commit、amend、reset、clean、変更の破棄、hookの `--no-verify` 回避は行わない。
branchの作成・切替は環境のルールかユーザー指示に従う。push・merge・tag・公開は別途明示依頼がある場合だけ行う。
権限が必要なら環境の承認機構を使い、拒否を迂回しない。
