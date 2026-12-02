# Track C 开发记录 · 2026-12-02

完成原生 tvOS Home → Search → Bangumi Detail → Source Selection → Episode Selection → MPV 的实际远程播放闭环。不是把 iPhone 页面搬到电视；导航使用 NavigationStack、原生 Button / NavigationLink、海报卡片、焦点分区，播放器使用独立全屏呈现。

## 本轮文件

新增：

- `KazumiTVMPVProbe/Application/TVApplication.swift`：首页、搜索、详情、海报、播放呈现。
- `KazumiTVMPVProbe/Application/TVSourceViews.swift`：来源、线路与集数、规则管理。
- `KazumiTVMPVProbe/Application/TVBusiness.swift`：页面状态、来源协调、持久化、静态解析。
- `KazumiTVMPVProbe/Compatibility/UpstreamValueTypes.swift`：原 CollectType / BangumiEpisode 声明与出处。
- `TrackC.md`：本记录。

修改：

- `KazumiTVMPVProbe/MPVProbeApp.swift`：入口改为 KazumiTVRoot，原 diagnostics 保留在播放器工具中。
- `project.yml`：白名单引用原业务源码，增加同版本 Fuzi 3.1.3 和已有规则种子 JSON 资源。
- `README.md`：当前使用方式、复用边界、实际结果。

生成物：`KazumiTV.xcodeproj`（忽略入库）、`.validation/DerivedData-track-c*`、日志与截图。本轮未修改 MPVKit、PlaybackMVP / TVPlayerView / TVPlaybackRequest、Media、本来的 docs / experiments 或任何 iOS / Catalyst 文件。Bundle ID、Team、Entitlements 保持不变。无 commit / push。

## 复用与必要适配

`project.yml` 是完整源码清单。复用原 `Features/Bangumi/Model`、BangumiAPI / BangumiSubjectCache / AnimeSeason / SearchParser、TimelineCache，`Features/Plugins/Model` / Engine / Network 及 CookieStore / PluginImportParser / KazumiRuleLink；另引用所需网络策略、日志、版本、日期格式工具。实际 Swift 6 编译通过。

不纳入原 PluginSearchService（依赖验证码流程）及 EpisodeMediaResolver（依赖 VideoSourceWebView）。TVSourceModel 调用同一 RuleEngine 的 search / queryChapters；TVStaticMediaResolver 只做直链 / 明确静态 HTML 适配，最终产生与规则引擎独立的 TVPlaybackRequest。不会把 useWebview 历史字段当作真实能力检测，实际 HTTP/API/XPath 可运行的规则仍尝试执行；失败保留来源与错误提示。

两个值类型原先分别与 LibraryStore 和 InfoController 同文件；tvOS 保留无逻辑修改的声明副本，文件头标明出处，后续上游同步须核对。没有为复用改动原 iOS 类。

Fuzi 3.1.3 是源码包，无额外包依赖，通过系统 libxml2 链接；Simulator / Apple TV arm64 Device SDK 实际编译链接均成功。MPVKit 精确版本及原二进制依赖不变。当前解析 Fuzi revision 为 `f08c8323da21e985f3772610753bcfc652c2103f`，MPVKit 为 `98c3453e252922e3136422da3fbb2e341ed9edc8`。

## 命令与结果

开始检查：`git status --short --branch` 显示 `feature/tvos-phase0-mpv-validation`，只有已有 `docs/`、`experiments/`、`tvos/` 未跟踪目录。保留所有内容，没有 reset / clean / stash / checkout / branch / commit / push 操作。结束核对 `git diff --name-only` 无原跟踪文件变更。

```sh
xcodegen generate --spec tvos/project.yml --project tvos
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -derivedDataPath tvos/.validation/DerivedData-track-c \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -derivedDataPath tvos/.validation/DerivedData-track-c-device \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
  tvos/.validation/DerivedData-track-c/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app/Info.plist
xcrun simctl list devices booted
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  tvos/.validation/DerivedData-track-c/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app
xcrun simctl launch --terminate-running-process --console \
  594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
xcrun simctl io 594537D4-94B9-4AD8-90E3-38BAD9651D5B screenshot --type=jpeg tvos/.validation/track-c-playback.jpg
```

首次共享构建未加 disableAutomaticPackageResolution，以解析新增 Fuzi；首次失败是遗漏 KazumiRuleLink 源码引用，补上后解决。App 首次编译的 SearchParser 参数标签错误已按原 API 修正。集数页首次运行发现 Road.data 是地址、identifier 是名称，已修正适配，并重新编译安装。海报标题文字区域加大以区分季度。两个最终 SDK build 均 **BUILD SUCCEEDED**；唯一构建 warning 是没有 AppIntents 依赖，跳过 metadata extraction。

辅助只读请求：使用 curl（20 秒超时）读取既有规则 `get_list?vod_name=葬送&offset=0&limit=5` 与 `get_detail?vod_id=25524`，分别保存临时 JSON，确认来源返回搜索条目和两个线路的直接 MP4 地址。实际 App 验证走 RuleEngine，不用这些响应替代业务请求或注入虚假结果。

## Simulator 实际验收

Xcode 27.2（27B52），tvOS 27.2，Apple TV 4K 第四代，UDID 如上。

| 项目 | 结果 |
| --- | --- |
| build / install / launch | 通过；最终 CFBundleIdentifier 为 dev.azhu.kazumi.tv.mpvprobe |
| 首页与热门海报 | 实际网络加载通过 |
| 搜索 | 选择《葬送的芙莉莲》建议，Bangumi 返回 5 条结果 |
| 详情 | 标题、海报、日期、28 话、评分、简介实际加载 |
| 来源搜索 | giriGiriLove 2.6 返回第一季、第二季条目，用户明确选择季度 |
| 线路 / 集数 | 第一季 cht / chs，普通集与 SP 集实际加载 |
| 远程播放 | cht 01：1920×1080 H.264 / 23.976 fps，1560.895 秒 MP4，实际画面显示 |
| Video / Metal | VO gpu-next；原 Vulkan / MoltenVK / CAMetalLayer 链路；日志 first video frame after restart shown |
| Audio | AO audiounit，48 kHz stereo 2ch floatp；实际听音尚待人工确认 |
| Pause / Resume / Seek | 实际遥控器操作通过；暂停 44.6279 秒 → 右键 Seek 至 47.6309 秒 → 继续 |
| Back / 焦点 | 返回集数、来源、详情、搜索正常；搜索海报焦点保留，结果不丢失 |
| 释放 | Back 后 DESTROYED core，GPU 剩余分配 0 MB |
| 规则目录 | gh-proxy 默认连接实际加载，方向键浏览及验证要求提示通过 |
| 规则安装 / 移除 | 获用户明确授权后，7sefun 1.3 下载、显示已安装及随后移除均通过；最终仅保留 giriGiriLove 2.6 |
| 实体 Apple TV | Pending；Device SDK 编译成功不等于真机验收 |

原本地 MP4 入口与资源保留；本轮主要验收远程业务流程，没有重复 core probe、压力测试或建立新自动化框架。网络错误 / 空结果 / 不支持页面的 UI 分支已实现，未逐个注入失败场景验收。HLS、其他规则、网页登录和任意静态 iframe 页面不宣称已验证。

完整本地证据：`.validation/track-c-app-build.log`、`track-c-device-build.log`、`track-c-runtime.log`；移除提示修正后的最终增量编译为 `track-c-final-build.log`、`track-c-final-device-build.log`，均成功，最终安装启动后首页仍显示 1 个来源（移除结果已持久化）。截图为 `track-c-home.jpg`、`track-c-search.jpg`、`track-c-detail.jpg`、`track-c-episodes.jpg`、`track-c-playback.jpg`、`track-c-rules.jpg`。这些生成物由 gitignore 排除。

运行日志关键事实：

```text
● Video --vid=1 (h264 1920x1080 23.976 fps)
EVENT file-loaded
AO: [audiounit] 48000Hz stereo 2ch floatp
VO: [gpu-next] 1920x1080 yuv420p
first video frame after restart shown
CONTROL toggle-pause
CONTROL seek 3
CONTROL toggle-pause
Destroyed VkPhysicalDevice ... with 0 MB of GPU memory still allocated.
DESTROYED core; Metal layer may now detach
```

## 剩余事项及下一步

可播放范围取决于站点实际返回。无浏览器的适配层不能处理动态 JS、登录或 CAPTCHA，也不把 HTTP 成功当成媒体可播放。静态媒体未覆盖的地址显示“不支持 / 可能需要浏览器”，不会修改 MPV 设置绕过。HTTP URLSession 请求遵循默认 ATS；无扩展名媒体、复杂 iframe、动态 token 仍需后续逐源研究。

规则安装按钮的可选 7sefun 验证曾被自动审批拦截：审批认为从外部目录下载并持久保存规则需要明确授权。未绕过；用户随后明确授权在 Simulator 安装并移除 7sefun，重新执行同一 UI 操作通过。安装后列表显示 7sefun 1.3（XPath），随后只移除该规则，保留 giriGiriLove 2.6。移除后的旧成功提示已修正为“已移除”。安装截图为 `.validation/track-c-rule-installed.jpg`。Mac 曾锁屏导致 CUA cgWindowNotFound，解锁后规则目录继续验证成功，此错误不是 App 崩溃。

建议下一阶段先做实体 Apple TV 的音画 / 遥控器验收、选定一小批可用静态规则及 HLS，再考虑收藏 / 历史与下一集。WebKit PoC 仍保持独立；不开展 Track A 整合或 CAPTCHA。
