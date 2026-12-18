# AirMuse（Music.Log）

AirMuse 是一个跨平台桌面音乐微悬浮播放器与流媒体套件，灵感与视觉基因源自经典播放器 **AIRPLAY (Zion)**，并在 Windows 与 macOS 上以原生图形技术与现代流媒体引擎进行高保真复刻与重构。macOS 端进一步融入 **LOML（吾生志） → Music.Log** 的 Liquid Glass 双玻璃条设计语言与品牌动效体系。

---

## 核心特性

### 经典水晶玻璃美学与跨平台原生实现
- **Windows (`AirMuse_Remastered/`)**：基于 C++20、Win32 Layered Window、GDI+ 与 WebView2 构建，具备极低资源占用、4× 超采样水晶玻璃外框、SMTC 系统媒体控制集成、镜面扫光与弹簧阻尼动画。
- **macOS (`AirMuse_macOS/`)**：基于 Swift 6（Strict Concurrency）、AppKit、Core Animation、Core Graphics 与 WKWebView 原生构建，完整复刻 AIRPLAY-zion 九宫格透明水晶边框与原始位图精灵图集（`MAINCONTROL` / `MINICONTROL` / `WINDOWBUTTON` / `TIMEFONT`），支持 `Original`（纯原版复刻）与 `Enhanced`（macOS 26+ 局部 `NSGlassEffectView` 增强）双渲染模式，并提供 **`1.0×` / `1.2×`（默认）/ `1.5×`** 三档全局缩放快捷切换。

### 品牌标识与三段式启动形变动画
- **LOML ⇄ Music.Log 三元素守恒几何**：LOML（吾生志）的双竖臂与中央 45° 实心棱形可通过旋转、平移与四顶点连续插值直接形变为 Music.Log 的上下双玻璃条与中央播放三角 `▶`（矢量与位图资产位于 `icon/` 与 `icon/loml/`）。
- **纯 GPU 启动形变动画 (`LaunchLogoMorphOverlayView`)**：采用 `CAGradientLayer` + `CAShapeLayer` 驱动 **LOML 登场 → Music.Log → 主面板双玻璃条与播放按钮** 的三段式连续形变，完成后自动衔接歌词与资料库面板展开；支持在主面板顶栏切换两种收尾版本与即时重播：
  - **版本一（默认）**：播放三角落位成真实播放键并短暂停留亮相，随后柔和切回歌名/歌手（悬停时保持控制栏）。
  - **版本二**：播放三角滑向播放键位置的过程中直接交叉淡入最终面板态。
- **透明应用与菜单栏图标**：打包脚本自动嵌入无底板透明 `MusicLog_Transparent.icns`，菜单栏通过 `BrandLogoRenderer` 原生绘制矢量模板图标适配浅色/深色系统状态栏。

### 多窗口协同与交互体验
- **主播放器**：左右两栏紧凑布局（左栏常驻专辑封面，右栏展示曲目信息/悬停控制与胶囊进度条），支持鼠标跨越中线与触碰玻璃边界的光学镜面扫光；顶栏集成启动动画切换、缩放倍率、模式动画时长、渲染模式、置顶/迷你/最小化/退出等按钮；底栏集成多音源入口与 Liquid Fusion 双玻璃播放队列浮层。
- **独立迷你模式与横向调宽**：全透明水晶玻璃条支持鼠标/边缘横向拉伸调宽，非悬停状态下每 10 秒垂直轮播歌曲名、歌手与专辑，文字采用柔和暗雾光晕渲染；切换 Normal ⇄ Mini 时遵循三步编排时序并支持任意时刻中途打断反向恢复。
- **桌面歌词窗**：同步滚动歌词、翻译支持、滚轮/按钮延迟微调（±0.5s）；基于 `LyricsRelativeAnchor` 保持与主面板反向边缘齐平对齐，并通过纯 GPU `LyricsTransitionOverlayView` 完成两段式收起与展开至单行迷你歌词条。
- **平台解耦架构与多源媒体系统**：通过 `PlatformRuntime`、`Application` 与独立隔离的 `ProvidersUI`（按平台组织的账号与认证界面，如 `AppleMusic/Auth/`）以及不链接 Apple Music 适配器的独立验证宿主 `FixtureHost` 解耦上层交互与音源；集成统一的 Media Action System、播放来源追踪（`PlaybackOrigin`）、电台会话及 SWR 缓存。
- **本地可观测性与诊断中心**：全链路结构化本地日志、敏感信息脱敏、状态快照与内置诊断中心窗口（详见 `AirMuse_macOS/docs/observability/`）。

---

## 目录结构

```text
AirMuse/
├── AirMuse_macOS/                # macOS 原生版本 (Swift 6.2 + AppKit + Core Animation)
│   ├── Package.swift             # SwiftPM 工程清单
│   ├── Sources/
│   │   ├── Domain/               # 领域模型、播放来源、媒体动作与 Provider 协议
│   │   ├── Infrastructure/       # SQLiteStore、ImageCache、NetworkSession、Keychain、诊断管道
│   │   ├── PlatformRuntime/      # 引擎路由、会话域与平台运行时注册表
│   │   ├── Application/          # 应用层编排服务与资源状态存储
│   │   ├── Providers/            # AppleMusic（Amp-API + WebPlayer）、Spotify、QQMusic
│   │   ├── Playback/             # PlaybackStore、PlaybackCoordinatorV2、队列管理与分页
│   │   ├── Lyrics/               # LyricsRepositoryV2 同步歌词引擎
│   │   ├── DesignSystem/         # 原版皮肤、九宫格玻璃、Liquid Glass、BrandLogoRenderer、启动形变层
│   │   ├── UI/                   # Player、MiniPlayer、Lyrics、Library、UnifiedStageController、Log
│   │   ├── ProvidersUI/              # 隔离的各平台专属账号与认证 UI（如 AppleMusic/Auth/）
│   │   ├── App/                  # AppDelegate、AppLifecycleCoordinator 与组合根
│   │   └── FixtureHost/          # 不依赖 Apple Music 适配器的独立 UI/动效宿主
│   ├── Tests/                    # DomainTests / PlaybackTests / Unit / DesignSystemTests / VisualRegression
│   ├── docs/                     # Motion V2、平台解耦、媒体动作、可观测性等架构与验收文档
│   └── scripts/build.sh          # macOS AirMuse.app 打包、嵌入图标与签名脚本
├── AirMuse_Remastered/           # Windows 原生版本 (C++20 + GDI+ + WebView2 + SMTC)
│   ├── CMakeLists.txt
│   ├── run.ps1                   # Windows 一键编译与启动脚本
│   ├── assets/                   # 4× 超采样玻璃与控件 PNG 资产
│   └── src/
│       ├── core/                 # AppController、WinCommon
│       ├── media/                # WebSourceProvider、Apple Music 直连引擎与多源适配器
│       └── ui/                   # MainWindow、LyricsWindow、LibraryWindow、GlassRenderer、DockManager
├── icon/                         # Music.Log（根目录）与 LOML（loml/）矢量/透明 PNG/.iconset/.icns 资产
│   ├── generate_logo.py          # 基于三元素守恒几何的一键 SVG/PNG/ICNS 生成器
│   ├── README.md                 # 图标规格与生成参数说明
│   ├── MusicLog.icns             # 带深色玻璃圆角底板的 macOS 图标包
│   ├── MusicLog_Transparent.icns # 完全透明无底板的 macOS 图标包（build.sh 默认使用）
│   └── loml/                     # LOML（吾生志）母品牌独立矢量、PNG 与 .icns 资产
├── airplay/                      # AIRPLAY-zion 原版逆向工程资料、RLE 解码器与解包位图资源
│   ├── docs/                     # 逆向工程报告与迷你模式规格说明书
│   ├── resources/                # 解密 32-bit ARGB PNG 位图、图标、二进制数据与 manifest.json
│   └── src/                      # C++ 逆向参考实现与 RLE 编解码器
├── AIRPLAY-zion.exe              # 原版参考可执行文件
└── AIRPLAY-zion_unpacked.exe     # 脱壳后用于静态逆向分析的可执行文件
```

---

## 构建与运行

### macOS (`AirMuse_macOS`)

**环境要求**：macOS 26+，Swift 6.2+（Xcode / CommandLineTools）

```bash
cd AirMuse_macOS

# 方式一：构建并打包为 build/AirMuse.app 后自动启动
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

---

## 开源许可证

本项目遵循 MIT 许可证，详情请参阅仓库源码。
