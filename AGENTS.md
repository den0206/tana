# tana — Agent向け実装メモ

仕様の正は [design.md](design.md)。ここには実装時に毎回守ることだけを書く。

## ストレージ・メモリ管理（最優先）

tana は他のAgentの肥大化したデータを扱うアプリなので、tana自身が容量やメモリを浪費してはならない（design §3.1・§3.2・§3.7）。新機能や利便性のためにこの節を緩めない。

### メモリ

- 入力の件数・サイズに比例して増えるものを作らない。配列・辞書・Set・Task・queue・文字列には上限を付け、値は `ResourceLimits` に置く。上限を超えたら打ち切って「不完全」と表示する。安全判定に使う情報が不完全なら、Safeではなく安全側（Review / nil）に倒す。
- file・directoryを読むループは、**1件（1 file / 1ページ / 1 directory）ごとに `autoreleasepool`** で囲む。`FileHandle.read(upToCount:)` のData、`FileManager` の列挙結果、`JSONSerialization` の結果はautoreleaseされる。batch単位やTask単位のpoolだと、1件あたりの読み取り量 × 件数ぶん解放されずに残る。
  - 実例: 会話の先頭読み取り（1件最大1MiB）が1,000件単位のpoolに溜まり、実データで108MBになった。Load to End（最大200ページ）では439MBになった。どちらもfileごと・ページごとのpoolで27MB・42MBに下がった。
- `Data(contentsOf:)` などでfileを丸ごと読まない。読むのは上限付きの先頭か、ページ単位だけ（design §12）。例外は、tanaが自分で書いた上限付きの小さな記録fileだけ。
- 開いた会話の本文などの表示用データは、画面を閉じた時・対象が変わった時・取消した時に解放する。
- 重いfilesystem処理をMainActorで行わない。`async` を付けただけではbackgroundで実行されない。

### ストレージ

- 書き出してよいのは、app container内の次のものだけ（design §3.1・§23・§38・§48 D5）。追加するときはdesign.mdを先に更新し、件数・byte・保持期間の上限を決める。
  - `Roots/roots.json`: bookmark。最大 `maxAuthorizedRoots` 件
  - `Tana/restore.json`: 復元記録。pathのみ、直近20回・30日・1MiB
  - `History/cleanup-history.json`: 集計のみ。直近100件・256KiB
  - `UserDefaults` の `onboardingCompleted`・`scanOnLaunch`（真偽値のみ）
- 本文・題名・project名・credentialは、ディスク・ログ・診断のどこにも書かない。cache・ログfileは作らない。
- 一時fileは作った処理の中で、`defer` を使って必ず消す。

### 解放

- `ScopedAccess`、file handle、enumerator、Taskは、成功・失敗・取消のすべての経路で解放する。依存する処理が終わる前に、security-scoped accessを止めない。

## 変更したら確認すること

- 件数やサイズに比例するコードを足したら、上限に当たる合成データで peak RSS を測る。
  - Scan: Sandbox build（`bash scripts/build-app.sh`）で `Tana --scan-probe [N]` を実行する。N件の合成treeをcontainer内に作り、計測後に削除する。
  - それ以外: Core の一時テストで `getrusage(RUSAGE_SELF).ru_maxrss` を比べる。並列実行で値が揺れるので、測ったら一時テストは消し、結果を `docs/FEASIBILITY.md` §4 に記録する。
- 繰り返しScanしてもRSSが増え続けないこと（design §3.2-10）。
- `swift test`（`app/TanaCore`）と `python3 scripts/check-localizations.py` が通ること。
- ユーザーに見える変更は `CHANGELOG.md` の `[Unreleased]` に英語で書き、同じcommitに含める。空のままではrelease workflowが止まる。
- マージ前のレビューは `.claude/skills/review-for-merge` に従う。
