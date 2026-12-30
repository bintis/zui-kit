<div align="center">

[English](./README.md) | **日本語** | [简体中文](./README.zh-CN.md)

# zui-kit

[![Release](https://img.shields.io/github/v/release/bintis/zui-kit?include_prereleases&style=flat-square)](https://github.com/bintis/zui-kit/releases/latest)
[![License: MIT](https://img.shields.io/github/license/bintis/zui-kit?style=flat-square)](./LICENSE)
[![Zig](https://img.shields.io/badge/Zig-0.18.0--dev.2051%2B779ca78e4-f7a41d?style=flat-square)](https://ziglang.org/)

[zui](https://github.com/bintis/zui) の上に構築された、高速・省メモリ・クロスプラットフォームな再利用可能 Zig UI コンポーネント＆アプリケーションツールキット。

**バージョン `0.1.3` · 固定した Zig バージョン `0.18.0-dev.2051+779ca78e4` · [zui](https://github.com/bintis/zui) `0.1.6`**

</div>

> [!WARNING]
> **実験的プロジェクト**：現在は初期開発段階にあり、コンポーネント API・モジュール構成・対話挙動は安定していません。予告なく破壊的変更が入る可能性があるため、本番環境での利用は推奨しません。

## 特徴

- **ネイティブ・クロスプラットフォームウィンドウとデスクトップ統合**：Linux（Wayland）、Windows（Win32）、macOS（AppKit）のネイティブウィンドウ、透過サーフェス、OS レベルの背景ブラー（`ext-background-effect-v1` / DWM Acrylic / `NSVisualEffectView`）に対応。統一システムトレイ（`Tray`：SNI + DBusMenu / Win32 通知領域 / `NSStatusItem`）、ネイティブファイルダイアログ（`Dialog`：`zenity` または `kdialog` / `IFileOpenDialog` / `NSOpenPanel`）、デスクトップ背景レイヤー（`backdrop`）、ネイティブ WebView 埋め込み（`webview`：WPE WebKit / WebView2 / WKWebView）を内蔵。
- **高度な組版・レイアウト・高フレームレート操作**：HarfBuzz シェーピング、FreeType ラスタライズ、各プラットフォームのフォント探索（Fontconfig / DirectWrite / CoreText）、Unicode 17.0.0 書記素・単語・改行・双方向テキスト（Bidi）を統合。Flex / Grid レイアウト、スティッキーヘッダー、固定・複数列仮想リストおよび可変高 `HeightCache`、FLIP レイアウト遷移・ホバー／入退場／グライドモーションに加え、ポインタ・キーボード・IME・D&D、アンドゥ履歴、ダーティ矩形再描画、宣言的 `app.Driver` フレームホスト、ヘッドレス UI 自動化（`automation`）を提供。
- **豊富な拡張コンポーネントとコンパイル時プロファイル裁剪**：リキッドガラス表現（`glass`）、リッチテキスト（`rich`）、Markdown パーサ＆ビュー（`markdown`）、チャート（`charts`）、シンタックスハイライト付きコード／Diff ビュー（`code_view` / `diff_view`）、ターミナルビュー（`terminal_view`）、ツリー・拡張入力ウィジェット（`tree` / `inputs`）、追加オーバーレイ（`confirm` / `palette` / `popover` / `toast`）を `-Dprofile` や個別ブールオプションでコンパイル時に取捨選択可能。
- **外部 C ライブラリ不要の基盤モジュール**：`std` のみに依存する共有 UI 値型＆デザイントークン（`values` / `values.tokens`）、CLDR + ICU4X データに基づく国際化ランタイム（`locale`）、クロスプラットフォーム単一スレッドイベントループ（`loop`）、`libdbus` 非依存の純 Zig Linux D-Bus クライアント（`dbus`）、同期差分描画と Kitty グラフィックス対応の Linux ターミナルキャンバス（`tui`）。

## モジュール構成

- `zui_kit`：コア UI ツールキット。ウィンドウ（Wayland / Win32 / AppKit）、`Painter` と非同期画像デコードキュー、HarfBuzz + FreeType テキスト組版、Flex / Grid / スティッキー / 仮想リストレイアウト（可変高 `HeightCache` 含む）、FLIP / ホバー / 入退場 / グライドモーション、標準コントロールと `Widget.custom`、ポインタ / キーボード / IME / D&D 対話、オーバーレイ（`backdrop_blur` / 透過ウィンドウ含む）、ベクターアイコン（`icons`）、オプション拡張コンポーネント（`glass`、`rich`、`markdown`、`charts`、`widgets`、`overlays_extra`、`grid`）を提供。
- `zui_kit.app`：汎用単一ウィンドウフレームドライバ（`Driver`、`Host`、`Options`、`Display`）。ウィンドウ・描画・テキスト・レイアウト・対話・オーバーレイ・ファイルダイアログ・フレームペーシング（`FramePacer`）・ツールチップタイマー・画像デコード・表示切替・コンテンツフィットリサイズ・アイドル時メモリ解放を一貫統合。
- `zui_kit.tray`：macOS ステータスバー、Windows 通知領域、Linux StatusNotifierItem + DBusMenu を単一の `Tray` 型で扱うシステムトレイ実装。アイコン描画・メニュー項目・ツールチップ・識別名は呼び出し側が供給。
- `zui_kit.dialog`：ネイティブファイル選択 `Dialog`（Linux `zenity` / `kdialog`、Windows `IFileOpenDialog`、macOS `NSOpenPanel`）。選択結果を呼び出し側のイベントループ上で通知。
- `zui_kit.automation`：ヘッドレス UI 自動化向けのコントロールカタログ生成および操作ディスパッチ（`Control`、`Work`、`Result`）。
- `values`：`std` のみに依存し描画・テキスト・ウィンドウ依存を持たない共有 UI 値型（`State`、`Event`、`Input`、ジオメトリ／グラデーション／シャドウ／モーション／ウィジェット／ショートカット記述子、`named_keys`）、デザイントークン（`values.tokens`：明暗テーマ、タイポグラフィ、余白、角丸、サイズ、モーションカーブ、シャドウ、`Look`、`rgba`）、ヘッドレス補助（`values.format`、`values.splitter`、`values.table`、`values.crossfade`）。
- `loop`：クロスプラットフォーム単一スレッドイベントループ（Linux `poll` / macOS `CFRunLoop` / Windows `MsgWaitForMultipleObjectsEx`）。ディスクリプタ監視、ワンショットタイマー、スレッドセーフウェーカー、ゼロオーバーヘッドの `EventLoop` / `WakerRef` アダプタを提供。
- `unicode`：Unicode 17.0.0 の書記素クラスター、単語境界、改行、双方向アルゴリズム（Bidi）、表示幅、単語フィルタ検索ユーティリティ（`lower`、`Words`、`allWords`）。
- `locale`：UI 非依存・`std` のみの国際化モジュール。BCP 47 言語タグサブセット、書字方向、CLDR 推定スクリプト＆RTL 一覧、フォールバックチェーン、ロケールコンテキスト、ローカライズ文字列モデル、CLDR 基数複数形と数値フォーマット（ICU4X データテーブル）対応メッセージパターン、オーナー別メッセージカタログおよび疑似ロケール（`en-XA`、`ar-XB`）。データライセンス（Unicode License V3）と CLDR 出典記録は [`src/locale/licenses/`](./src/locale/licenses/) に収録。
- `pictures`：PNG / JPEG / 生 RGBA デコーダ。`image_formats` 有効時は `pictures.formats` により GIF / APNG / ICO / WebP / SVG にも対応。
- `tui`：Linux ターミナルセルキャンバス。`Surface`（セルグリッド、全角文字、枠線、省略記号付きテキスト、同期出力差分レンダリング、Kitty グラフィックスおよび半ブロック画像、テキストダンプ）、`Tty`（raw モード、端末サイズ、Kitty 判定）、キーパーサ `nextKey` / `tokenKey`。
- `dbus`：`loop` イベントループ上で動作する純 Zig 製 Linux D-Bus クライアント（セッションバスアドレス解決、メソッド呼び出し、シグナル、名前取得、オブジェクト提供、標準インターフェース補助）。外部 D-Bus ライブラリはリンクしません。
- `backdrop`：デスクトップ背景レイヤー向けサーフェス用独立モジュール（Linux Wayland `zwlr_layer_shell_v1` + dmabuf フレーム、macOS デスクトップレベルウィンドウ、Windows デスクトップアイコン背後の子ウィンドウ）。詳細は [src/backdrop/SPEC.md](./src/backdrop/SPEC.md) を参照。
- `webview`：ネイティブ WebView 埋め込みモジュール。アプリのビルドスクリプトから `@import("zui_kit").webview.module(b, .of(kit_dep), options)` で生成。Windows WebView2（環境／コントローラライフサイクル、リサイズ、フォーカス、再親設定）、Linux WPE WebKit（画面リフレッシュ同期、ヘッドレススクリーン、`backdrop.Surface` から dmabuf への背景ブリッジ）、macOS WKWebView（デリゲート、ウィンドウ、ビュー）に対応。
- `environ` / `objc` / `com`：`main` を持たない共有ライブラリ向けプロセス環境読み取り（`environ`）、およびターゲット別に公開される macOS Objective-C ランタイムメインスレッド実行補助（`objc`）と Windows 静的 COM コールバック補助（`com`）。

## フィーチャープロファイル

`-Dprofile=<name>` でプリセットを選択でき、個別の `-D<feature>=true|false` で上書き可能です：

| プロファイル | 用途 | デフォルトで有効な機能 |
| :--- | :--- | :--- |
| `full`（デフォルト） | フル機能デスクトップ／エディタ／開発ツール | 全 12 機能 |
| `desktop` | 一般的なデスクトップアプリ（コード／Diff／端末／チャート／複数 WebView 除外） | `glass`, `surfaces`, `rich_text`, `markdown`, `overlays_extra`, `widgets_extra`, `image_formats` |
| `core` | 基本ウィンドウ・組版・レイアウト・標準コントロールのみ | すべて無効 |
| `minimal` | 最小構成（`lean = true` 有効） | すべて無効 |

個別指定可能な 12 のブール機能フラグ：`glass`、`surfaces`、`rich_text`、`markdown`、`code_view`、`diff_view`、`terminal`、`charts`、`overlays_extra`、`widgets_extra`、`image_formats`、`webview_multi`。

2 つのスイッチはすべてのプロファイルで無効です。有効にしないプログラムには、そのコードは含まれません：

- `-Dworld=true`：`zui` の `world` と `direct` を使って独自の 3D シーンを描画するプログラム向けです。独自のカーソル画像、ウィンドウ内へのポインター制限、画像の表示時刻とポインターイベントの時刻を追加します。
- `-Dbundled_libs=true`：Linux と Windows では zlib、libpng、libjpeg-turbo を、Windows ではさらに FreeType と HarfBuzz をソースからビルドします。この場合、Windows 向けビルドに `ZUI_WINDOWS_PICTURES`、`ZUI_WINDOWS_FREETYPE`、`ZUI_WINDOWS_HARFBUZZ` は不要です。

## ディレクトリ構成

```text
src/
  features.zig       コンパイル時プロファイル＆コンポーネント切替（kit_options）
  root.zig, app.zig  ツールキットエントリポイント、公開エクスポート、app.Driver
  types.zig, icons.zig, overlays.zig, automation.zig
  window/            Wayland / Win32 / AppKit ウィンドウ、IME、カーソル、外観、トレイ、ダイアログ
  paint/             Painter、非同期デコーダ、PNG/JPEG + 純 Zig ICO/GIF/APNG/WebP/SVG
  text/              HarfBuzz 組版（tnum/italic）、フォント探索・登録、リッチ Span レイアウト
  layout/            Flex、2D Grid、スティッキーヘッダー、仮想リスト、モーション、コントロール
  interact/          ヒットテスト、フォーカス、IME 編集、Undo/Redo 履歴、読み取り専用選択
  glass/             MyGo 1.0 Liquid Glass、複数パネル Group、ScrollEdge、ProgressiveBlur
  markdown/          ストリーミング GFM パーサ＆宣言的ビュービルダー
  widgets/           シンタックス字句解析、CodeView、DiffView、TerminalView、inputs、TreeController
  overlays/          ConfirmDialog、ToastStack、Popover/ContextMenu、Palette＆ShortcutRecorder
  charts/            スケール、LTTB ダウンサンプリング、折れ線／面／棒／スパークライン／ドーナツ描画
  webview/           複数インスタンス WebView2 / WPE WebKit / WKWebView
  values/, unicode/, locale/, loop/, dbus/, tui/, backdrop/, platform/
Benchmark/           240Hz gui-bench Wayland + Vulkan ベンチマークスイート（zui-kit-bench）
```

## 入手とクイックスタート

[GitHub Releases](https://github.com/bintis/zui-kit/releases/latest) からソースパッケージ（`.tar.gz` / `.zip`）をダウンロードするか、`zig fetch` で依存関係に追加してください：

```sh
zig fetch --save https://github.com/bintis/zui-kit/releases/download/v0.1.3/zui-kit-0.1.3.tar.gz
```

ローカル開発では [build.zig.zon](./build.zig.zon) が隣接ディレクトリ `../zui` から [zui](https://github.com/bintis/zui) を参照します。別パスを使う場合は環境変数 `ZUI_ROOT` を設定してください。

動作要件：
- Zig `0.18.0-dev.2051+779ca78e4`。各リリースはこの固定バージョンでビルドしてテストします。ビルドできる最も古いバージョンは `0.18.0-dev.1452+1261d08ff` で、Nix の開発シェルが提供するのはこのバージョンです。
- 新しい Zig での初回ビルドにはネットワークが必要です。新しい Zig には C トランスレーターが内蔵されていないため、ビルドは公式パッケージ [`translate_c`](https://codeberg.org/ziglang/translate-c) を取得します。サーバーが接続を拒否した場合は、ビルドをもう一度実行してください。
- [zui](https://github.com/bintis/zui) 依存および Vulkan ヘッダ（必要に応じて `ZUI_VULKAN_INCLUDE` を指定）
- Linux ビルド要件（`pkg-config` および `wayland-scanner` 経由）：`wayland-client`、`wayland-protocols`、`wlr-protocols`、`xkbcommon`、`freetype2`、`harfbuzz`、`fontconfig`、`libpng`、`zlib`、`libturbojpeg`（Linux `webview` 利用時は追加で `wpe-webkit-2.0`、`wpe-platform-2.0`）
- クロスビルド・静的ライブラリ／SDK 用環境変数（すべて `ZUI_*`）：`ZUI_ROOT`、`ZUI_VULKAN_INCLUDE`、`ZUI_FREETYPE`、`ZUI_HARFBUZZ`、`ZUI_WINDOWS_FREETYPE`、`ZUI_WINDOWS_HARFBUZZ`、`ZUI_WINDOWS_PICTURES`、`ZUI_WINDOWS_WEBVIEW2`、`ZUI_MACOS_FREETYPE`、`ZUI_MACOS_HARFBUZZ`、`ZUI_MACOS_PICTURES`

ビルド・テスト・検証：

```sh
zig build test
zig build check-windows
zig build check-macos
zig build check
zig build gen -Ducd=<dir>
```

- `zig build check-windows` および `zig build check-macos` は、ターゲット OS 上で実行する `loop`、`objc`、`backdrop`、`tray` の検証バイナリも `zig-out/bin` に出力します（[SPEC.md](./SPEC.md) 第 16 節を参照）。
- `zig build gen -Ducd=<dir>` は展開済み Unicode Character Database 17.0.0 ディレクトリから `src/unicode/tables.zig` と `src/unicode/tables_class.zig` を再生成します。
- 仕様の詳細は [SPEC.md](./SPEC.md) および [src/backdrop/SPEC.md](./src/backdrop/SPEC.md) を参照してください。

## バージョン管理

バージョン番号は [build.zig.zon](./build.zig.zon) の `.version` で一元管理され、ソースアーカイブは [GitHub Releases](https://github.com/bintis/zui-kit/releases) を通じて配布されます。

[.zigversion](./.zigversion) に固定した Zig バージョンを記録しています。いずれかの README にプロジェクトのバージョンと固定した Zig バージョンの両方が書かれていない場合、Release ワークフローは停止します。

## コントリビューション

コントリビューションを心より歓迎します！`zui-kit` の高速性・省メモリ性・設計の一貫性を保つため、Pull Request を送る際は以下の点にご協力をお願いします：

- **まずは Issue で相談（AI 支援コードも歓迎）**：AI 支援・AI 生成コードを一律に拒否することはありません。生産性を高めるツールの活用は歓迎しますが、API やモジュール設計が急速に変化しているため、大きな機能追加やリファクタリングに着手する前に、**まず Issue を立てて方針やスコープをすり合わせる**ことを推奨します（提出コードの理解・検証・品質には投稿者ご自身が責任を持ってください）。
- **エレガントで再利用可能なコード**：場当たり的なコピーや互換シム、単発ヘルパーの乱立を避け、所有権が明確なゼロコピー指向かつ簡潔で再利用性の高い Zig コードを心がけてください。特定の用途に閉じない汎用的な抽象化を重視します。
- **`zig build check`（Zig Lint）の通過**：PR 作成前にローカルで `zig build check`（ユニットテスト、Windows / macOS クロスコンパイル検証、2 行の MIT SPDX ヘッダ、`.zig` 1 行 100 コードポイント以下・1 ファイル 2000 行以下、インラインコメント禁止、ゼロコピー lint）が通ることを確認してください。
- **本体での 240Hz ゲートおよび Lint 検証**：240Hz（1 フレーム `<= 4.16 ms`）の応答性と極小メモリフットプリントの維持は中核要件です。マージにあたっては Zig lint に加え、[`./Benchmark`](./Benchmark) / [zui](https://github.com/bintis/zui) の `gui-bench` ベンチマークおよび上流ホストアプリケーション本体での **240Hz パフォーマンス＆受け入れゲート**を通過する必要があります。

## ライセンス

- `zui-kit` コアツールキット・ファーストパーティモジュール・ビルドスクリプトおよびソースリリースパッケージ：[MIT](./LICENSE)（`Copyright (c) 2026 Bintis@Xiryn`）。
- [`./Benchmark`](./Benchmark) ベンチマークプログラム（Git リポジトリ収録・ソースリリースパッケージには含まれません）：ファーストパーティの `zui-kit` Wayland/Vulkan ハーネスコードは [MIT](./LICENSE)。ベンチマーク仕様および決定論的データセット（`Benchmark/src/spec.zig`）は [`zortax/gui-bench`](https://github.com/zortax/gui-bench) / [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) の `apps/shared/dashboard.rs` および `cli.rs` から移植されており、[Apache-2.0](./Benchmark/LICENSE-APACHE) に従います（詳細は [Benchmark/NOTICE](./Benchmark/NOTICE) および [Benchmark/README.md](./Benchmark/README.md) を参照）。
- 収録／生成済み Unicode・CLDR・ICU4X データテーブル：`unicode` モジュール内の UCD 17.0.0 生成テーブル（`src/unicode/tables.zig`、`src/unicode/tables_class.zig`）、および `locale` モジュール内の Unicode CLDR / ICU4X 由来データテーブル（`src/locale/cldr.zig`、`src/locale/likely-scripts.txt`、`src/locale/icu_tables.zig`）は **Unicode License V3** に従います（[src/locale/licenses/Unicode-3.0.txt](./src/locale/licenses/Unicode-3.0.txt)、出典と機械的派生手順は [src/locale/licenses/CLDR-PROVENANCE.md](./src/locale/licenses/CLDR-PROVENANCE.md) を参照）。下流アプリのビルドスクリプトから `@import("zui_kit").notices(b, dir)` を呼ぶことで、`locale` のライセンス表記および参照している Wayland プロトコル XML（`wayland-protocols` / `wlr-protocols`、MIT）を配布先ディレクトリへ自動配置できます。
- 外部システム／静的ライブラリ（`zui`、FreeType、HarfBuzz、Fontconfig、libpng、zlib、libjpeg-turbo、Wayland / libxkbcommon、オプションの WPE WebKit / WebView2 / WebKit.framework）：本リポジトリにはサードパーティの C ソースコードを含めず外部リンクのみ行います。各ライブラリはそれぞれのアップストリームライセンスに従います。
