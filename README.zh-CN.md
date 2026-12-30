<div align="center">

[English](./README.md) | [日本語](./README.ja.md) | **简体中文**

# zui-kit

[![Release](https://img.shields.io/github/v/release/bintis/zui-kit?include_prereleases&style=flat-square)](https://github.com/bintis/zui-kit/releases/latest)
[![License: MIT](https://img.shields.io/github/license/bintis/zui-kit?style=flat-square)](./LICENSE)
[![Zig](https://img.shields.io/badge/Zig-0.18.0--dev.2038%2Ba539e62dd-f7a41d?style=flat-square)](https://ziglang.org/)

基于 [zui](https://github.com/bintis/zui) 构建的高性能、低内存占用、跨平台可复用 Zig UI 组件与应用宿主工具包。

**版本 `0.1.2` · 锁定的 Zig 版本 `0.18.0-dev.2038+a539e62dd` · [zui](https://github.com/bintis/zui) `0.1.5`**

</div>

> [!WARNING]
> **实验性项目**：当前处于早期开发阶段，组件 API、模块划分与交互行为均不稳定，随时可能引入破坏性更新，请勿直接用于生产环境。

## 特性

- **原生跨平台窗口与桌面集成**：支持 Linux（Wayland）、Windows（Win32）与 macOS（AppKit）原生窗口、透明表面及系统级背景模糊（`ext-background-effect-v1` / DWM Acrylic / `NSVisualEffectView`）；内置统一系统托盘（`Tray`：SNI + DBusMenu / Win32 通知区域 / `NSStatusItem`）、原生文件选择器（`Dialog`：`zenity` 或 `kdialog` / `IFileOpenDialog` / `NSOpenPanel`）、桌面背景层表面（`backdrop`）以及原生 WebView 嵌入（`webview`：WPE WebKit / WebView2 / WKWebView）。
- **完整排版、布局与高帧率交互**：集成 HarfBuzz 文本塑形、FreeType 字形栅格化、平台字体发现（Fontconfig / DirectWrite / CoreText）与 Unicode 17.0.0 字素/分词/换行/双向文本（Bidi）；提供 Flex / Grid 布局、粘性表头、等高/多列虚拟列表与变高 `HeightCache`、FLIP 布局过渡与悬停/进出场/滑行（glide）动效；支持指针/键盘/IME/拖拽交互、撤销历史、脏矩形局部重绘、声明式 `app.Driver` 帧驱动以及无头 UI 自动化（`automation`）。
- **丰富可选组件与编译期裁剪**：提供液态毛玻璃材质（`glass`）、富文本（`rich`）、Markdown 解析与视图（`markdown`）、图表（`charts`）、带语法高亮的代码视图与 Diff 视图（`code_view` / `diff_view`）、终端视图（`terminal_view`）、树形与扩展表单控件（`tree` / `inputs`）及扩展浮层（`confirm` / `palette` / `popover` / `toast`），可通过 `-Dprofile` 或单项布尔开关在编译期按需裁剪。
- **零外部 C 依赖的基础模块**：纯 `std` 共享 UI 值类型与设计令牌（`values` / `values.tokens`）、基于 CLDR + ICU4X 数据的国际化运行时（`locale`）、跨平台单线程事件循环（`loop`）、无需 `libdbus` 的纯 Zig Linux D-Bus 客户端（`dbus`）以及支持同步差分输出与 Kitty 图形协议的 Linux 终端画布（`tui`）。

## 模块一览

- `zui_kit`：核心 UI 工具包，提供窗口（Wayland / Win32 / AppKit）、`Painter` 与异步图片解码队列、HarfBuzz + FreeType 文本排版、Flex / Grid / 粘性 / 虚拟列表布局（含变高 `HeightCache`）、FLIP / 悬停 / 进出场 / 滑行动效、标准控件与 `Widget.custom`、指针 / 键盘 / IME / 拖拽交互、浮层（含 `backdrop_blur` / 窗口半透明）、内置矢量图标（`icons`）及可选扩展组件（`glass`、`rich`、`markdown`、`charts`、`widgets`、`overlays_extra`、`grid`）。
- `zui_kit.app`：通用单窗口应用帧驱动（`Driver`、`Host`、`Options`、`Display`），串联窗口、绘制、文本、布局、交互、浮层、文件对话框、帧率节流（`FramePacer`）、提示框定时、异步图片解码、窗口隐藏/显示、按内容自适应尺寸与空闲内存回收。
- `zui_kit.tray`：跨平台统一系统托盘类型 `Tray`，覆盖 macOS 状态栏图标、Windows 通知区域图标与 Linux StatusNotifierItem + DBusMenu；由调用方提供图标绘制、菜单项、提示信息与名称。
- `zui_kit.dialog`：跨平台原生文件选择器 `Dialog`（Linux `zenity` / `kdialog`、Windows `IFileOpenDialog`、macOS `NSOpenPanel`），在调用方的事件循环上异步或同步回调所选路径。
- `zui_kit.automation`：无头 UI 自动化控制目录生成与动作分发（`Control`、`Work`、`Result`），便于集成自动化测试与辅助交互。
- `values`：纯 `std` 零渲染/文本/窗口依赖的共享 UI 值类型（`State`、`Event`、`Input`、几何/渐变/阴影/动效/控件/快捷键描述符、`named_keys`）、设计令牌（`values.tokens`：明暗主题、字阶、间距、圆角、尺寸、动效曲线、阴影、`Look` 与 `rgba`）及无头工具（`values.format`、`values.splitter`、`values.table`、`values.crossfade`）。
- `loop`：跨平台单线程事件循环（Linux `poll` / macOS `CFRunLoop` / Windows `MsgWaitForMultipleObjectsEx`），提供描述符监听、单次定时器、线程安全唤醒器与零开销 `EventLoop` / `WakerRef` 适配器。
- `unicode`：Unicode 17.0.0 字素簇、词边界、换行、双向文本（Bidi）、显示宽度与词过滤搜索工具（`lower`、`Words`、`allWords`）。
- `locale`：无 UI 依赖的纯 `std` 国际化模块：BCP 47 语言标签子集、文本方向、CLDR 可能脚本与 RTL 列表、区域回退链、区域上下文、本地化文本模型、带 CLDR 基数复数与十进制数字格式（ICU4X 数据表）的消息模式、多所有者消息目录及伪语言环境（`en-XA`、`ar-XB`）。数据许可（Unicode License V3）与 CLDR 来源记录位于 [`src/locale/licenses/`](./src/locale/licenses/)。
- `pictures`：PNG / JPEG / 原始 RGBA 图像解码器；启用 `image_formats` 时经 `pictures.formats` 扩展支持 GIF / APNG / ICO / WebP / SVG。
- `tui`：Linux 终端字符网格画布：`Surface`（字符网格、宽字符、框线、省略号截断、同步输出差分渲染、Kitty 图形协议与半块字符图像、文本导出）、`Tty`（原始模式、尺寸探测与 Kitty 探测）以及按键解析器 `nextKey` / `tokenKey`。
- `dbus`：运行在 `loop` 事件循环上的纯 Zig Linux D-Bus 客户端（会话总线地址解析、方法调用、信号、名称申请、对象服务与标准接口辅助），不链接任何 D-Bus C 库。
- `backdrop`：独立桌面背景层表面模块（Linux Wayland `zwlr_layer_shell_v1` + dmabuf 帧、macOS 桌面级宿主窗口、Windows 桌面图标后方子窗口）；详细平台契约见 [src/backdrop/SPEC.md](./src/backdrop/SPEC.md)。
- `webview`：原生 WebView 嵌入模块，在应用构建脚本中通过 `@import("zui_kit").webview.module(b, .of(kit_dep), options)` 创建。支持 Windows WebView2（环境与控制器生命周期、缩放、焦点、重设父窗口）、Linux WPE WebKit（屏幕刷新率同步、无头屏幕、从 `backdrop.Surface` 到 dmabuf 的背景层桥接）与 macOS WKWebView（委托对象、窗口与视图）。
- `environ` / `objc` / `com`：适用于无 `main` 共享库的进程环境读取器（`environ`），以及按目标平台导出的 macOS 动态 Objective-C 运行时主线程调度（`objc`）与 Windows 静态 COM 回调封装（`com`）。

## 特性裁剪配置

通过 `-Dprofile=<name>` 选择预设，或通过单项布尔参数 `-D<feature>=true|false` 覆盖：

| Profile | 适用场景 | 默认启用的特性 |
| :--- | :--- | :--- |
| `full`（默认） | 全功能桌面 / 编辑器 / 开发工具 | 全部 12 项特性 |
| `desktop` | 常规桌面应用（不含代码 / Diff / 终端 / 图表 / 多 WebView） | `glass`, `surfaces`, `rich_text`, `markdown`, `overlays_extra`, `widgets_extra`, `image_formats` |
| `core` | 仅基础窗口、排版、布局、标准控件与核心绘制 | 全部关闭 |
| `minimal` | 极致精简模式（启用 `lean = true`） | 全部关闭 |

可独立开关的 12 项布尔特性：`glass`、`surfaces`、`rich_text`、`markdown`、`code_view`、`diff_view`、`terminal`、`charts`、`overlays_extra`、`widgets_extra`、`image_formats`、`webview_multi`。

两个开关在每个预设里都关闭。程序不打开它们时，不含它们的代码：

- `-Dworld=true`：用于借助 `zui` 的 `world` 和 `direct` 部分绘制自己的 3D 场景的程序。它增加自定义光标图像、把指针限制在窗口内，以及画面显示时间和指针事件时间。
- `-Dbundled_libs=true`：在 Linux 和 Windows 上从源码构建 zlib、libpng 和 libjpeg-turbo，在 Windows 上还构建 FreeType 和 HarfBuzz。这时 Windows 构建不需要 `ZUI_WINDOWS_PICTURES`、`ZUI_WINDOWS_FREETYPE` 和 `ZUI_WINDOWS_HARFBUZZ`。

## 目录结构

```text
src/
  features.zig       编译期 Profile 与组件特性开关（kit_options）
  root.zig, app.zig  工具包入口、统一导出与单窗口帧驱动 app.Driver
  types.zig, icons.zig, overlays.zig, automation.zig
  window/            Wayland / Win32 / AppKit 窗口、IME、光标、系统外观、托盘与文件对话框
  paint/             Painter、异步图片解码、PNG/JPEG + 纯 Zig ICO/GIF/APNG/WebP/SVG
  text/              HarfBuzz 塑形（tnum/italic）、字体发现与注册、富文本 Span 排版
  layout/            Flex、2D Grid、粘性表头、虚拟列表、动效与标准控件
  interact/          命中测试、焦点、IME 编辑、Undo/Redo 历史与只读选区复制
  glass/             MyGo 1.0 Liquid Glass、多面板 Group、ScrollEdge 与 ProgressiveBlur
  markdown/          流式增量 GFM 解析器与声明式视图构建器
  widgets/           语法高亮分词器、CodeView、DiffView、TerminalView、inputs 与 TreeController
  overlays/          ConfirmDialog、ToastStack、Popover/ContextMenu、Palette 与 ShortcutRecorder
  charts/            坐标比例尺、LTTB 降采样、折线/面积/柱状/迷你图/环形图绘制器
  webview/           多实例 WebView2 / WPE WebKit / WKWebView
  values/, unicode/, locale/, loop/, dbus/, tui/, backdrop/, platform/
Benchmark/           240Hz gui-bench Wayland + Vulkan 基准测试套件（zui-kit-bench）
```

## 获取与使用

可在 [GitHub Releases](https://github.com/bintis/zui-kit/releases/latest) 下载源码发布包（`.tar.gz` / `.zip`），或通过 `zig fetch` 引入对应版本：

```sh
zig fetch --save https://github.com/bintis/zui-kit/releases/download/v0.1.2/zui-kit-0.1.2.tar.gz
```

本地源码联动开发时，[build.zig.zon](./build.zig.zon) 默认从同级目录 `../zui` 解析 [zui](https://github.com/bintis/zui) 依赖，也可通过环境变量 `ZUI_ROOT` 指定 `zui` 源码目录。

环境要求：
- Zig `0.18.0-dev.2038+a539e62dd`。每个发布版本都用这个锁定版本构建和测试。能构建的最旧版本是 `0.18.0-dev.1452+1261d08ff`，Nix 开发环境提供的就是它。
- 用新版 Zig 第一次构建时需要网络。新版 Zig 不再内置 C 翻译器，构建会取得官方包 [`translate_c`](https://codeberg.org/ziglang/translate-c)。服务器拒绝连接时，再运行一次构建。
- [zui](https://github.com/bintis/zui) 依赖与 Vulkan 头文件（必要时通过 `ZUI_VULKAN_INCLUDE` 指定路径）
- Linux 构建依赖（经 `pkg-config` 与 `wayland-scanner`）：`wayland-client`、`wayland-protocols`、`wlr-protocols`、`xkbcommon`、`freetype2`、`harfbuzz`、`fontconfig`、`libpng`、`zlib`、`libturbojpeg`（启用 Linux `webview` 时另需 `wpe-webkit-2.0` 与 `wpe-platform-2.0`）
- 跨平台静态库与 SDK 环境变量（统一 `ZUI_*` 前缀）：`ZUI_ROOT`、`ZUI_VULKAN_INCLUDE`、`ZUI_FREETYPE`、`ZUI_HARFBUZZ`、`ZUI_WINDOWS_FREETYPE`、`ZUI_WINDOWS_HARFBUZZ`、`ZUI_WINDOWS_PICTURES`、`ZUI_WINDOWS_WEBVIEW2`、`ZUI_MACOS_FREETYPE`、`ZUI_MACOS_HARFBUZZ`、`ZUI_MACOS_PICTURES`

构建、测试与代码检查：

```sh
zig build test
zig build check-windows
zig build check-macos
zig build check
zig build gen -Ducd=<dir>
```

- `zig build check-windows` 与 `zig build check-macos` 还会将需要在目标系统运行的 `loop`、`objc`、`backdrop` 与 `tray` 检查程序安装到 `zig-out/bin`（详见 [SPEC.md](./SPEC.md) 第 16 节）。
- `zig build gen -Ducd=<dir>` 从解压后的 Unicode Character Database 17.0.0 目录重新生成 `src/unicode/tables.zig` 与 `src/unicode/tables_class.zig`。
- 完整模块接口与质量规范见 [SPEC.md](./SPEC.md) 及 [src/backdrop/SPEC.md](./src/backdrop/SPEC.md)。

## 版本管理

版本号统一由 [build.zig.zon](./build.zig.zon) 中的 `.version` 维护，源码归档通过 [GitHub Releases](https://github.com/bintis/zui-kit/releases) 发布。

[.zigversion](./.zigversion) 保存锁定的 Zig 版本。任何一份 README 没有写明项目版本和锁定的 Zig 版本时，Release 工作流会停止。

## 参与贡献

非常欢迎参与贡献！为了保持 `zui-kit` 的极致性能、低内存占用与架构克制，在提交 Pull Request 前，恳请留意以下约定：

- **欢迎 AI 辅助编码，建议先开 Issue 讨论**：我们**不拒绝** AI 辅助或生成的代码，欢迎使用任何能提升效率的工具。但由于项目正处于快速演进期，在投入精力编写较大特性、重构或批量生成代码前，**建议先创建 Issue 沟通设计思路与边界**，达成共识后再推进会更高效；提交者仍需对所提交代码的逻辑、正确性与打磨质量负责。
- **代码优雅且可复用**：请遵循简洁、地道、零拷贝优先的 Zig 编码风格，优先复用现有抽象并提炼通用能力，避免临时堆砌、重复辅助函数、兼容垫片（shim）或仅服务单一场景的硬编码。
- **通过 `zig build check`（Zig Lint）**：提交前请确保通过 `zig build check`（含单元测试、Windows / macOS 交叉编译检查、2 行 MIT SPDX 文件头、`.zig` 单行 `<= 100` 字符、单文件 `<= 2000` 行、无行内注释以及零拷贝借用检查）。
- **通过本体 240Hz 门禁与集成校验**：稳定守住 240Hz 单帧预算（`<= 4.16 ms`）与低内存开销是核心底线。PR 在合入前除需通过本仓 Zig lint 外，还需在 [`./Benchmark`](./Benchmark) / [zui](https://github.com/bintis/zui) 核心 `gui-bench` 基准套件及上游宿主应用本体中跑通 **240Hz 性能与验收门禁**。

## 许可证

- `zui-kit` 核心工具包、第一方模块、构建脚本与源码发布包：[MIT](./LICENSE)（`Copyright (c) 2026 Bintis@Xiryn`）。
- [`./Benchmark`](./Benchmark) 基准测试套件（仅包含于 Git 仓库，不包含于源码发布归档）：第一方 `zui-kit` Wayland/Vulkan 宿主代码采用 [MIT](./LICENSE)；基准场景规范与确定性数据集（`Benchmark/src/spec.zig`）移植自 [`zortax/gui-bench`](https://github.com/zortax/gui-bench) / [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) 的 `apps/shared/dashboard.rs` 与 `cli.rs`（遵循 [Apache-2.0](./Benchmark/LICENSE-APACHE)，详见 [Benchmark/NOTICE](./Benchmark/NOTICE) 与 [Benchmark/README.md](./Benchmark/README.md)）。
- 内置 / 生成的 Unicode、CLDR 与 ICU4X 数据表：`unicode` 模块由 UCD 17.0.0 生成的属性表（`src/unicode/tables.zig`、`src/unicode/tables_class.zig`），以及 `locale` 模块派生自 Unicode CLDR 与 ICU4X 的回退、复数与数字格式数据表（`src/locale/cldr.zig`、`src/locale/likely-scripts.txt`、`src/locale/icu_tables.zig`），其上游数据遵循 **Unicode License V3**（见 [src/locale/licenses/Unicode-3.0.txt](./src/locale/licenses/Unicode-3.0.txt)，数据来源与机械派生记录见 [src/locale/licenses/CLDR-PROVENANCE.md](./src/locale/licenses/CLDR-PROVENANCE.md)）。下游应用打包时可在 `build.zig` 中调用 `@import("zui_kit").notices(b, dir)`，自动将 `locale` 许可声明及所引用的 Wayland 协议规范 XML（`wayland-protocols` / `wlr-protocols`，MIT）安装至分发目录。
- 外部系统与静态依赖（`zui`、FreeType、HarfBuzz、Fontconfig、libpng、zlib、libjpeg-turbo、Wayland / libxkbcommon，以及可选的 WPE WebKit / WebView2 / WebKit.framework）：本仓库不内嵌任何第三方 C 源码，均经系统库、SDK 头文件或外部静态归档链接，各自遵循其上游许可证。
