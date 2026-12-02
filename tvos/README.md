# Kazumi TV

独立的原生 tvOS 应用。当前已完成 **首页 → Bangumi 搜索 → 详情 → 播放来源 → 线路 / 集数 → MPV 播放**。XcodeGen 工程、Target 与 Scheme 继续使用 `KazumiTVMPVProbe`，显示名称为 Kazumi TV，Bundle ID 保持 `dev.azhu.kazumi.tv.mpvprobe`。

## 使用

1. 生成工程，打开 `tvos/KazumiTV.xcodeproj`，选择 `KazumiTVMPVProbe` 与 Apple TV Simulator，Build & Run。
2. 首页显示真实 Bangumi 趋势内容 Hero、热门海报与当日放送；进入“搜索”，输入名称或选择搜索建议。
3. 进入详情，选择“选择来源与集数”。来源搜索名称可改为原名或简称；手动选择名称、季度正确的匹配项。
4. 选择线路，再选集数。支持的直链 / 静态页面解析成功后通过 `TVPlaybackRequest` 交给 MPV。
5. 播放时默认隐藏控制；确认键显示，5 秒无操作自动隐藏。Play/Pause 暂停 / 继续；控制隐藏时左右 Seek ±10 秒，控制显示时方向键移动按钮焦点。按钮提供 ±10 秒、暂停、音轨 / 字幕 / 速度选项与返回。Back / Menu 返回集数页并销毁播放器。
6. “设置 → 播放来源”可查看已安装规则、浏览规则目录、安装 / 移除规则，或导入 JSON / `kazumi://` 链接。规则保存在此 tvOS App 的 UserDefaults，首次使用仓库已有的 giriGiriLove 2.6 种子规则。安装目录规则是用户主动操作，不会自动更新种子规则。
7. 本地测试影片和播放器工具已移至“设置 → Developer Tools”；工具页可输入 HTTP/HTTPS MP4、HLS 地址及运行原 core diagnostics。

本阶段无收藏 / 历史 / 登录 / 自动连播。未引入 WebKit Runtime、验证码或私有 API。需要浏览器脚本、CAPTCHA 或网页登录的来源会保留条目信息并显示错误 / 不支持提示；安装规则本身不保证站点可播放。

## 编译

最低 tvOS 26.0；本机使用 Xcode 27.2（27B52）、XcodeGen 2.49.0、tvOS 27.2 SDK 与 arm64 Simulator。

```sh
xcodegen generate --spec tvos/project.yml --project tvos
mkdir -p tvos/.validation
xcodebuild build \
  -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -derivedDataPath tvos/.validation/DerivedData-track-c \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

首次构建需下载精确版本的 MPVKit `1.1.0-n9.0.2`（非 GPL 产品）及 Fuzi `3.1.3`。包已解析后可加 `-disableAutomaticPackageResolution`。Fuzi 直接编译源码并链接系统 libxml2；本轮已实际通过 Simulator / Device SDK 编译，不只依赖 Package.swift 平台声明。

Device SDK 编译：将 destination 改为 `generic/platform=tvOS`，DerivedData 改为 `.validation/DerivedData-track-c-device`。上述命令关闭本次构建签署，不能据此安装真机。工程保留原 tvOS Team `BD7YPGG369`；原 iOS / Catalyst 设置不变。

安装、启动已运行的 Simulator（先用 `xcrun simctl list devices available` 确认自己的 UDID）：

```sh
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  tvos/.validation/DerivedData-track-c/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app
xcrun simctl launch --terminate-running-process --console \
  594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
```

## 结构与复用边界

- `KazumiTVMPVProbe/Application/TVApplication.swift`：原生电视首页、搜索、详情、海报与应用导航 / 播放呈现。
- `Application/TVSourceViews.swift`：来源搜索、线路 / 集数、规则管理。
- `Application/TVBusiness.swift`：tvOS 页面状态、来源搜索协调、规则持久化及静态媒体适配。
- `Compatibility/UpstreamValueTypes.swift`：只保留与 iOS Controller / Store 同文件的两个原有值类型，避免引入整个 AppEnvironment 或验证码 UI；来源写在文件头。
- `project.yml`：按文件引用原有 Bangumi API / 模型 / 缓存、SearchParser、规则模型、RuleEngine、API / XPath 策略、RuleHTTPClient、目录与导入服务；不复制 HTTP/API/XPath 业务实现，不引入 iOS 页面。
- `Application/TVRuleDiagnostics.swift`：脱敏的阶段日志、章节协调与播放页 HTTP / 重定向适配；搜索及 XPath / API 仍调用原 RuleEngine。
- `Application/TVStyle.swift`：暗色背景、绿色强调及封面背景处理。
- `TVPlaybackRequest.swift`、`PlaybackMVP.swift`、`TVPlayerView.swift`：独立 MPV 播放模块。C2 增加控制浮层、实际轨道与速度属性；Metal / gpu-next / Vulkan / MoltenVK 与 audiounit 初始化配置不变。
- `../experiments/WebKitRuntimePoC/`：独立，保持暂停，不参与 App 编译。

原 `PluginSearchService` 直接依赖 iOS CAPTCHA 协调，故 tvOS 协调层直接调用同一个 RuleEngine，每批最多搜索 4 个来源。原 `EpisodeMediaResolver` 使用隐藏 WebView，故此处独立适配直链及静态 HTML，不导入浏览器。

静态解析检查明确的 `<video src>`、`<video><source src>`、一层 iframe，以及 JSON 字面量形式的 `player_*` 配置（只解码声明的百分号 / Base64 编码）；复用 EpisodeURL / MediaUtility，不执行任意网页 JavaScript。播放请求保留 URL、HTTP Headers（UA / Referer / 已有匹配 Cookie）、标题、集名、Start Position。静态解析中的 Cookie 来自原存储，当前没有登录 / CAPTCHA 获取它们的流程。扩展名不明确的媒体、动态播放器、复杂 iframe 链暂未覆盖；URLSession 请求仍遵循系统 ATS，不扩大网络权限。

## Track C2 最终验证

AGE 1.6 已在 App 内实际载入，与本机 macOS 规则字段一致。《学生会也有洞！》匹配《脑洞学生会》，解析出 5 条线路、首线路 8 集；第一集播放页和 iframe 均 HTTP 200。阻塞在 `yyds.wuzhoupai.com:8443` 返回编码播放器配置和外部脚本，当前静态解析不能取得最终媒体 URL，未交给 MPV，不能宣称 AGE 播放成功。

本机 tvOS 27.2 Device / Simulator SDK 没有公开 WebKit module；官方 WKWebView 不列出 tvOS，不能把 iOS WebView 小改直接移植。未使用私有 API，未扩展 Runtime PoC。详见 [C2 最终记录](TrackC2.md)，包含逐阶段日志、官方 API 证据、回归结果及五页截图。

giriGiriLove 2.6 同一番剧 cht 第一集实际远端 HLS 播放通过，时长 1420.096492 秒，真实画面、`gpu-next` / `audiounit` / 48 kHz stereo、Pause / Resume / Seek +10、速度 1→1.25→1 和 Back 均有运行证据。退出日志确认核心销毁及 GPU 剩余分配 0 MB。实际可听音量仍待人工确认，Apple TV 真机验收 Pending。

最终验收修复了详情简介区域的双向焦点导航、展开后的滚动位置，以及播放器隐藏控制时的聚焦玻璃遮挡。最终版本确认键可反复唤出控制，后退 10 秒与 Back 已复查；五页实际 Simulator 截图及最终运行日志见 [TrackC2.md](TrackC2.md)。

## Track C 历史结果

tvOS 27.2 Simulator：首页热门与海报、搜索结果、详情、来源、集数均实际加载。通过 UI 搜索《葬送的芙莉莲》，选择 giriGiriLove 2.6 → 第一季 → cht → 01，MPV 播放实际远程 1080p H.264 MP4，时长 1560.895 秒；画面与时间更新正常，Pause / Resume / Seek / Back 通过。日志确认首帧显示、`gpu-next`、`audiounit`、48 kHz stereo；实际可听音量仍需人工确认。Back 后记录 core 销毁、GPU 剩余分配 0 MB，返回搜索结果焦点保留。

Simulator 与 generic tvOS Device SDK build 均成功；没有实体 Apple TV 验收。规则目录实际加载及焦点浏览通过；经授权，7sefun 安装及随后移除也已通过，最终保留原种子规则，详见 [开发记录](TrackC.md)。HLS、任意规则兼容性、验证码、网络异常分支未宣称通过。

实际截图（本地验证输出，不加入版本控制）：[首页](.validation/track-c-home.jpg)、[搜索](.validation/track-c-search.jpg)、[详情](.validation/track-c-detail.jpg)、[集数](.validation/track-c-episodes.jpg)、[远程播放](.validation/track-c-playback.jpg)、[规则目录](.validation/track-c-rules.jpg)。编译与运行日志见 `.validation/track-c-*.log`。

## 原创本地媒体与历史记录

`KazumiTVMPVProbe/Media/phase1-test.mp4` 是原有 AVFoundation 生成的 12 秒 1280×720 / 30 FPS H.264 + AAC mono 48 kHz 测试图与交替音，未重新生成。SHA-256：`53569d8f7fc30fde7f25d2465d453f3c5fbaa1c8d991a185a6daf3592fe51a06`。生成器 `Tools/GenerateTestMedia.swift` 保留，拒绝覆写已有文件。

资源目录必须保持 `Media/`；App 根目录放 `Resources/` 曾导致 Foundation Bundle 布局误判、安装报 Missing bundle ID，修复过程保存在 [Track B 报告](../docs/tvos/track-b-phase1-mpv-playback.md)。生成工程、DerivedData、截图及日志由 `.gitignore` 排除。已有 UI 测试 Target 保留，本轮未扩展或执行自动化测试框架。
