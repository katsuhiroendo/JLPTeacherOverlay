# JLP Teacher Overlay for Mac

Japanese Learning Planner for Beginner のホワイトボードの上に、先生のライブカメラ映像（背景を除いた人物）を重ねて表示する macOS のメニューバーアプリです。画面全体を共有すると、生徒は教材と先生を同時に見られます。

- 映像はこの Mac の中だけで処理します（Vision の人物切り抜き・Core Image）。クラウドへの送信、外部 AI API、録画・保存はしません。
- ホワイトボードの「先生カメラ」メニュー（Planner の teacher-overlay ブランチ）から `jlp-teacher-overlay://` で操作できます。

## 必要なもの

| 項目 | 内容 |
|---|---|
| macOS | 13 Ventura 以降（開発・検証は macOS 27.0.1 / Apple M4 Max） |
| カメラ | 内蔵カメラ（なければ接続中の他のカメラ） |
| ビルド | Swift 5.9 以降。Xcode でも Command Line Tools だけでも可 |

## ビルドとインストール

```bash
cd ~/Developer/JLPTeacherOverlay
```

```bash
scripts/install.sh
```

`scripts/install.sh` は release ビルド → `build/JLP Teacher Overlay.app` を作成（ad-hoc 署名）→ `~/Applications` にコピー → URL スキームを登録します。.app だけ作るときは `scripts/build-app.sh`。

起動：

```bash
open "$HOME/Applications/JLP Teacher Overlay.app"
```

初回はカメラの使用許可を macOS が尋ねます。メニューバーに人物のアイコンが出ます（Dock には出ません）。

Xcode で開く場合は `Package.swift` を開き、スキーム `JLPTeacherOverlay` を実行します（.app の形にするのは `scripts/build-app.sh`）。

## テスト

```bash
swift run OverlayCoreChecks
```

設定・URL コマンド・配置計算の 52 項目のチェックです（Command Line Tools には XCTest も Swift Testing のマクロもないため、普通の実行ファイルにしています）。実機での確認結果は [docs/test-report.md](docs/test-report.md)。

## 構成

```
Package.swift
Sources/OverlayCore/          設定（保存・復元）、URL コマンドの解釈、配置計算（カメラなしでテスト可）
Sources/JLPTeacherOverlay/    アプリ本体
  main.swift                  メニューバーアプリとして起動
  AppDelegate.swift           全体の制御、メニュー、URL 処理、カメラを止める条件
  CameraController.swift      AVFoundation（内蔵カメラ、1280×720 / 30fps）
  VideoProcessor.swift        Vision 人物切り抜き + Core Image 合成（GPU）、失敗時は映像を出さない
  OverlayWindow.swift         最前面・透明・クリック透過のウィンドウ、ドラッグ移動と大きさ変更
  SettingsView.swift          設定ウィンドウ（SwiftUI）
  SettingsStore.swift         設定の自動保存
  Log.swift                   テキストのみのログ（~/Library/Logs/JLPTeacherOverlay/overlay.log）
Sources/OverlayCoreChecks/    ロジックのチェック
Resources/                    Info.plist（カメラの説明、URL スキーム）、entitlements
scripts/                      build-app.sh / install.sh / measure.sh
docs/                         設計書・仕様・マニュアル・テスト報告など
```

## ドキュメント

- [ソフトウェア設計書](docs/design-spec.md)
- [ホワイトボード連携インタフェース仕様](docs/whiteboard-interface.md)
- [操作マニュアル（インストール・起動を含む）](docs/manual.md)
- [テスト報告書](docs/test-report.md)
- [性能測定](docs/performance.md)
- [既知の問題と制限](docs/known-issues.md)
