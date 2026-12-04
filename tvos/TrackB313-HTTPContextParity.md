# B3.13 — HTTP Context Parity

日期：2026-12-04（Asia/Singapore）。基线/结束 HEAD：`039facc76d1b9338097f9a8a760018b5a041afa1`，分支 `feature/tvos-js-source-runtime`。该 Checkpoint 已包含 B3.11/B3.12。接续审查开始时，工作区已有本报告及下列 6 个 B3.13 tracked 修改，index 为空；这些现有成果被保留，没有覆盖重做、切换分支、Commit 或 Push。

**本轮修复了受控 HTTP 上下文问题，接续复核最终 63 项合成/回归测试通过，两种 SDK arm64 编译通过；没有执行真实 AGE POST，也没有证明 AGE 能解析或播放。** 原版当前 AGE 成功媒体、实际 Hook、实际请求头仍为 UNKNOWN。原有 62 项结果及日志保留，复核结果单独存于 `.validation/b3-13/review/`。

## 1. 原版请求调用链与证据边界

原版 Repository `/Users/azhu/Developer/Kazumi`，HEAD `66caffa212ef152f6420c869bca9aaefc17c3b3c`，全程只读且保持干净。

```text
VideoPageController 集数入口
  → WebViewVideoSourceService.resolve
  → VideoWebviewAppleImpl.loadUrl(Common 分支)
  → Headless WebView 加载集数页/iframe
  → AGE A05 配置，A13 jQuery，A14/A15 网站协议
  → jQuery Ajax / binary XMLHttpRequest POST
  → 网站解密、后续 iframe/网页播放器/媒体请求
  → Common 的 Response.text / XHR / DOM 观察
  → VideoBridgeDebug → VideoSource → 播放器
```

App 调用依据：[video_controller.dart](</Users/azhu/Developer/Kazumi/lib/pages/video/video_controller.dart:589>) L589–650；[webview_video_source_service.dart](</Users/azhu/Developer/Kazumi/lib/services/video_source/webview_video_source_service.dart:64>) L64–105；[video_webview_apple_impl.dart](</Users/azhu/Developer/Kazumi/lib/webview/video/impl/video_webview_apple_impl.dart:127>) L127–141、185–317。

关键区别：AGE protobuf/AES 协议在网站脚本，不在原版 Dart 的专用 AGE HTTP Resolver。App 创建浏览器并注入媒体观察 Hook，**没有在 Common Hook 中重写全部 Header、Cookie 或 Redirect**。WebView 的 UA、cacheEnabled=false 是 App 明确设置；其他隐式网络行为依赖 WebKit/插件。[Apple impl](</Users/azhu/Developer/Kazumi/lib/webview/video/impl/video_webview_apple_impl.dart:37>) L37–41、230–254。

网站依据为 B3.9 已有快照：

- [A15 原始单行脚本](.validation/b3-9/A15.js:1) 的 ajax_api；[静态可读派生](.validation/b3-9/A15-static-readable.txt:1943) L1943–1974：POST、15 秒 timeout、arraybuffer、processData=false、protobuf bytes 及六个显式 Header。派生定位不是本轮执行 trace。
- [A13](.validation/b3-9/A13.js:4) L4，零基字符列 82059：jQuery 同源 Ajax 在未显式设置时添加 X-Requested-With=XMLHttpRequest。**这不是所有 fetch/XHR 的浏览器默认头。**
- [A05 inline setter](.validation/b3-9/A05-inline-05.js:2) L2–7：向 head 插入 no-referrer meta。本轮只读取/校验其文本，不执行脚本。

原版独立的 [PluginCookieManager](</Users/azhu/Developer/Kazumi/lib/services/plugin/plugin_cookie_manager.dart:23>) L23–69 把验证 WebView 的 document.cookie 转为规则用 CookieJar，并保存 UA；其导入将 domain 设为 page host、path 设为 `/`。它不是 WebKit 的完整 HTTP Cookie Store，不能拿这条 Dart 导入链证明 HttpOnly/SameSite 都能完整往返。

## 2. tvOS 调用链与已确认差异

```text
TVSourceResolver → TVMediaPageClient / static resolver
  → 当前 iframe page 的 TVAGEAdapter
  → reviewed HTTP policy + 原有 JSC 协议 glue
  → BrowserBootstrap 传递 fetch/XHR options
  → TVJavaScriptRuntime.request 构造 document HTTP context
  → TVJavaScriptNetworkBridge / URLSession
  → 每个 redirect 重新判断 credentials、Cookie、method/body、referrer
  → final URL/status/headers/body/redirected 回到 JS
  → 原有解密契约 → TVPlaybackRequest → MPVKit
```

原有问题：

1. Native 在初始 URL 把 include/same-origin/omit 压成 Bool，后续重定向沿用这个 Bool。初始同源不应授权后续不同 origin 的 Cookie 发送/接收。
2. JS options 的 redirect/referrer/referrerPolicy 没有传入 Native；同源 Referer 被固定覆盖为原始页面 URL，包含 fragment 的情况也未处理。
3. Redirect delegate 信任 URLSession/URLProtocol 提供的 proposed request；自有测试协议可保留旧 POST，不能据此稳定验证 301/302/303 和 307/308。response.redirected 元数据也未回传。
4. AGE 的 app-authored fetch 没有模拟其网站 jQuery 同源 Ajax Header；已审查的 no-referrer setter 没有对应 Native policy。
5. 接续复核发现：虽然 Redirect 分支会保存缩减后的 referrer，但第一次请求前没有保存它。首次跨源请求或显式 origin/no-referrer 策略已减少的信息，可能在下一跳返回原 origin 或收到 unsafe-url 策略时重新暴露。

CookieJar 原本使用 `storage.cookies(for: targetURL)` 并检查 expiry，**不是把 storage.cookies 全部塞入每个请求**。本轮没有发现需修改其 Domain/Path/Secure 筛选实现的证据。

## 3. Header 来源与本轮处理

| Header | 原版建立位置/时机 | tvOS 最终处理 |
|---|---|---|
| User-Agent | WebView 初始化的 getRandomUA；浏览器用于页面/iframe/XHR | 继续使用固定 environment.userAgent；B3.12 Identity 与该值一致，相关测试不改 |
| Accept | A15 Ajax headers 显式 application/x-protobuf | 原有值原样传递，合成服务端断言 |
| Content-Type | A15 同上，binary POST | 保持原值；POST 转 GET 后移除 body 相关头 |
| Origin | 未在 A15 手工设置；取决于浏览器 request mode/tainting 等 | **没有猜测/自动补造**。具体 AGE wire 值 UNKNOWN，仍非完整浏览器 Origin/forbidden-header 语义 |
| Referer | WebKit 应用 document/referrer policy；A05 setter 表达 no-referrer 意图 | 支持显式 referrer/referrerPolicy；已审查 setter 精确 hash 命中才使用 no-referrer preset |
| X-Requested-With | A13 jQuery 同源 Ajax transport 自动添加 | 仅 AGE 私有 network policy 开启；仅同源、未显式提供时补 `XMLHttpRequest`；普通 fetch/XHR 不自动加 |
| Video-Parse-Time | A15 从页面 Time 原值放入 headers | 原有协议值及设置时机不变 |
| Video-Parse-Version | 页面 Version | 同上 |
| Video-Parse-Sign | A15 的 hxm 签章结果 | 算法与实参顺序不变；HTTP 合成测试只用 fixture 值 |
| Video-Parse-Ticket | 页面 Ticket，A15 有空值 fallback | 本轮不改 Ticket 解析/缺省逻辑；不输出真实值 |

网站配置的 `Ref`（加密 JSON 字段）与 HTTP Referer 不同；本轮没有修改加密 JSON 的 referer 字段。

浏览器标准用于核对通用规则，不能替代原版当次 wire trace：POST 的 301/302 与非 GET/HEAD 的 303 转为 GET，credentials 的判断还关联 response tainting。[Fetch Standard](https://fetch.spec.whatwg.org/#http-redirect-fetch)、[HTTP-network-or-cache fetch](https://fetch.spec.whatwg.org/#http-network-or-cache-fetch)。

默认 referrer policy 使用 strict-origin-when-cross-origin：同源保留去除 fragment/凭证的 URL，跨源减少为 origin，HTTPS→HTTP 不发送；也支持显式 no-referrer 等策略。[W3C Referrer Policy](https://w3c.github.io/webappsec-referrer-policy/#referrer-policy-strict-origin-when-cross-origin)。

## 4. 实际修改

| 文件 | 修改目的 |
|---|---|
| [TVJavaScriptNetworkBridge.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptNetworkBridge.swift:30) | 小型 HTTPContext；保留 credentials/redirect/referrer policy；逐跳 Cookie/敏感 Header/Method/Body 处理；redirected 元数据 |
| [TVJavaScriptRuntime.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptRuntime.swift:187) | 将 JS options 解析成 Native context，固定 initiating origin，拒绝跨 origin referrer 冒充；传回 redirected |
| [TVBrowserBootstrap.swift](KazumiTVMPVProbe/Application/JavaScript/TVBrowserBootstrap.swift:86) | 传递被丢弃的 redirect/referrer/referrerPolicy；credentials 不再用 truthy fallback 掩盖非法值 |
| [TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift:9) | 只新增 Swift HTTP policy 配置；B3.11/B3.12 的完整协议 JS 字符串原样保留 |
| [TVJavaScriptNetworkTests.swift](KazumiTVSourceTests/TVJavaScriptNetworkTests.swift:128) | 新增 9 个针对 HTTP context 的测试方法，含接续复核的首次 referrer 缩减用例 |
| [TVCommonParserTests.swift](KazumiTVSourceTests/TVCommonParserTests.swift:118) | 一条跨域 Cookie handoff fixture 显式 credentials:include，原因见第 6 节 |
| `TrackB313-HTTPContextParity.md` | 本报告 |

额外修改 Runtime/Bootstrap 的原因：不把请求选项送到 Native，单改 NetworkBridge 无法恢复已经丢失的三态 credentials 或 referrer/redirect 设置。Adapter 只负责 HTTP profile 绑定，不改解密/Identity/签章逻辑。

`TVMediaPageClient`、`TVSourceResolver`、`TVCookieJar` 均已检查，**没有修改**。静态 GET 页面导航仍走原有 client，JS/RPC 才使用新的 HTTPContext，避免把浏览器子资源 credentials 规则误套到所有 Native 页面导航。

### AGE no-referrer preset 的边界

只在 HTML inline script（去掉首尾空白）的 SHA-256 精确等于 `0b6a1e58f89b56ac3d49aeca85265a6ac56ad3605523408d14b833f04126f908` 时采用已审查 setter 的 no-referrer 意图。不同脚本/内容不会启用该 preset；没有执行任意 inline JS、扩展远端 script 白名单或改变原 A14 pin。

这是有范围的 reviewed-page HTTP 映射，**不是 DOM 执行或浏览器事件时序模拟**。原版当次 AJAX 是否恰在该 meta 生效后发出仍为 UNKNOWN；不宣称已证明原版实际 Referer 为空。未知页面使用默认 policy，动态 meta、iframe policy 继承及响应页 Referrer-Policy 尚未自动完整还原。

### 接续复核：首次 referrer 缩减状态

原版 Common Hook 没有改写请求 referrer，而是让 WebKit 处理。按 [Fetch main fetch 的 referrer 计算步骤](https://fetch.spec.whatwg.org/#main-fetch)，请求在首次发送前就保存计算结果；HTTP redirect 再以该请求状态继续，不能从旧 document URL 恢复已删除的信息。

新增 `testInitialReferrerReductionCannotBeUndoneByRedirect`，使用跨源初始请求、显式 origin、显式 no-referrer 三种合成情况；后续跳转回原 origin，并用较弱的 unsafe-url 策略确认不会恢复完整路径/query。修改前一项测试出现 **3 个可复现断言失败**，记录于 `.validation/b3-13/referrer-review-before-fix.txt`。它们只包含 fixture URL。

修复仅在 Bridge 首次请求前把计算后的 referrer 写回 context；后续仍使用原有逐跳处理。最终完整回归通过。这个结果验证 HTTP 状态处理，不证明真实 AGE 页面当次的 Referer 值或 Code 6 原因。

## 5. Cookie / Redirect 能力与限制

| 项目 | 本轮结果/处理 | 证据边界 |
|---|---|---|
| Domain / Path | 继续按目标 URL 查 jar；其他 domain/public path 不带 private cookie | 既有与新增合成测试 PASS，不是全套 cookie conformance |
| Secure / Expiry | HTTP 不带 Secure；过期/Max-Age=0 不使用 | 合成测试 PASS |
| HttpOnly | 保留 native cookie 属性，HTTP 可用；JS 不暴露 Set-Cookie，document.cookie API 仍未实现 | 合成测试 PASS，不是完整 document.cookie 支持 |
| SameSite | SDK 解析保留 SameSite metadata | **PARTIAL**；没有 top-level site / PSL / navigation context，手工组装 Cookie 不主动执行浏览器 SameSite 政策。include 仍主要按目标域/路径/Secure/Expiry 筛选，不能把 metadata 保留说成 Strict/Lax/None 或第三方 Cookie enforcement |
| include | 允许对各目标 URL 筛选的 Cookie，并接收其 Set-Cookie | 合成测试 PASS；仍受 origin allowlist 和跨域 body 安全限制 |
| same-origin | 固定 document origin；跨域请求/重定向不带不收 Cookie，跨域后返回原 origin 也不重新开启 | 合成测试 PASS；不是完整 CORS/response tainting 引擎 |
| omit | 不带 Cookie，不接收 Set-Cookie | 合成测试 PASS |
| URLSession 自动状态 | JS Bridge 关闭自动 Cookie storage/handling 和 credential storage，使用显式 scoped jar | 避免绕过 credentials 判断；Native 页面 client 保持原样 |
| 301/302 + POST | GET，移除 Body 及 body headers | 合成 wire request PASS |
| 303 + POST | GET，移除 Body 及 body headers | 合成 wire request PASS；其他 method 不是本轮完整矩阵 |
| 同源 307/308 | 保留 POST 和原始 Body | 合成 wire request PASS |
| 跨域敏感 Header | 移除 Authorization、Token、Ticket、Sign 等非允许头；Cookie 重新计算 | 合成测试 PASS；不把旧 Cookie 原样复制到目标 |
| 跨域 307/308 POST Body | 保留现有拒绝重放策略 | 既有 cross-307 回归 PASS；与具备 CORS 的浏览器有意不同，不伪装兼容 |
| redirect:error | 拒绝继续跟随 | 合成测试 PASS；错误响应 Cookie/各种认证边界不是完整浏览器矩阵 |
| redirect:manual | 明确拒绝 | **UNSUPPORTED** opaque-redirect；不把普通 3xx Response 假装成浏览器 opaque response |
| Redirect Set-Cookie | 跟随前按 response 所属 origin/credentials 捕获，再按下一 URL 重新取 Cookie | 合成测试 PASS |
| Redirect Referrer-Policy | 识别 redirect response 的合法 policy，更新下一跳，不能恢复已删去的 referrer 信息 | no-referrer fixture PASS；不是所有浏览器策略组合全测 |
| 最终 URL | response.url / XHR responseURL 继续使用 URLSession 最终 URL；JS response.redirected 新增真实标记 | 合成测试 PASS |

网络安全边界继续保留：HTTP(S)、固定 origin allowlist、请求/响应大小、请求次数、重定向次数、取消和 timeout；没有机械地放行跨源凭证。

## 6. 测试、修正和最终结果

首轮 `controlled-tests.txt`：61 项，1 项失败。旧的 Common Parser handoff fixture 用默认 same-origin fetch 重定向 CDN，却期待保存 CDN Set-Cookie；该期待依赖旧的 Bool credentials bug。修复测试输入为显式 include，保留其 Cookie→PlaybackRequest handoff 断言，没有放宽新 credentials 实现。同时独立测试默认模式拒收跨域 Cookie，以及跨域往返后不重新开启 Cookie。

原有 `final-controlled-tests.txt`：62 tests，0 failures，TEST SUCCEEDED，保留为历史结果。接续复核的最终 `.validation/b3-13/review/controlled-tests.txt`：**63 tests，0 failures，TEST SUCCEEDED**。

| Suite | 数量 | 结果 |
|---|---:|---|
| TVJavaScriptNetworkTests | 17（原 8 + 新增 9） | PASS |
| TVJavaScriptRuntimeTests | 23，含全部 B3.11/B3.12 用例，文件未改 | PASS |
| TVCommonParserTests | 7 | PASS |
| TVSourceCompatibilityTests | 16 | PASS |

新增测试覆盖：credentials 三态及重定向；fetch/XHR withCredentials；跨源往返；五种状态码的 POST/Body；redirect:error/manual；referrer/redirect policy；首次缩减后的 referrer 不恢复；AGE reviewed profile 及全部显式协议 Header；HttpOnly/SameSite metadata、scope/expiry。

测试的 HTTP 地址都由 URLProtocol 拦截，Ticket/Sign 等仅为明确 synthetic 值。已有受控 pin 测试只执行 app-authored fixture；没有新的真实远端 JS/WASM 或 AGE POST。测试 host 自身有既有 Bangumi 首页 GET 日志，不把这称为全 App 网络隔离。

| 验收 | 结果 | 本地日志（相对 tvos/） |
|---|---|---|
| 最终受控 XCTest | **TEST SUCCEEDED，63/63** | `.validation/b3-13/review/controlled-tests.txt` |
| Simulator SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-13/review/simulator-build.txt` |
| Device SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-13/review/device-build.txt` |
| 文件保护 | PASS | `.validation/b3-13/review/protection-check.json` |
| 真正 AGE 媒体解析/播放 | **NOT TESTED** | 没有真实协议请求 |
| Apple TV 真机 | **NOT TESTED** | Device SDK 编译不等于真机验收 |

Xcode 27.2（27B52），tvOS 27.2 Simulator；最终复核结果包：`tvos/.validation/DerivedData-b3-4/Logs/Test/Test-KazumiTVSourceTests-2026.12.04_14-40-24-+0800.xcresult`。既有 Simulator Backlight XPC/SDK AppIntents metadata skipped 消息未导致最终失败。

实际命令：

```sh
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -skipPackageUpdates -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVJavaScriptNetworkTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptRuntimeTests \
  -only-testing:KazumiTVSourceTests/TVCommonParserTests \
  -only-testing:KazumiTVSourceTests/TVSourceCompatibilityTests \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES

xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -skipPackageUpdates -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Device 同一 build 命令，destination 改为 `generic/platform=tvOS`，derivedDataPath 改为 `tvos/.validation/DerivedData-b3-1-device`。没有 XcodeGen 或安装额外工具；签署只在该次命令停用，工程配置、Signing/Team/Bundle ID/依赖锁档不变。

## 7. 剩余限制及 AGE 阻塞点

Native 仍不是 WebKit：没有完整 CORS/preflight、forbidden-header guards、Origin tainting/header 生成、opaque responses、browser cache/mode/Request/streaming 全语义、Service Worker、浏览器认证/登录 UI、完整 Cookie SameSite/分区/第三方政策或 iframe browsing context。方法仍为既有 GET/POST/HEAD 子集，HTTP timeout 与网站 Ajax timeout 也不完全相同。

AGE 仍需另轮真实协议证据：实际 Origin/Referer/Cookie、Hash profile 是否命中真实页面、服务器 Code 6 及内层解密、最终 type/player 导航、媒体 URL 与 MPV 打开结果均未确认。协议 JS、WASM、AES/MD5/Key/IV/protobuf、UUID/UA Flags/签章不因这轮 Cookie/HTTP fixture 通过而成为新的真实 PASS。giriGiriLove/MXdm 也没有本轮远端播放重测。

保护结果：接续审查对 499 个既有 tracked/untracked/B3.9 本地资产建立 hash 基线；本次仅对现有 NetworkBridge、NetworkTests 及本报告作补充，其余现有文件内容不变。相对 Checkpoint 的完整 B3.13 成果仍限于上述 6 个 Swift 文件及本报告。Adapter 从 decryptionContract 开始的完整 JS 尾部及 Runtime 的 Go/codec 前缀与 HEAD 逐字相同，原有 B3.11/B3.12 XCTest 文件也与 HEAD 相同。45 个 AVKit 未追踪诊断文件、既有报告和 B3.9 资产完整保留；原版 Repository 仍干净。最终 `git diff --check` 通过、index 为空、HEAD 不变，没有 Commit/Push。本轮在此停止。
