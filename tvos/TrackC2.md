# Track C2 — Compatibility & Experience Refinement

最终验证：2026-12-03。沿用 `feature/tvos-phase0-mpv-validation` 的现有未提交工作；开始时 `git status --short --branch` 为 `?? docs/`、`?? experiments/`、`?? tvos/`，因此 tracked `git diff --stat` / `git diff` 为空，并不表示这些目录没有改动。恢复时本文件尚不存在，本次补齐记录。未执行 reset / clean / stash / commit / push，未修改 iOS / Catalyst、Bundle ID、Team、Entitlements、MPVKit 版本或 WebKit PoC。

## AGE 1.6 实测结论

指定样本：Bangumi《学生会也有洞！》→ AGE《脑洞学生会》→ 第一条线路 → 第一集。**未播放成功**，不是规则未安装或 XPath 搜索失败；首次能力分歧发生在 iframe 的动态媒体提取阶段。

| 阶段 | 实际结果 |
| --- | --- |
| 安装 / 加载 | Simulator 保留 17 个已安装来源，AGE 1.6 在来源 UI 可见。读取 App UserDefaults `kazumiTV.rules.v1`，与 macOS `~/Library/Application Support/Kazumi/rules/v2/plugins.json` 的 AGE 1.6 字段逐项比较，无差异。未重置来源列表。 |
| 搜索 / 匹配 | 搜索《学生会也有洞！》，AGE 返回《脑洞学生会》，详情 `/detail/20260293`。 |
| 章节 | 原 XPath 策略解析出 5 条线路、合计 38 个章节项；首线路 8 集。UI 实际显示并可选。 |
| 第一集播放页 | `https://www.agedm.io/play/20260293/1/1`，HTTP 200，`text/html`，53815 bytes。 |
| iframe | 成功发现并请求 `https://yyds.wuzhoupai.com:8443/?url=REDACTED`，HTTP 200，`text/html`，3933 bytes。 |
| 最终媒体 | `mediaExists=false`。iframe 没有静态 video/source 地址；包含编码的 `Vurl` / `PlayConfig` 以及外部播放器脚本。未取得可交付的 MP4 / M3U8。 |
| MPV | 未创建该 AGE 集数的 PlaybackRequest，也未将 iframe 冒充媒体交给 MPV。UI 显示具体阻塞原因，保留其他来源入口。 |

运行证据：`.validation/track-c2-verification-runtime.log`，失败画面：[AGE 1.6](.validation/track-c2-age16-verification.jpg)。原始页面包含 Ticket 等临时值，未将响应正文或敏感值写进报告。实际脱敏日志：

```text
TV_RULE name=AGE stage=search request=https://www.agedm.io/search?query=REDACTED method=GET
TV_RULE name=AGE stage=search statusClass=2xx contentType=not-exposed-by-shared-client bytes=14857
TV_RULE name=AGE stage=chapters request=https://www.agedm.io/detail/20260293 method=GET
TV_RULE name=AGE stage=chapters statusClass=2xx contentType=not-exposed-by-shared-client bytes=39755
TV_RULE name=AGE stage=chapters roads=5 episodes=38
TV_RULE name=AGE stage=media-page request=https://www.agedm.io/play/20260293/1/1
TV_RULE name=AGE stage=media-page http=200 contentType=text/html bytes=53815
TV_RULE name=AGE stage=static-parse mediaExists=false iframeExists=true
TV_RULE name=AGE stage=media-page request=https://yyds.wuzhoupai.com:8443/?url=REDACTED
TV_RULE name=AGE stage=media-page http=200 contentType=text/html bytes=3933
TV_RULE name=AGE stage=resolve-failed mediaExists=false reason=需要 JavaScript：yyds.wuzhoupai.com 返回编码的播放器配置与外部脚本，没有静态媒体 URL。当前不执行网页脚本，请选择其他线路或来源。
```

搜索 / 章节的共享 `RuleHTTPClient` 只返回正文，因此这里只能证明成功状态类别，不能假造精确 HTTP 状态或 MIME；播放页适配器记录的 200 与 MIME 来自实际 HTTPURLResponse。

## 与 macOS 原实现的差异及官方 API

本机未发现另外的 Kazumi-Swift checkout；只读对照本仓库 `ios/Runner/NativeApp/` 的原实现与已安装 macOS Kazumi 3.1.4 的规则。上一轮已观察到 macOS AGE 同条目、首线路首集真实画面（23:40）；本次复核其规则为 1.6。没有给 macOS 植入日志，故不能声称抓到了其每一条最终 HTTP 请求，无法证明两端最终请求完全一致。

- `Features/WebView/VideoSourceWebView.swift:84` 创建真正的 WKWebView，开启内容 JavaScript、设置持久 / 非持久 WKWebsiteDataStore、WKUserContentController 与消息代理；并非 URLSession 下载 HTML 后执行几个字符串替换。
- 同文件 `:115` 读取按规则保存的 Cookie / 登录 UA，`:166` 在导航前将 Cookie 写入 WKHTTPCookieStore，并复用 UA。持久网页仓库还保留站点存储。
- 同文件 `:244`、`:267` 安装 document-start / document-end 脚本，`forMainFrameOnly: false` 覆盖 iframe；`:413` 旧模式扫描 DOM iframe 并尝试 MediaUtility 解码；`:428` 新模式观察 Response.text / XHR 的 M3U8 响应，`:460` 扫描 video/source 并用 MutationObserver 等待动态 src。
- 同文件 `:295`、`:310` 处理桥接结果和相对 URL，`:533` 导航完成后按需重试注入。`Features/Player/PlayerController.swift:718` 通过 loadID 排除旧回调，将 event.url 写入 playbackURL；`PlayerScreen.swift:2257` 再交给 MPVPlayerContainer。规则 HTTP Headers / UA / Referer 属于播放请求，不是把整个浏览器交给 MPV。
- tvOS 继续复用原 Plugin / RuleEngine / API / XPath / RuleHTTPClient；`Application/TVBusiness.swift:156` 只适配直链、静态 HTML、一层 iframe、明确的 JSON 字面量播放器配置。不会执行 AGE 外部脚本，亦没有浏览器 DOM / XHR 环境。因此同一规则版本并不能使两端媒体解析能力一致。

针对当前 AGE iframe，**现有可工作的 macOS 路径依靠浏览器脚本运行环境**。HTTP 200 已证明当前请求可取得页面，未发现能支持“必须 CAPTCHA / 登录”的证据。并未证明服务端永远没有直接 API 或无法另行研究协议；本轮不扩展为解密器、浏览器实现或私有 Runtime。

| 检查对象 | 本次证据与限制 |
| --- | --- |
| tvOS 27.2 SDK Framework | `AppleTVOS27.2.sdk` 与 `AppleTVSimulator27.2.sdk` 的公开 Framework 目录均无 WebKit.framework。运行系统内是否另外带非公开组件不由此推断，本轮未动态加载。 |
| 官方 WKWebView API | Apple [WKWebView 文档](https://developer.apple.com/documentation/webkit/wkwebview)列出 iOS / iPadOS / Catalyst / macOS / visionOS，没有 tvOS。本机 arm64 tvOS Simulator 类型检查 `import WebKit` 报 `no such module 'WebKit'`，完整输出 `.validation/track-c2-webkit-sdk-check.log`。 |
| Simulator 可执行性 | 主 App 的静态解析与 MPV 已实际执行；官方 WKWebView 路径无法编译，不能把既有 Runtime PoC 的结果当成官方能力。 |
| Apple TV 真机 | 本轮无可用实体设备，运行验收 Pending；SDK 缺少公开 WebKit 的结论不依赖真机测试。未加私有 entitlement / selector。 |
| JavaScriptCore | 当前 tvOS SDK 有 JavaScriptCore framework；它提供 JS 引擎，不自动提供浏览器 DOM、iframe、Web Storage 与网页网络运行环境，不能直接替代这份 VideoSourceWebView。尚未为 AGE 实现或验证 JSCore 适配。 |

结论：目前没有可直接小改移植该 WebView 的官方 tvOS API。可继续采用规则已有的 HTTP / API 直链；若要通过伴随端解析服务，需要另行批准架构及凭据 / 会话传递设计，本次未实施。

## C2 已有实现与本次修复

| 文件 | C2 内容 |
| --- | --- |
| `KazumiTVMPVProbe/Application/TVRuleDiagnostics.swift` | 新增阶段日志、查询值 / Cookie / Token 脱敏；播放页 HTTP 状态、编码与重定向时域匹配 Cookie 适配。 |
| `Application/TVBusiness.swift` | 保留共享规则引擎；静态 player JSON 配置百分号 / Base64 解码；区分网络 / HTTP / 登录 / CAPTCHA / 动态 JS / 无媒体错误。通用配置解析不等于每个来源已实测通过。 |
| `Application/TVApplication.swift` | Hero、真实趋势 / 当日放送、详情信息层级、展开简介、Developer Tools 移入设置。本次实际发现并修复详情两个区域横向错位导致的上下焦点问题（focusSection）及展开时收起按钮离屏（ScrollViewReader）。 |
| `Application/TVSourceViews.swift` | 来源侧栏、规则版本与能力、匹配结果 / 实际章节数量、明确错误；线路与集数卡片、选择及播放器返回焦点。 |
| `Application/TVStyle.swift` | 延续原暗色底、绿色强调、0.65 封面比例，适配电视布局。 |
| `PlaybackMVP.swift` | 读取实际 MPV track-list、speed / aid / sid，增加控制属性；保留已验证的初始化、渲染与销毁路径。 |
| `TVPlayerView.swift` | 五秒自动隐藏的底部控制、标题 / 集数 / 时间、±10 秒、音轨 / 字幕 / 速度菜单。本次发现 plain Button 的聚焦玻璃外观遮住影片，最终使用只绘制透明 label 的自定义 ButtonStyle，保留 Button 的确认 / 方向 / Back 事件；没有改 MPV 核心。 |
| `README.md`、`TrackC2.md` | 更新操作方法、边界、实际验证与交付证据。 |

本次续跑直接修改的生产源码只有 `TVApplication.swift` 与 `TVPlayerView.swift`，其余 C2 代码沿用前轮。没有重新设计页面，没有创建新 Target / PoC / 测试框架。`tvos/project.yml` 原配置不变；重新生成忽略的 xcodeproj，自动包含上述源码。保留原 UI 测试 Target，但本轮未运行或扩展它。

AVKit 官方 UI 依靠 AVPlayerViewController 的 AVPlayer，不能直接承载 libmpv。因此继续用 SwiftUI / UIKit 控制 MPV，未建立空 AVPlayer 桥接。[Apple tvOS 播放体验文档](https://developer.apple.com/documentation/avkit/customizing-the-tvos-playback-experience)

## giriGiriLove 与 UI 验证

giriGiriLove 2.6 →《学生会也有洞！》→ cht → 01：API 返回 2 条线路、共 16 章，单线路 8 集；直链 `https://akua.girigirilove.com/zijian/oldanime/2026/10/cht/SeitokainimoAnawaAruCHT/01/playlist.m3u8` 成功交给 MPV。画面实际可见，duration=1420.096492（23:40）。日志记录 `FIRST_FRAME_EQUIVALENT playback-restart + vo-configured + video-params; vo=gpu-next ao=audiounit`，音频参数 48 kHz stereo。**实际可听音量仍待人工确认**，日志不等于听音验收。

遥控器 Pause 后 time 连续保持 68.08925555555555；Resume 后时间继续。`CONTROL seek 10` 与实际进度跳转通过；速度 1→1.25→1 通过菜单与 MPV 回读确认。选项面板显示实际音轨 1；本媒体没有独立字幕，正确提示烧录字幕不可切换，未宣称多音轨 / 独立字幕切换实测通过。关闭选项后视频继续，没有触发错误销毁。Back 返回选集，方向键可移到下一集；日志记录 `DESTROYED core; Metal layer may now detach` 和 Vulkan GPU 剩余分配 0 MB。

Home、Detail、Source、Episode、Player 均通过真实 Simulator 遥控器入口操作。来源长列表上下滚动、来源右侧确认、选集上下 / 左右、cht / chs 切换均已操作；详情展开 / 收起及上下区域导航已修复后复查。Simulator 遥控器验证不替代实体 Siri Remote 手感验收。

其他来源：本次来源搜索中 LMM / mutefun 返回 HTTP 404、xfdmneo 返回 500；属于请求阶段错误，未标记为缺少 WebKit。7sefun 可匹配及显示章节数量，但本次没有完成其实际媒体播放回归，不宣称修复。AGE 仅指定首线路首集完成上述失败定位；其他番剧 / 线路兼容性未全面验证。

## 命令、构建及产物

Xcode 27.2（27B52），tvOS 27.2 SDK / Runtime，arm64 Apple TV 4K (4th generation) Simulator，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B`。Bundle ID 保留 `dev.azhu.kazumi.tv.mpvprobe`。

实际执行（重复构建仅用于修复实际发现的 UI 问题）：

```sh
git status --short --branch
git diff --stat
git diff
xcodegen generate --spec tvos/project.yml --project tvos
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -derivedDataPath tvos/.validation/DerivedData-track-c \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcrun simctl terminate 594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  tvos/.validation/DerivedData-track-c/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app
xcrun simctl launch --console 594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
xcrun simctl io 594537D4-94B9-4AD8-90E3-38BAD9651D5B screenshot --type=jpeg <截图路径>
```

官方 WebKit 检查只是在 `/private/tmp/kazumi-wk-sdk-check.swift` 写入 `import WebKit` 与 `let webViewType = WKWebView.self`，使用 `xcrun swiftc -typecheck -target arm64-apple-tvos27.2-simulator -sdk <xcrun 返回的 Simulator SDK> -module-cache-path /private/tmp/kazumi-wk-module-cache`。没有运行浏览器或新建工程。

主 App Simulator 最终编译通过（`BUILD SUCCEEDED`）、安装及启动成功。日志：`.validation/track-c2-verification-build.log`、`.validation/track-c2-verification-final-build.log`；AGE / 初轮播放器回归：`.validation/track-c2-verification-runtime.log`；最终修复后运行：`.validation/track-c2-verification-final-runtime.log`。日志与截图留在被忽略的 `.validation/`，未提交。未重新跑 generic Device SDK build；真机仍 Pending。

最终隐藏表面修复后复核：默认画面无遮挡，确认键可独立唤出面板，自动隐藏后可再次唤出；Pause / Resume、后退 10 秒、Back 返回与选集焦点移动均已实际操作。最终运行日志为 `.validation/track-c2-verification-controls-runtime.log`。退出确认核心销毁及 GPU 剩余分配 0 MB。中间透明 Color 方案无法稳定接收遥控器，已被最终自定义 ButtonStyle 替换，未把中间版本当成通过。

五页实际截图：[Home](.validation/track-c2-verification-home.jpg)、[Detail](.validation/track-c2-final-detail.jpg)、[Source](.validation/track-c2-final-source.jpg)、[Episode](.validation/track-c2-final-episodes.jpg)、[Player](.validation/track-c2-player-controls-verified.png)。播放器截图通过 Device Hub 的 Screenshot 按钮即时保存，再复制到 `.validation/`；同时保留 [无遮挡全屏画面](.validation/track-c2-player-final-verified.jpg)。定时截图只用于捕捉原有五秒隐藏窗口，没有新增测试设施。

## 尚未完成及阶段边界

AGE 该 iframe 动态配置的最终 URL 解析仍未实现；没有官方 tvOS WKWebView 可直接移植。真机、实际听音、多音轨与独立字幕样本、7sefun 等其他来源的完整兼容性仍待后续验证。WebKit Runtime PoC 保持独立暂停。下一阶段应由用户决定是否继续研究 AGE 的公开 HTTP 协议或伴随端方案；本轮不自动扩大架构范围。
