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

## B3.1 两种播放器呈现方式

“设置 → Developer Tools → Player Presentation”可选择 **Original Player** 或 **AVKit Shell (Experimental)**。默认仍为 Original；设置只影响下一次开片，播放途中不会切换。集数页、本地测试影片及工具页网络影片均进入同一个 Presentation Router。

两者均只用 MPVKit 播放真实媒体。Shell 的 AVPlayer 只读取 Bundle 黑片，按 MPV duration 创建静音 Shadow Timeline；VOD 使用 AVKit 控制列，Live／未知时长使用独立 Focus 控制，音轨／字幕仍交给 MPV。URL、Headers、Cookie、标题、番剧名、集名、Start Position 和 isLive 经 TVPlaybackRequest 保留；已知 Live 需调用方明确提供标记，当前规则解析器没有新增直播识别。

Router 在新 Session 前停止旧引擎，等待旧全屏界面完成关闭后才打开排队的新请求。Back／背景／完整播放结束会停止并返回原页面；前景恢复不自动重建 Core。Original 的既有控制界面保持原样，EOF 返回只由 Router 管理。没有新增自动连播。

**本轮只有正式 App 的 Simulator SDK 与 Device SDK 编译通过，没有安装、启动、Remote、网络播放或真机验证。** B1.1 Native Scrubber 2→8／8→4 仍 BLOCKED，Shell 仍为 Experimental。Now Playing 完整隔离未解决；PiP／AirPlay 不支持。不得把编译通过当作播放通过。

工程按文件引用 `../experiments/AVKitShellProbe/Sources/` 的五个 Shell 元件，不包含实验 main.m、Scene 或相容性替身。黑片按资源引用进入 Bundle 根目录，原 Media 目录不变。修改与生命周期细节、编译命令／日誌见 [TrackD0 B3.1](TrackD0.md)。

### B3.2 Runtime Acceptance

正式 B3.1 成品已安装到 tvOS 27.2 Simulator 实际操作。本地影片在两种播放器均有 MPV 画面；Original 暂停／继续、后退 Seek、普通双向切换、Shell 背景清理与回前景不开片有证据。音讯仍待人工听证。

**不具备将 Shell 切为正式默认的条件。** 发现快速确认后的 Stopped 状态、1.5× 选择流程未达到实际变速、预期 MPV Audio／Subtitles 菜单未出现等问题，未修改程式来让测试通过。精确 Native Scrubber 2→8／8→4 仍 BLOCKED；按阶段门槛未测试网络 HLS、Headers／Cookie、缓冲、Live 或多轨字幕。具体 PASS／FAIL／BLOCKED／NOT TESTED、复现与修复建议见 [TrackD0 B3.2](TrackD0.md)；原始日志和截图在 `.validation/b3-2/`。B3.1 上文“没有启动”的说明是历史阶段，不代表本轮结果。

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
- `Application/TVBusiness.swift`：tvOS 页面状态、来源搜索协调及规则持久化。
- `Compatibility/UpstreamValueTypes.swift`：只保留与 iOS Controller / Store 同文件的两个原有值类型，避免引入整个 AppEnvironment 或验证码 UI；来源写在文件头。
- `project.yml`：按文件引用原有 Bangumi API / 模型 / 缓存、SearchParser、规则模型、RuleEngine、API / XPath 策略、RuleHTTPClient、目录与导入服务；不复制 HTTP/API/XPath 业务实现，不引入 iOS 页面。
- `Application/TVRuleDiagnostics.swift`：脱敏的阶段日志与章节协调；搜索及 XPath / API 仍调用原 RuleEngine。
- `Application/TVStaticMediaResolver.swift` / `TVMediaPageClient.swift`：静态媒体解析、受限 iframe 导航、播放页 HTTP / Redirect / 内存 Cookie 适配，见 B3.4 记录。
- `Application/TVStyle.swift`：暗色背景、绿色强调及封面背景处理。
- `TVPlaybackRequest.swift`、`PlaybackMVP.swift`、`TVPlayerView.swift`：独立 MPV 播放模块。C2 增加控制浮层、实际轨道与速度属性；Metal / gpu-next / Vulkan / MoltenVK 与 audiounit 初始化配置不变。
- `../experiments/WebKitRuntimePoC/`：独立，保持暂停，不参与 App 编译。

原 `PluginSearchService` 直接依赖 iOS CAPTCHA 协调，故 tvOS 协调层直接调用同一个 RuleEngine，每批最多搜索 4 个来源。原 `EpisodeMediaResolver` 使用隐藏 WebView，故此处独立适配直链及静态 HTML，不导入浏览器。

以下为 Track C 初期边界；当前能力已由文末 B3.4 扩充记录更新。静态解析检查明确的 `<video src>`、`<video><source src>`、一层 iframe，以及 JSON 字面量形式的 `player_*` 配置（只解码声明的百分号 / Base64 编码）；复用 EpisodeURL / MediaUtility，不执行任意网页 JavaScript。播放请求保留 URL、HTTP Headers（UA / Referer / 已有匹配 Cookie）、标题、集名、Start Position。静态解析中的 Cookie 来自原存储，当前没有登录 / CAPTCHA 获取它们的流程。扩展名不明确的媒体、动态播放器、复杂 iframe 链暂未覆盖；URLSession 请求仍遵循系统 ATS，不扩大网络权限。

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


### B3.3 Targeted Runtime Bugfix

已修復並在 tvOS 27.2 Simulator 操作驗證：Original 快速確認重入（完整請求去重與 session 專屬 controller）、原生 1×/1.5×/2× → MPV 真實變速、可辨識的 Kazumi MPV Tracks 入口、原生番劇與集數標題。速度有 MPV readback 與實際媒體時間增長證據；giriGiriLove《学生会也有洞！》01/02 有 MPV 畫面。兩種播放器 EOF、Back、Shell 背景清理及回前景再開均有紀錄。Simulator/Device arm64 SDK 最終皆 BUILD SUCCEEDED；MPV 初始化與渲染管線未改。

Tracks 目前驗收入口、單音軌勾選及 Subtitle Off；多音軌／獨立字幕切換尚未驗收。精確 Native Scrubber 2→8/8→4 仍 BLOCKED，音訊待人工聽證，真機未測；**維持 Original 為產品預設**。詳見 [TrackD0 B3.3](TrackD0.md) 與 `.validation/b3-3/` 的截圖、脫敏日誌及 speed-evidence.json。沒有 Commit/Push。


## B3.4 來源相容性

已在獨立 `feature/tvos-source-compatibility` 分支盤點 App 內的 17 個規則。指定樣本目前為 **2 PASS／10 PARTIAL／5 FAIL**：giriGiriLove 2.6 回歸通過，新增 MXdm 2.4 第二條線路的實際 MPV HLS 播放；第一線 CDN HTTP 403 不算成功。搜尋／選集／取得 URL／MPV 播放分開計分，結果不代表全部番劇或線路都能播放。

靜態適配新增有限播放器 URL 字面量、MacCMS 播放頁跳轉、六層上限、JSON／MIME 與保留簽名 query；播放頁 HTTP 有每次解析的記憶體 Set-Cookie jar、Referer／UA 與跨 origin 頭隔離。沒有執行任意網頁 JS，沒有改共享 iOS 規則引擎、MPV Core 或 B3.3 Router／Bridge。AGE 首線定位到 Ticket／簽章／protobuf 加解密協議，仍未取得媒體；不再以此直接斷言必須 WebKit。

完整 [17 來源矩陣與根因](TrackB34.md)、[JSON 結果](SourceCompatibility.json)、[測試指令](KazumiTVSourceTests/README.md)。受控測試與 opt-in Simulator MPV 回歸已有證據；真機及人工聽音未驗收。Original 仍為預設，Shell 仍為 Experimental；本輪未 Commit／Push。

## B3.5 本機 JavaScript Runtime

正式來源入口已使用 `TVSourceResolver`：既有直鏈／靜態解析優先，其後是 Provider Adapter 與受限 JavaScript 資料表達式。JSContext、fetch／XHR、Cookie jar、基本 DOM 與固定雜湊 script 都在 tvOS App 內，沒有 Mac／LAN／雲端瀏覽器 Helper。沒有修改 MPV 或 AVKit Bridge，Original 仍為預設。

31 項受控測試通過，Simulator／Device SDK App 編譯成功，giriGiriLove／MXdm 第二線路實際 MPV 回歸通過。**AGE 尚未播放成功**：已實際執行 pinned Go/WASM、簽章、protobuf POST 與外層 AES；Code 6 回應的內層解密為空，未取得媒體 URL。sorani 播放 API canPlay=false；xfdmnext 播放 API HTTP 429/rate_limited。沒有新增端到端 PASS 來源。

公開 JSContext 沒有可用的硬 CPU 中斷／每 Context heap quota；計時器不構成 sandbox。未審查的完整遠端腳本預設拒絕，動態 script 需要明確 pin，AGE 固定資產仍沒有硬 CPU／heap 保證。DOM／網路是受限子集；Service Worker、MSE／EME、WebSocket、blob、WebRTC、IndexedDB、CAPTCHA／Browser Login 未支援。真機／人工聽音未驗收。

詳見 [B3.5 實作、能力邊界與失敗證據](TrackB35.md)、[分階段來源矩陣](SourceCompatibility.json)。沒有自動 Commit／Push。
