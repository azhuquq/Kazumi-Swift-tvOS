# B3.14 — AGE Response Routing Parity

日期：2026-12-04（Asia/Singapore）。分支 `feature/tvos-js-source-runtime`；开始/结束 HEAD `69d8bbeb08b408d07fb52a93d66a4733910ed9aa`（B3.13 Checkpoint）。开始时 tracked/index 干净，48 个既有 untracked 文件保留。

**完成的是响应验证与后续导航的受控闭环，不是真实 AGE 成功解析或播放。** 本轮没有发送真实 AGE POST，没有下载或执行未审查的远端脚本/WASM；没有 Commit/Push。原版同集的成功媒体、实际命中 Hook、真实 Code 6/10 payload 继续为 UNKNOWN，留待 B3.15。

## 1. 固定研究版本与原版调用链

原版 `/Users/azhu/Developer/Kazumi` 保持只读、干净，HEAD `66caffa212ef152f6420c869bca9aaefc17c3b3c`。AGE 协议参考是 B3.9 已保存的网站资产，不是该 Dart Repository 内的 AGE 专用协议实现：

- [A15.js](.validation/b3-9/A15.js:1)：原始单行脚本；SHA-256 `b696bd2ee9bda2cee2977f0963f487aab6d7a520468c8691d875ece983d3b2d3`。
- [A15-static-readable.txt](.validation/b3-9/A15-static-readable.txt:1963)：既有静态替换/排版派生，以下 D15 行号引用它，不是运行 trace 或官方 source map。
- [A14-decoded.js](.validation/b3-9/A14-decoded.js:578)：已审查 Go/WASM/glue/protobuf 资产；SHA-256 `17e4607113d655a299df52fb8d4e3456dd466ccaf74fc32b98f30d43f97bb7a3`，与现有 Adapter pin 一致。

原版静态调用链：

```text
集数 URL → WebViewVideoSourceService → VideoWebviewAppleImpl Common
→ 页面/iframe 执行 A14/A15 → Ajax binary POST
→ arraybuffer 非空检查 → Uint8Array → ResponseData.decode
→ Code 7 提前终止 → Status == 1 才继续
→ Code 10 / 其他 Code 的 material 分支
→ 外层 AES_CBC_DE → hxm_aesdecrypt → JSON.parse(info)
→ Code 10 可选 hxm_decrypt(info.url) → decodeURIComponent
→ info.type / info.player 分流
→ iframe 或网页播放器/video → 后续媒体请求/DOM
→ Common Hook → VideoBridgeDebug → VideoSource → 播放器
```

App 层依据：[video_controller.dart](</Users/azhu/Developer/Kazumi/lib/pages/video/video_controller.dart:589>) L589–650；[webview_video_source_service.dart](</Users/azhu/Developer/Kazumi/lib/services/video_source/webview_video_source_service.dart:64>) L64–105；[video_webview_apple_impl.dart](</Users/azhu/Developer/Kazumi/lib/webview/video/impl/video_webview_apple_impl.dart:185>) L185–200,227–317。网站响应依据：D15 L1963–2038。

## 2. Protobuf、字段与缺省行为

原版和 tvOS 继续使用**同一个固定 A14 中的 ResponseData/Reader**，没有重写或复制一套生产 decoder。A15 success callback 检查 binary body 非空，再构造 Uint8Array（D15 L1965–1974）；tvOS 使用既有 Response.arrayBuffer/Native Base64 数据传输，再构造 Uint8Array。

| 字段 | 编号 / wire | 类型 | 原版定义 |
|---|---|---|---|
| Status | 1 / 0 | int32 varint | A14 L591–596 |
| Appkey | 2 / 2 | string | A14 L598–603 |
| Version | 3 / 2 | string | A14 L605–610 |
| Code | 4 / 0 | int32 varint | A14 L612–617 |
| Data | 5 / 2 | string，密文文本而非原始 bytes | A14 L619–624 |

A14 L582 从空对象开始；缺字段保持 undefined。L636–644 的 toObject 才补默认值，而 A15/tvOS 路径均不调用它。未知字段继续由原 Reader.skip 处理，未改其 varint/UTF/边界语义，也不把它宣称为完整 protobuf conformance 实现。

本轮 `AGEResponseRouting.decode` 只增加 decoder 边界与路由验证：

- 空 binary body：`responseEmpty`，不调用 decoder，恢复网站先拒空的顺序。
- decoder 异常或非 Object 返回：`protobufInvalid`，不输出异常内容。
- Code 7：在 Status 与 AES 前返回 `responseExpired`，不重试。
- Status 不为 1：`responseRejected`，不解密。
- Status 为 1 时要求 Code 为整数，Appkey/Version/Data 为 String；缺失或错误类型为 `responseInvalid`，不拿 undefined 猜 material。
- 不给缺失字段补空串/0。合法的空 String 字段保留字符串语义；Data 的后续解密仍由既有 codec/契约处理，不伪造成功。

此严格验证使缺字段错误比网站的后续散落异常更早可见；不是修改正常响应的 protobuf、AES 或 MD5 算法。Code 为 -1 的诊断表示无法取得有效整数 Code，不能当作服务端业务 Code。

## 3. Code 6 / 7 / 10 对照

| 分支 | 网站静态行为 | B3.14 实现 | 请求/导航结论 |
|---|---|---|---|
| Code 6 | 无专属 success/error 分支；非 10 路径用 Code+Appkey+Version，外层 AES→hxm_aesdecrypt→JSON→URI decode（D15 L1992–1996） | 继续走原计算与 B3.11 decryptPayload；String/空值/Promise/JSON 等分类保留 | 不因 Code=6 宣称成功；解出 info 后仍需 type/player 路由 |
| Code 7 | 在 Status 判断前 TheError 并 return（D15 L1975–1978），错误文案要求刷新 | 新增提前终止 `responseExpired`，Status 0/1 均覆盖 | 源码未在此自动刷新、发新请求或创建 iframe；Native 不补造这些操作 |
| Code 10 | 两个 meta id 参与 material；外层 AES→hxm_aesdecrypt→JSON；额外 hxm_decrypt(info.url)，falsy 立即终止，再 URI decode（D15 L1980–1990） | 原 material/AES/内层调用不变，恢复额外 URL 解密后的空值终止；URI 错误分类为 mediaURLDecodeFailed | Code 10 自身没有额外 HTTP 请求；是否加载 iframe/播放器由解出的 info 决定 |

Code 10 的 meta id 缺失语义仍有 B3.10 已记录的限制：Native 的空字符串 fallback 不等于 jQuery attr 缺项的全部行为。本轮没有改 Key/IV/material 计算来猜测解决它。真实 Code 10 是否出现、字段是否齐全仍 UNKNOWN。

Code 6 的 hxm_aesdecrypt 入口与实参保持原样：外层 clear 直接传入，未 trim、Hex/Base64/URL decode，不 await，不增添 round-trip。空字符串仍明确失败，不会变成空列表或 iframe 成功。

## 4. info.type / info.player 路由

依据 D15 L1998–2027，**先判断 type，再判断 player**：

| 条件 | 网站行为 | tvOS 结果 |
|---|---|---|
| `type == 'url'`，不论 player | 创建下一层 iframe，src=info.url | `.page`，继续有界 Native 页面解析，不能直接交 MPV |
| 非 url，player 为 dplayer 或 h5 | 加载 Artplayer/HLS 脚本，再把 URL 交网页播放器 | `.media`，保留原 URL/type/player；不加载网页 UI，由 MPV 作为唯一实际引擎 |
| 非 url，player 为 h5player 且 Iswap | 创建 video 并设置 src | `.media`，沿用 B3.12 实际 UA 的 Iswap |
| h5player 且非 Iswap | 落入失败分支 | `mediaRouteUnsupported` |
| ckplayer 且非 Iswap | 明确显示 PC 不支持 | `mediaRouteUnsupported` |
| ckplayer 且 Iswap，或其他未知 player | 源码仍落入通用失败分支 | `mediaRouteUnsupported`，不猜测移动端 ckplayer 可用 |

网站 VideoType（D15 L2088–2092）把 hls/m3u8 或含 `.m3u8` 的 URL 交给 HLS loader；之后 Hls.loadSource 或原生 video.src（L2096–2131）才可能产生媒体观察。tvOS 保留 type/player 为路由元数据，不用网页 player 名称切换 Native 播放引擎，也不凭 type='hls' 伪造已验证的 HLS body。

新增 `TVAGEAdapter.Resolution`，包含 URL、Destination(media/page)、type、player、Code。替代原先只返回 URL、丢失 type/player 的方式。URI decode 之后按实际 frame URL 解析相对地址，只接受 HTTP/HTTPS，blob/data 仍被拒绝。

## 5. Native 后续导航与媒体观察

`TVSourceResolver` 对 AGE typed result 单独处理，其他 provider 的原有逻辑保留：

1. `.page`：记录 parent，进入原有 6 层/visited/cancellation 管理，不 unwrap URL query 中的其他媒体链接。
2. 明确 page 的下一次 HTTP 读取停用“URL 后缀即媒体”的 heuristic；只有实际媒体 MIME 可以直接结束导航。这样 HTML iframe 即使路径叫 player.m3u8，也不会绕过页面解析。
3. 到达已审查的 page policy 时，复用 observePage→Native proof/Sink→consumeFirst；没有默认放行真实 AGE 的任意页面脚本。
4. `.media`：保留完整协议 URL，不能从其 query 再抽出另一个 URL。原 URL 自身有受支持媒体后缀时沿用既有直链能力；无后缀/仅 query 嵌套 URL 时，需要实际 HTTP 媒体 MIME，HTML 不交 MPV。
5. 创建 TVPlaybackRequest 仍保留 UA、Referer、目标域 Cookie、标题及集数；不把页面地址当播放成功。

直链后缀/协议意图、HTTP 媒体 MIME、HLS body Native proof 是不同证据强度。`.media` 不是 MPV 已打开或已播放的证明；MIME fixture 也不是有效 HLS 内容播放测试。

| 观察入口 | 原版 | 当前 tvOS / 本轮处理 |
|---|---|---|
| Response.text | HLS 前缀→this.url→VideoBridgeDebug（Apple impl L230–240） | 已有实现保留；Native register 的真实响应 proof/MIME/status 与 body 前缀验证不变 |
| XHR | load 中读 responseText，HLS→open URL（L243–254） | 已有 responseType guard、responseURL 与 Native proof 保留；binary protobuf 不当作 manifest |
| video/source | 初扫、video src/新增节点观察（L258–301） | 已有显式 DOM 更新通知与 Sink 保留；没有假 MutationObserver |
| iframe | 浏览器执行下一 frame，Hooks forMainFrameOnly=false（L303–317） | iframe 是导航，不是新增一种可直接播放的 Sink candidate；typed page/静态 iframe 与 reviewed policy 复用现有链 |
| 后续播放器请求 | 可能由 Artplayer/HLS.js 引发 | Native 协议媒体优先交 MPV；页面继续依赖动态浏览器时不假装已执行该网页播放器 |

因此没有改 TVCommonParserHooks、TVMediaObservation 或有限表达式 TVJavaScriptMediaExtractor：它们已有的能力正确且边界清晰，不为 routing 重复实现浏览器。

## 6. 修改文件

| 文件 | 修改 |
|---|---|
| [TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift:36) | typed Resolution、响应验证/Code 7、Code 10 空 URL guard、type/player 分流、相对 URL 基址与安全分类 |
| [TVSourceResolver.swift](KazumiTVMPVProbe/Application/TVSourceResolver.swift:73) | 消费 typed AGE route、保留媒体原 URL、page 有界导航、extensionless MIME 验证；小型 AGE provider closure 注入用于 Fixture，默认仍调用真实 Adapter |
| [TVMediaPageClient.swift](KazumiTVMPVProbe/Application/TVMediaPageClient.swift:57) | 新增默认 true 的 allowExtensionHeuristic 窄参数；明确 page/MIME 验证时才关闭，不改 HTTP 栈 |
| [TVJavaScriptRuntimeTests.swift](KazumiTVSourceTests/TVJavaScriptRuntimeTests.swift:418) | 增加 5 个响应测试方法；原有合成协议 fixture 用非空 body，支持 Code 10 material 断言 |
| [TVCommonParserTests.swift](KazumiTVSourceTests/TVCommonParserTests.swift:139) | 增加 2 个 Native 路由/iframe→HLS Sink 集成测试 |
| `TrackB314-ResponseRouting.md` | 本报告 |

额外 PageClient 参数的必要性是保护明确的 iframe 语义；否则仅改 Adapter 会继续在 HTTP 读取时被文件后缀误判。没有重写 SourceResolver 或页面执行 Runtime。

## 7. 实际测试结果

**70 tests，0 failures，0 skipped，TEST SUCCEEDED。**

| Suite | 数量 | 结果 |
|---|---:|---|
| TVJavaScriptRuntimeTests | 28（新增 5） | PASS，包含 B3.11/B3.12 全部回归 |
| TVJavaScriptNetworkTests | 17 | PASS，B3.13 HTTP Context 回归 |
| TVCommonParserTests | 9（新增 2） | PASS |
| TVSourceCompatibilityTests | 16 | PASS |

新增证据：

- `testAGEReviewedProtobufDecoderAndResponseValidation`：读取本地已审查 A14 快照，先验证完整 SHA-256 pin，仅执行其中 RequestData/Writer/ResponseData/Reader 定义片段，不执行 Go/WASM/bootstrap。验证真实 decoder 的五个字段、缺省不补值、空/畸形/wrong-wire 响应、缺字段与 RequestData 编码。**没有复制 decoder 到生产代码**。
- `testAGECode7StopsBeforeStatusAndDecryption`：Status 0/1 都提前终止；只有一次合成 RPC、没有 AES 解密或重试。
- `testAGECode6FailureAndMissingResponseFields`：空解密返回、Code/字段错误类型、缺字段与非成功 Status 分类。
- `testAGECode10ExtraURLDecryptionAndEmptyGuard`：meta material 沿用原式；额外 URL 解密/URI decode，空结果终止；只有一次合成请求。
- `testAGETypeAndPlayerRoutingPreservesPageSemantics`：8 组 type/player/Iswap 组合；相对 URL 保留 page origin，不从 iframe query 提取另一媒体。
- `testAGEPageRouteLoadsIframeBeforeConsumingHLSCandidate`：明确 iframe 使用带 m3u8 后缀/嵌套媒体 query 的 HTML URL；实际加载该页面，执行 hash-reviewed 的 app-authored fixture 脚本，再由 HLS 响应经 Native Sink/consumeFirst 返回，consumedCount=1。
- `testAGEExtensionlessMediaRouteKeepsURLAndRequiresMediaMIME`：保留原 URL，Referer/Cookie 正确，拒绝 HTML media target。

原有 DOM video/source、XHR HLS、Response.text、stale Session/Generation 及最终 request handoff 测试均再次通过。

protobuf 研究测试依赖本机忽略追踪的固定 A14 快照：缺快照的其他 checkout 会明确 XCTSkip，此次本机实际执行并 PASS，没有跳过。不能将将来的 SKIP 当作 decoder 已验证。其他新 routing/Native integration fixture 不依赖该快照。

Code 6/10 orchestration 的加密/网络边界仍为明确合成 mock（含空测试 WASM module），不是用猜测密钥制造真协议成功；Native iframe/Sink 测试注入 typed provider fixture，也不是实际 AGE 解密。没有执行真实 AGE POST、未审查远端脚本或真实 HLS 播放。

## 8. 命令与编译

Xcode 27.2（27B52），tvOS 27.2 Simulator。复用现有工程/套件缓存，无 XcodeGen、依赖更新或工具安装。

```sh
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -skipPackageUpdates -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVJavaScriptRuntimeTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptNetworkTests \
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

Device 同一 build 命令，destination 为 `generic/platform=tvOS`，derivedDataPath 为 `tvos/.validation/DerivedData-b3-1-device`。

| 验收 | 结果 | 日志（相对 tvos/，本地忽略追踪） |
|---|---|---|
| XCTest | TEST SUCCEEDED，70/70 | `.validation/b3-14/controlled-tests.txt` |
| Simulator SDK arm64 | BUILD SUCCEEDED | `.validation/b3-14/simulator-build.txt` |
| Device SDK arm64 | BUILD SUCCEEDED | `.validation/b3-14/device-build.txt` |
| 真实 AGE / MPV 播放 | NOT TESTED | 无真实 AGE 请求 |
| Apple TV 真机 | NOT TESTED | SDK 编译不是真机部署 |

结果包：`tvos/.validation/DerivedData-b3-4/Logs/Test/Test-KazumiTVSourceTests-2026.12.04_14-56-01-+0800.xcresult`。既有 Simulator Backlight XPC 与 AppIntents metadata skipped 信息不影响结果。

## 9. 保护核对与待 B3.15 的 UNKNOWN

499 个既有 tracked/untracked/B3.9 资产已建立 SHA-256 基线；只有本轮 5 个 Swift 文件变化，本报告为唯一新增非忽略文件。45 个 AVKit 未追踪诊断文件、3 个既有未追踪报告及原有研究资产均保留。

B3.11 decryptionContract、B3.12 requestIdentity、B3.13 httpPolicy 字符串/实现保持原样；WASM、protobuf 定义、AES/MD5/Key/IV、签章/请求构造未改。没有修改 TVJavaScriptRuntime、NetworkBridge、CookieJar、Browser Bootstrap、MPV/Metal/AVKit、iOS/Catalyst 或工程/依赖锁档。最终 git diff --check 通过，index 为空，HEAD 不变，原版 Repository 仍干净。

尚未解决：

1. 真实 Code 6 返回空字符串的原因、Code 10 实际 metadata、服务端字段与内层状态：UNKNOWN。
2. 真实 info.type/player/url 值、下一层 iframe 是否还需要动态浏览器 API、最终 Hook 与媒体 URL：UNKNOWN。
3. Native 没有默认 AGE reviewed page policy、自动 iframe browsing context、完整 MutationObserver/MSE/blob/WebKit 能力；不能把本地 reviewed fixture 当作网站播放器已经运行。
4. extensionless 媒体若缺乏可靠媒体 MIME，可能仍失败；有后缀直链的类型提示也不等于正文/HLS 或播放已验证。
5. B3.13 已记录的 Origin/CORS/SameSite/浏览器请求上下文限制没有在本轮扩展；giriGiriLove/MXdm 没有远端播放重测。

本轮只据固定源码补路由；不猜测服务器成功 payload、不扩大页面脚本授权、不启动 B3.15。本轮结束，等待下一轮指示。
