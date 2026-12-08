# JLP Teacher Overlay for Mac ソフトウェア設計書

版：1.0.0（2026-12-08）

> 指示書にある設計仕様書 JLP-TO-001 Ver.1.0 はこの Mac で見つかりませんでした（`mdfind JLP-TO-001`、~/Documents・~/Downloads・~/Desktop を検索）。本書は開発指示の要件から起こした設計書です。JLP-TO-001 を受け取ったら突き合わせ、差分を直します。

## 1. 目的

オンライン授業で、ホワイトボード（Japanese Learning Planner for Beginner）の上に先生のライブ映像を背景なしで重ね、画面共有で生徒が教材と先生を同時に見られるようにする。ホワイトボードの入力・マーカー・ページ移動・翻訳・学習記録の保存は妨げない。

## 2. 開発前の確認結果

| 項目 | 結果 |
|---|---|
| CPU / GPU | Apple M4 Max（16 コア）、GPU 40 コア、Metal 4 |
| メモリ | 64 GB |
| macOS | 27.0.1（26A434） |
| Xcode | **入っていない**（Command Line Tools のみ。SDK macOS 27.2） |
| Swift | 6.4.2（swiftlang-6.4.2.1.9） |
| カメラ | 「MacBook Pro のカメラ」（内蔵） |
| ディスプレイ | 内蔵 Retina ＋ 外部 4 台 |
| Vision 人物切り抜き | 動作確認済み（単体テストで fast / balanced / accurate とも結果を返す） |
| 署名用の証明書 | なし（ad-hoc 署名） |
| バックアップ | `~/Developer/_backups/JapaneseLearningPlanner-20261208-083802.tar.gz`（作業開始時の Planner 全体。git 履歴含む） |

## 3. 決めたこと（と理由・代わりの方法）

| 項目 | 決定 | 理由 / 代わりの方法 |
|---|---|---|
| 最低 macOS | 13 Ventura | `VNGeneratePersonSegmentationRequest` は 12 から。SwiftUI の Form(.grouped) など 13 の API を使う。13 は M1 以降の大半の教師用 Mac で使える |
| ビルド | SwiftPM ＋ `scripts/build-app.sh` で .app を組み立て | Xcode がないため。`Package.swift` は Xcode でも開ける。`.xcodeproj` は Xcode なしでは作成・検証できないので同梱していない |
| テスト | `OverlayCoreChecks`（普通の実行ファイル） | Command Line Tools に XCTest と Swift Testing のマクロ（TestingMacros プラグイン）がないため |
| 映像処理 | Vision ＋ Core Image（Metal 対応 CIContext） | 測定で 30fps・1 フレーム約 18ms（標準）。Metal の自前シェーダーは不要と判断（[performance.md](performance.md)） |
| 表示 | IOSurface を CALayer の contents に直接渡す | CGImage を作らずコピーを減らす |
| 形 | CALayer の角丸でクリップ | 1 フレームごとの合成処理を増やさない |
| ホワイトボードとの通信 | カスタム URL スキーム（一方向） | ブラウザーから確実に起動・指示できる。状態はページに返せないので、ページは「送った」とだけ表示する |
| 署名 | ad-hoc 署名 ＋ hardened runtime ＋ カメラ entitlement | Developer ID がない。再ビルドで署名が変わるとカメラの許可を聞き直されることがある（known-issues） |
| 画面共有 | 「画面全体」の共有を前提 | オーバーレイは別ウィンドウなので、ブラウザーのウィンドウ共有には映らない。代わりの案（仮想カメラ＝CMIO カメラ拡張、ブラウザー内での切り抜き）は 9 章 |

## 4. 構成

```
カメラ (AVCaptureSession 1280×720 30fps BGRA, 遅れたフレームは捨てる)
   │  video queue
   ▼
VideoProcessor ── Vision VNGeneratePersonSegmentationRequest（VNSequenceRequestHandler で時間方向に安定）
   │               マスクを拡大・ぼかし → CIBlendWithMask（背景は透明）→ 中央を切り出し → 左右反転 → 縮小
   │               → IOSurface 付き CVPixelBuffer（プール）に GPU で描画
   ▼  main queue（前のフレームを表示中なら次は捨てる）
OverlayWindow (NSPanel: borderless, nonactivating, 透明, level .statusBar, 全 Space, 全画面アプリの上)
   └ OverlayView: 背景色レイヤー（円・四角・角丸のみ）＋ 映像レイヤー（角丸でクリップ）＋ 枠・つまみ・メッセージ

AppDelegate: 設定 → ウィンドウ・処理、メニューバー、URL コマンド、カメラを止める条件
SettingsStore: OverlaySettings（JSON）を UserDefaults に自動保存。起動時は必ず非表示（カメラ停止）で復元
SettingsView (SwiftUI): 設定ウィンドウ
OverlayCore: 設定・URL コマンド・配置計算（UI もカメラも使わないのでチェックできる）
```

## 5. 機能

| 機能 | 実装 |
|---|---|
| ライブ映像 | 内蔵カメラを優先（なければ外部・連係カメラ）。720p 30fps |
| 最前面・透明 | NSPanel、`level = .statusBar`、`collectionBehavior = canJoinAllSpaces, fullScreenAuxiliary, stationary`、キーウィンドウにならない（ホワイトボードの入力を奪わない） |
| 人物切り抜き | Vision。品質は速さ優先 / 標準 / 精度優先。輪郭のぼかし調整 |
| 形 | 人物のみ（3:4、切り抜きのみ）、円、四角、角丸四角（1:1、既定で落ち着いた背景色で塗る。部屋は映さない） |
| 大きさ | 120〜900pt。メニューの段階、設定のスライダー、URL、つまみのドラッグ。画面より大きいときは比率を保って縮める |
| 位置 | 四隅（余白 24pt）、ドラッグで好きな位置（四隅の近くで吸着）、表示するディスプレイの選択。位置は画面に対する割合で保存（解像度が変わっても保つ） |
| 左右反転 | 既定オン（鏡のように） |
| クリック透過 | 既定オン（`ignoresMouseEvents`）。オフにするとドラッグで移動、右下の丸で大きさ変更 |
| メニューバー | 状態、表示/隠す（⌘T）、形、大きさ、位置、左右反転、クリック透過、背景、設定…、終了 |
| 設定の保存と復元 | 変更のたびに JSON で保存。古い版の設定（項目の欠け）も他の値を保って読む。壊れていれば既定値 |
| URL スキーム | [whiteboard-interface.md](whiteboard-interface.md) |
| 不透明度 | 20〜100% |

## 6. 安全とプライバシー

- 映像はメモリ上で処理して画面に出すだけ。ファイル保存・録画・ネットワーク送信のコードはない。ログは文字だけ（フレーム数・処理時間・エラー）。
- 外部の URL からカメラを始めるときは、Mac の画面で先生に確認する。
- 背景除去が有効でマスクが作れないときは映像を一切出さない（「背景除去ができないため映像を隠しています」と表示）。生の映像に戻すことはしない。
- 背景を残せるのは円・四角・角丸で、先生が設定で「背景を消す」をオフにしたときだけ。
- カメラを止める：隠したとき、画面ロック、画面のスリープ、Mac のスリープ（止まるまで待つ）、ユーザの切り替え、アプリ終了、カメラのエラー・中断・取り外し。再開は先生の操作でのみ（自動では再開しない）。
- 起動時は前回表示していても非表示で始める（勝手にカメラを点けない）。

## 7. エラー処理

| 場面 | 動作 |
|---|---|
| カメラの許可がない | 警告と「システム設定を開く」（プライバシーとセキュリティ › カメラ） |
| 管理者による制限 / カメラがない / 開けない | 警告、非表示に戻す、メニューに理由 |
| 実行中のエラー・中断（他のアプリが使用）・取り外し | 停止して非表示、メニューに理由、アイコンを警告に |
| 背景除去の失敗 | 映像を隠す（上記）。次のフレームで成功すれば自動で戻る |
| 不正な URL | 何もしない（ログのみ） |

## 8. 負荷を下げる工夫

遅れたフレームは捨てる（`alwaysDiscardsLateVideoFrames`、表示待ちがあれば処理しない）、出力はウィンドウの大きさ（最大 1080px 幅）、ピクセルバッファはプールで再利用、隠している間はカメラも処理も止める（CPU 0%）。

## 9. 画面共有の制約と代わりの方法

| 方法 | 生徒に見えるか | 評価 |
|---|---|---|
| 画面全体（ディスプレイ）を共有 | 見える（確認済み：ディスプレイのキャプチャにホワイトボードと先生の両方が写る） | **採用**。ホワイトボード用のディスプレイだけを共有すれば他の画面は見えない |
| ブラウザーのウィンドウ・タブだけを共有 | 見えない | Planner 仕様 § 7（ウィンドウだけを共有）とは両立しない。先生カメラを使う授業では画面全体の共有に切り替える |
| 仮想カメラ（CMIO カメラ拡張）で合成映像を出す | 会議アプリのカメラとして見える | 署名（Developer ID、System Extension の承認）が必要。今回は範囲外 |
| ブラウザー内で getUserMedia ＋ 切り抜き | ウィンドウ共有でも見える | 指示（ネイティブアプリ）と別方式。将来の代案として記録 |
