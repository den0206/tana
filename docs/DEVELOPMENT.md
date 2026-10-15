# Development

macOS 26以降、Xcode 27 / Swift 6.4を使用します。`.swift-version` はSwiftのバージョンを示します。Xcodeの選択は `xcode-select` または `DEVELOPER_DIR` で行います。

```bash
xcodebuild -version
swift --version
swift test --package-path app/TanaCore
python3 scripts/check-localizations.py
CONFIG=debug bash scripts/build-app.sh
.build/debug/Tana.app/Contents/MacOS/Tana --onboarding-probe
open .build/debug/Tana.app
```

VS Code / CursorではCodeLLDBをインストールし、**Run tana Debug.app** を選択してF5でビルド・起動します。**Run tana Sandbox Probe** はフォルダ許可などの検証用です。

Debugは表示名とBundle IDをReleaseから分離します。どちらもApp Sandboxが有効で、ローカルの既定署名はad-hocです。配布用署名の検証には別途証明書が必要です。

```bash
CONFIG=release bash scripts/build-app.sh
bash scripts/clean.sh
```

CIはPR・mainへのpush・手動実行でCoreテスト、翻訳チェック、署名なしDebug buildを実行します。main・手動実行ではad-hoc署名のRelease bundleとDMG生成も確認します。runnerは `macos-26` です。
