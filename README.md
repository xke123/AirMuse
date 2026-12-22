<p align="center">
  <img src="icon/logo_transparent.svg" alt="Music.log (乐志) Logo" width="96" height="96" />
</p>

<h1 align="center">乐志 · Music.log（AirMuse）</h1>

<p align="center">
  <strong>吾生志（LOML · Logs Of My Life）</strong>体系下的原生跨平台玻璃音乐播放器<br />
  致敬经典 Windows 玻璃播放器 <strong>AIRPLAY (Zion)</strong>，以现代流媒体与 Liquid Glass 重构桌面聆听体验
</p>

<p align="center">
  <code>macOS 26+ · Swift 6.2</code> &nbsp;·&nbsp; <code>Windows · C++20 / GDI+</code> &nbsp;·&nbsp; <code>MIT License</code>
</p>

## 关于吾生志（LOML）与乐志（Music.log）

**LOML** 是英文 **Logs Of My Life** 首字母的缩写，中文译名 **「吾生志」**，意为 **“名为《此生》的 log”**。

在计算机世界里，`.log` 文件自动捕获人与系统终端之间交互的类型、内容与时间，是不加干预的忠实记录。我们相信，每个人的生命历程都可以是一本隽永的书，放在那里待人品读；然而并不是每个人都是文学工作者，抛开各人经历之差异，单以辞藻的套用便可显出截然之不同。与其耗时费神让自己成为一介文豪，莫不如把自己生活之经历如 `.log` 般平实记录，供后时之文人编辑成书、为后人所用。

**乐志（Music.log / M.log）** 既是吾生志在听觉维度落地的桌面客户端，也是对 **2010 年前后经典 Windows 水晶玻璃播放器 AIRPLAY (Zion)** 的现代化高保真复刻与演进——在保留晶莹分体玻璃壳、磁吸拼贴与克制交互的同时，全面拥抱现代流媒体生态、物理弹簧动效与 macOS 原生 Liquid Glass。

## 双端概览

| 维度 | macOS (`AirMuse_macOS/`) | Windows (`AirMuse_Remastered/`) |
| :--- | ---: | :--- |
| **技术栈** | Swift 6.2 (Strict Concurrency) · AppKit · Core Animation · WKWebView | C++20 · Win32 Layered Window · GDI+ · WebView2 · SMTC |
| **视觉引擎** | `Original`（九宫格水晶复刻）与 `Enhanced`（macOS 26+ `NSGlassEffectView`）双模，支持 `1.0×` / `1.2×` / `1.5×` 缩放 | 4× 超采样水晶玻璃外框、离屏位图缓存、镜面扫光与弹簧阻尼动画 |
| **已接入音源** | **Apple Music**（AMP API + WebEngine）、**YouTube Music**（InnerTube + 独立持久会话）；预留 Spotify / QQMusic / Local 扩展 | Apple Music 直连引擎、SMTC 隔离监听与多源 Web 适配器 |
| **特色能力** | Motion V2 动效调度、三元素守恒启动形变、Liquid Fusion 播放队列、置信度多源歌词、可观测性诊断中心 | 极致轻量体积、独立迷你条与歌词磁吸停靠、三源歌词匹配 |

## 核心特性

### 品牌符号与三元素守恒启动形变
- **LOML ⇄ Music.log 几何同构**：母品牌 **LOML（吾生志）** 的双竖臂与中央 45° 菱形，可通过旋转、平移与四顶点连续插值直接形变为 **Music.log（乐志）** 的上下双玻璃条与中央播放三角 `▶`（矢量与位图资产位于 `icon/` 与 `icon/loml/`）。
- **纯 GPU 启动动画 (`LaunchLogoMorphOverlayView`)**：通过 `CAGradientLayer` + `CAShapeLayer` 驱动 **LOML 登场 → Music.Log → 主面板双玻璃条与播放按钮** 的三段式连续变形，随后自然展开歌词与资料库面板；支持两种收尾风格与顶栏即时重播：
  - **亮相后归位（默认）**：播放三角落位成真实播放键并短暂停留，随后柔和切回歌名/歌手（悬停时保持控制栏）。
  - **直接淡入**：播放三角滑向播放键的同时直接交叉淡入最终面板态。
- **原生透明图标**：打包脚本自动嵌入无底板透明 `MusicLog_Transparent.icns`，菜单栏通过 `BrandLogoRenderer` 原生绘制矢量模板图标以适配浅色/深色系统状态栏。

### 经典水晶玻璃与 Motion V2 动效体系
- **双模玻璃材质 (`GlassSurface` / `PlayerLayerComposer`)**：
  - `Original` 模式 1:1 复刻 AIRPLAY-zion 九宫格透明水晶边框、物理凹槽缝隙、极光激光雾效（`AuroraGlassFogView`）与原始位图精灵图集（`MAINCONTROL` / `MINICONTROL` / `WINDOWBUTTON` / `TIMEFONT`）。
  - `Enhanced` 模式在上下玻璃条与悬浮胶囊中叠加 macOS 26 原生 `NSGlassEffectView`（Liquid Glass），中段机身保持高对比度深色底并叠入专辑封面氛围晕染（`ambientTintLayer`）与高斯镜面扫光（M08）。
- **权威动效调度 (`MotionCoordinator`)**：统一治理 M01–M26 全链路动效，内置冲突域代际防抖（Latest-Intent-Wins）、Model-First 中断重定向、子步积分物理弹簧（`SpringValue`）与按需 `CADisplayLink`（空闲零唤醒），并自动响应系统的 **减弱动态效果** 与 **降低透明度** 无障碍设置。

### 多窗口协同与平台解耦架构
- **主控、迷你条与桌面歌词**：主控面板采用左封面 + 右信息/悬停播控的紧凑布局，底栏集成多平台入口与 **Liquid Fusion** 播放队列停靠浮层；独立透明迷你条支持横向拉伸调宽与 10 秒轮播；桌面歌词支持多源置信度匹配（`LyricsConfidenceScorer`）、延迟微调与纯 GPU 两段式收起为单行迷你歌词条。
- **彻底解耦的多平台运行时**：通过 `CompositionRoot` 显式构造器注入装配所有模块，由 `PlatformRuntime`（`ProviderSessionRegistry` + `EngineRouter`）统一调度各平台隔离会话与播放引擎，平台专属登录与视图独立隔离在 `ProvidersUI`，并提供不链接 Apple Music 适配器的独立调试宿主 `FixtureHost`。
- **本地可观测性与诊断中心**：全链路结构化本地日志、敏感信息自动脱敏、实时状态快照、性能聚合与一键导出 ZIP 诊断包（详见 `AirMuse_macOS/docs/observability/`）。

## macOS 模块架构

```mermaid
flowchart TB
  App["App / FixtureHost (CompositionRoot 显式装配)"]
  UI["UI & DesignSystem (GlassSurface · Motion V2 · ProvidersUI)"]
  Biz["Application · PlaybackCoordinatorV2 · LyricsEngine"]
  RT["PlatformRuntime (ProviderSessionRegistry · EngineRouter)"]
  Prov["Providers (Apple Music · YouTube Music · 扩展位)"]
  Core["Domain & Infrastructure (模型协议 · SQLite · CredentialVault · 日志)"]

  App --> UI
  App --> Biz
  UI --> RT
  Biz --> RT
  Biz --> Core
  RT --> Prov
  Prov --> Core
```

## 目录结构

```text
AirMuse/
├── AirMuse_macOS/                # macOS 原生版本 (Swift 6.2 + AppKit + Core Animation)
│   ├── Package.swift             # SwiftPM 工程清单
│   ├── Sources/
│   │   ├── Domain/               # 领域模型、播放来源、媒体动作与 Provider 协议
│   │   ├── Infrastructure/       # SQLiteStore、ImageCacheV2、CredentialVault、HTTPClient、诊断管道
│   │   ├── PlatformRuntime/      # ProviderSessionRegistry、会话域与 EngineRouter
│   │   ├── Application/          # ApplicationServices 与 MediaResourceStateStore
│   │   ├── Providers/            # AppleMusic、YouTubeMusic 及 Spotify / QQMusic / Local / SMTC 扩展
│   │   ├── Playback/             # PlaybackCoordinatorV2、PlaybackStore、QueueManager 与分页加载
│   │   ├── Lyrics/               # LyricsEngine、LyricsRepositoryV2、LyricsConfidenceScorer
│   │   ├── DesignSystem/         # 原版水晶皮肤、Liquid Glass、Motion V2、BrandLogoRenderer、启动形变
│   │   ├── UI/                   # Player、MiniPlayer、Lyrics、Library、UnifiedStageController、Log
│   │   ├── ProvidersUI/          # 隔离的各平台专属账号与认证界面
│   │   ├── App/                  # AppDelegate、AppLifecycleCoordinator 与 CompositionRoot
│   │   └── FixtureHost/          # 不依赖 Apple Music 适配器的独立 UI / 动效宿主
│   ├── Tests/                    # DomainTests / PlaybackTests / Unit / DesignSystemTests / VisualRegression
│   ├── docs/                     # Motion V2、平台解耦、播放队列、搜索重构、可观测性等架构文档
│   └── scripts/build.sh          # macOS 应用打包、嵌入图标与签名脚本
├── AirMuse_Remastered/           # Windows 原生版本 (C++20 + GDI+ + WebView2 + SMTC)
│   ├── CMakeLists.txt
│   ├── run.ps1                   # Windows 一键编译与启动脚本
│   ├── assets/                   # 4× 超采样玻璃与控件 PNG 资产
│   └── src/
│       ├── core/                 # AppController、WinCommon
│       ├── media/                # WebSourceProvider、Apple Music 直连引擎与多源适配器
│       └── ui/                   # MainWindow、LyricsWindow、LibraryWindow、GlassRenderer、DockManager
├── icon/                         # Music.log（根目录）与 LOML（loml/）矢量/透明 PNG/.iconset/.icns 资产
│   ├── generate_logo.py          # 基于三元素守恒几何的一键 SVG/PNG/ICNS 生成器
│   ├── README.md                 # 图标规格与生成参数说明
│   ├── MusicLog_Transparent.icns # 完全透明无底板的 macOS 图标包（build.sh 默认使用）
│   └── loml/                     # LOML（吾生志）母品牌独立矢量、PNG 与 .icns 资产
├── airplay/                      # AIRPLAY-zion 原版逆向工程资料、RLE 解码器与解包位图资源
│   ├── docs/                     # 逆向工程报告与迷你模式规格说明书
│   ├── resources/                # 解密 32-bit ARGB PNG 位图、图标、二进制数据与 manifest.json
│   └── src/                      # C++ 逆向参考实现与 RLE 编解码器
├── AIRPLAY-zion.exe              # 原版参考可执行文件
└── AIRPLAY-zion_unpacked.exe     # 脱壳后用于静态逆向分析的可执行文件
```

## 构建与运行

### macOS (`AirMuse_macOS`)

**环境要求**：macOS 26+，Swift 6.2+（Xcode / CommandLineTools）

```bash
cd AirMuse_macOS

# 方式一：构建并打包为应用后自动启动
bash scripts/build.sh

# 仅打包不启动，或构建 Release 包
bash scripts/build.sh --no-open
bash scripts/build.sh --release --no-open

# 方式二：运行设计系统与动效测试套件
swift test --disable-sandbox --filter DesignSystemTests
```

### 重新生成 Logo 资产 (`icon/`)

**环境要求**：Python 3（Pillow）及 Google Chrome 或 `rsvg-convert`（保留完整 Alpha 透明通道）、macOS `iconutil`

```bash
cd icon
python3 generate_logo.py
```

### Windows (`AirMuse_Remastered`)

**环境要求**：Windows 10 (1809+) / Windows 11、CMake 3.20+、Ninja、Visual Studio 2022 (MSVC v143)

```powershell
cd AirMuse_Remastered

# 一键编译并启动
.\run.ps1
```

或使用 CMake 手动构建：

```powershell
cd AirMuse_Remastered
cmake -B build -G "Ninja" -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release
```

## 开源许可证

本项目遵循 MIT 许可证，详情请参阅仓库源码。
