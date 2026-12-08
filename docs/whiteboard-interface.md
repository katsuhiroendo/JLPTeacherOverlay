# ホワイトボード連携インタフェース仕様

Japanese Learning Planner のホワイトボード（ブラウザー）から Mac アプリ JLP Teacher Overlay への一方向の指示です。

## 方式

カスタム URL スキーム `jlp-teacher-overlay://<コマンド>?<引数>`。アプリの Info.plist（`CFBundleURLTypes`）で登録し、`~/Applications` へのインストール時に Launch Services に登録します。

ページ側は、押されたボタンの処理の中でリンク（`<a href="jlp-teacher-overlay://…">`）を作って `click()` します。初回はブラウザー（Chrome）が「JLP Teacher Overlay を開きますか？」と確認します（「常に許可」にすると次回から出ません）。CSP の `style-src 'self'` には関係しません（スタイルは planner.css、インラインのスタイルや script は使いません）。

## コマンド

| コマンド | 引数 | 動作 | 先生の確認 |
|---|---|---|---|
| `show`（別名 `start`） | なし | 表示してカメラを開始 | 非表示からのときに必要 |
| `hide`（別名 `stop`） | なし | 隠してカメラを停止 | 不要 |
| `toggle` | なし | 表示 ↔ 非表示 | 表示になるとき必要 |
| `shape` | `value=person\|circle\|square\|rounded` | 形 | 不要 |
| `size` | `value=120…900`（pt、範囲外は丸める）または `step=up\|down` | 大きさ | 不要 |
| `position` | `corner=top-left\|top-right\|bottom-left\|bottom-right` | 四隅へ移動 | 不要 |
| `mirror` | `value=on\|off\|toggle`（省略時 toggle） | 左右反転 | 不要 |
| `clickthrough` | `value=on\|off\|toggle` | クリック透過 | 不要 |
| `quality` | `value=fast\|balanced\|accurate` | 背景除去の処理 | 不要 |
| `settings` | なし | 設定ウィンドウを開く | 不要 |

- 大文字小文字は区別しません。`jlp-teacher-overlay:show` の形も受け付けます。
- 256 文字を超える URL、未知のコマンド、不正な値は何もせずログに記録します（例：`url rejected: unknownCommand("record")`）。
- 録画・保存・送信・外部へのアクセスを行うコマンドはありません。

## カメラ開始の確認

ページからカメラを始める指示（`show`、非表示からの `toggle`）は、アプリが Mac の画面で確認ダイアログを出し、先生が「開始する」を押したときだけ実行します。「このアプリを終了するまで確認しない」をオンにすると、アプリを終了するまで確認を省きます（設定として保存はしません）。

## 状態の確認ができないこと

URL スキームは一方向で、ブラウザーはアプリが起動したか、指示が届いたか、カメラが動いたかを知る方法がありません。そのためホワイトボードの表示は「『表示』を Mac アプリに送りました。ブラウザーからは届いたか確かめられません。変わらないときは、アプリがインストールされ起動しているか確認してください。」とし、成功したとは書きません。アプリの状態はメニューバーのアイコンとメニュー先頭の行（例：「表示中 · 30 fps · 処理 17 ms」）で確認します。

（状態をページに返す方法として、アプリが 127.0.0.1 で HTTP を待ち受ける案も検討しましたが、JLS の CSP（connect-src）の変更、Chrome の Private Network Access、他のページからの悪用対策が必要になるため採用していません。）

## ホワイトボード側（Planner）

- 操作列の「カードを隠す」と「全画面」の間にカメラのアイコン（`data-board-action="camera"`）。押すとメニュー（`.board-camera-panel`）を開閉。
- その右にビデオカメラのアイコン（`.board-camera-toggle`、「先生カメラの表示/隠す」）。押すたびにメニューを開かずに `toggle` を送る。
- 計画ツールのページ上部（全画面ボタンの左）にも同じボタン（`#teacher-camera`）。Mac のときだけ表示し、`toggle` を送る。
- メニューのボタンは `data-board-action="cameraSend"` と `data-command="<コマンドと引数>"`。
- 表示は先生の画面の言語（7 言語）。
- 表示するのは Mac（`navigator.platform` が Mac）で計画ツール本体を開いたときだけ。共有用・学習者用 HTML では要素を取り除き、印刷では隠します。
- 実装：Planner リポジトリの `teacher-overlay` ブランチ（コミット d6d16da）。仕様は Planner の仕様書 § 7「先生カメラ」。

## 画面共有

先生の映像はブラウザーとは別の、最前面の透明ウィンドウ（`sharingType = .readOnly`、全 Space と全画面アプリの上に表示）です。

- 「画面全体（ディスプレイ）」を共有すると、生徒にはホワイトボードと先生が一緒に見えます。
- ブラウザーのタブやウィンドウだけを共有すると、先生の映像は映りません。
- 複数のディスプレイがあるときは、ホワイトボードと先生の映像を同じディスプレイに置き、そのディスプレイだけを共有すると、他の画面を見せずに済みます。
