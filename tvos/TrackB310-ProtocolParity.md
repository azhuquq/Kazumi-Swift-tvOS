# B3.10 — AGE 1.6 Protocol Parity Audit

研究日期：2026-12-04（Asia/Singapore）。本轮仅静态阅读、文本分析和文件指纹核对；唯一新增文件为本报告。没有运行 App、JavaScript、WASM、测试或编译，没有网络请求、protobuf POST、依赖安装、密钥猜测、Git staging、Commit 或 Push。

## 1. 结论与证据边界

**现有 TVAGEAdapter 已具备实现这一版 AGE 协议的基础，但尚不能认定协议兼容，更不能认定 AGE 能播放。** 它复用网站固定版本的 A14（包含 Go glue、WASM 数据与 protobuf），并在 Swift 中实现解包、MD5、外层 AES 和 HTTP。不是重新写了一套 protobuf，也没有静态证据说明必须重写 WASM 执行器。[T1] L7,65–90；[A14] L491–633；[T2] L8–62。

**Code 6 内层解密返回空字符串的根因仍为 UNKNOWN。** 正常字段齐全时，网站与 Adapter 的 Code 6 解密调用顺序相同：`Code + Appkey + Version → MD5 → 外层 AES → hxm_aesdecrypt → JSON.parse`。已找到请求构造、HTTP 上下文、异常边界和响应分流的具体差异，但没有本轮真实响应或原版成功 trace，不能把任何一项直接写成 Code 6 的已证实原因。[D15] L1992–1996；[T1] L84–97。

工程上最关键的三组差异：

1. **请求输入与身份生成不是完整 parity**：Isios/Iswap 和请求 wap/ios 固定为 false/`'0'`，UUID variant 固定为 `a`；网站按实际 UA、随机位生成。当前两边默认 UA 列表都是桌面 UA，因此 flags 差异不必然影响当前请求；固定 `a` 也仍是合法 UUID variant，不能凭此断言服务器拒绝。[P2] L4–5；[D15] L1922–1962；[T1] L64,74–77；[UH] L68–78；[TH] L13–23。
2. **HTTP 浏览器上下文没有复现**：Adapter 的 fetch 没有 jQuery 同源 XHR 自动加入的 `X-Requested-With`；Native 对同源强制发送页面 Referer，未实现页面的 no-referrer 策略；Cookie 存储与浏览器环境语义也不同。是否影响该次成功协议，仍需脱敏请求对照，不能直接补造 Origin/Cookie 或认定缺某 Header 就是根因。[JQ] L4；[P5] L2–8；[T3] L202–214；[T4] L65–97。
3. **响应语义和失败可观测性不完整**：没有 Code 7 前置终止；Code 10 缺少原版的 URL 解密结果 falsy 检查；返回后丢失 type/player 分流信息；Go Promise rejection 被吞掉、错误只保留大阶段，难以区分空返回、类型错误与上下文失败。此组会导致错误分类和下一层导航失真，但 Code 7/10、player 分流都不能解释此前 Code 6 第一次内层解密为空。[D15] L1974–2038；[T1] L71–97；[T5] L67–81。

**下一轮先做的具体问题**：先补齐 `hxm_aesdecrypt(clear)` 的输入/返回契约及安全失败分类，移出真实解析链中的额外 round-trip 诊断调用，并传播 Go 初始化/调用失败；保留原始字段缺省语义。该修改直接针对当前失效边界，不猜密钥、不新增 Browser API、不改 WASM 算法。随后修复上述请求构造与响应分流差异，具体顺序见第 10 节。

### 1.1 本轮实际版本与工作区

| Repository | Branch / HEAD | 开始状态 | Remote |
|---|---|---|---|
| `/Users/azhu/Developer/Kazumi-Swift-tvOS` | `feature/tvos-js-source-runtime` / `4ef71a49dd49cd4df5bd2346df72ec2ba2e38003` | tracked diff、staged diff 均为空；48 个 untracked 文件 | `https://github.com/azhuquq/Kazumi-Swift-tvOS.git` |
| `/Users/azhu/Developer/Kazumi` | `main` / `66caffa212ef152f6420c869bca9aaefc17c3b3c` | 干净 | `https://github.com/Predidit/Kazumi` |

tvOS 的 48 个既有 untracked 文件包括 45 个 AVKit Results 诊断文件，以及 TrackB38.md、TrackB38-StaticAnalysis.md、TrackB39-AssetAudit.md。本轮没有改变它们。`4ef71a49…` 是当前实际 HEAD，不能把未提交的 B3.9 报告误称为独立的 B3.9 Git commit。本轮不查询远端是否更新。

### 1.2 “原版协议”的准确含义

原版 Dart App 的 Common Parser **不实现 AGE Ticket/Sign/AES/protobuf 协议**；它让 Headless WebView 执行网站，再观察媒体。这里比较的协议参考是 B3.9 保存的 **AGE 网站 A05/A13/A14/A15**；这些网站资产不是 Kazumi Git commit 内的 tracked 源码。原版 App 的调用机制和网站的协议代码必须分开。[U1] L449–473,589–650；[U2] L64–105；[U3] L127–141,227–317。

重要状态：原版同番剧、同线、同集成功播放、成功媒体 URL、实际命中 Hook，继续为 **UNKNOWN**；本轮没有用静态代码替代这些运行证据。B3.5 的 HTTP 200/Status 1/Code 6/内层空字符串只作为历史问题描述，**不是当前版本重测结果**。[B35] L9–21,103–105。

证据强度：**高**＝固定本地源码/字节直接支持；**中**＝静态控制流或有条件的语义推导；**不足**＝缺响应、WASM 内部源代码或成功执行 trace。下面的 MATCH 指列明范围内的实现一致，不表示 Runtime PASS。PARTIAL、DIFFERENT、MISSING、UNKNOWN 各自按其字面含义使用。

### 1.3 固定资产指纹

| 资产 | 大小 bytes | SHA-256 | 证据用途 |
|---|---:|---|---|
| A14-decoded.js | 829783 | `17e4607113d655a299df52fb8d4e3456dd466ccaf74fc32b98f30d43f97bb7a3` | 与 TVAGEAdapter.assetSHA256 相同；protobuf 与 Go glue 参考 |
| W01.wasm | 1455582 | `2792dfd59ba7d8261dbbaff636e3257115f0ce7d13c88651fd5664a4afcfeb37` | B3.9 已解包的静态模块；本轮只读取/核对 SHA |
| A15.js | 106430 | `b696bd2ee9bda2cee2977f0963f487aab6d7a520468c8691d875ece983d3b2d3` | 网站协议原始资产，只有第 1 行 |
| A15-static-readable.txt | 107419 | `2182f7df3522e59f3b61351d28d1e23c019e1d948937ecbaf7c3df0e5855b1a2` | B3.9 静态常量替换/排版派生，仅用于定位 |

下文 D15 行号指静态派生文件，原始对应均为 A15.js L1。原始 Unicode character offset：generateUuid 96791、AES_CBC_DE 97074、newmd5 97858、ajax_api 97975、playM3u8 104621。派生文件不是官方 source map，也没有在本轮执行。A14.js 的 HTTP Brotli wire body 与 decoded JS 是不同表示层；不能拿 wire hash 当脚本 pin，也不能把 HTTP Brotli 与 packed WASM 内层 gzip 混为一谈。[B39] L61–77。

## 2. 两条完整调用链

### 2.1 原版 Common Parser + AGE 网页（静态控制流）

```mermaid
flowchart TD
    A[集数 URL / normalizeEpisodeUrl] --> B[WebViewVideoSourceService.resolve]
    B --> C[VideoWebviewAppleImpl Common / Headless WebView]
    C --> D[页面及 iframe HTML: 配置与 UA flags]
    D --> E[A13 jQuery / CryptoJS]
    E --> F[A14 Go glue / packed WASM / protobuf]
    F --> G[A15 loadWasm / go.run / ajax_api]
    G --> H[UUID / Vurl 加密 / Params / Sign / protobuf POST]
    H --> I[ResponseData / Code 7 / Status / Code 10 分支]
    I --> J[MD5 / 外层 AES / hxm_aesdecrypt / JSON]
    J --> K[可选 hxm_decrypt / decodeURIComponent]
    K --> L{info.type 与 info.player}
    L --> M[type=url: 下一层 iframe]
    L --> N[网页播放器或 video.src]
    M --> O[后续页面执行与媒体观测]
    N --> O
    O --> P[Response.text / XHR HLS / DOM video-source]
    P --> Q[VideoBridgeDebug / notifyVideoSourceResolved]
    Q --> R[VideoSource / PlaybackInitParams / 播放核心]
```

集数入口 [U1] L449–473；service [U2] L64–105；Common handler [U3] L185–200；Hooks [U3] L227–317；配置/脚本顺序 [P1] L2–6、[P2] L3–25、A05.html L7–54；WASM/协议 [A14] L491–633、[D15] L32–55,1943–2027；播放交接 [U1] L605–650。

`info.url` 解码成功不等于上述最后的媒体观测已成功。原版可能继续 iframe，也可能把 URL 交网页播放器，再由 HLS 请求或 DOM 命中 Hook。哪条路径适用于当次 AGE 响应为 UNKNOWN，图不表示一次成功执行记录。

### 2.2 tvOS 当前链

```mermaid
flowchart TD
    A[TVSourceResolver / resolution session] --> B[TVStaticMediaResolver / 共享 Cookie Jar]
    B -->|静态未取得媒体| C[有界 HTML / iframe 导航]
    C --> D{有 reviewed page policy?}
    D -->|有| E[Common Hooks / Native Sink / consumeFirst]
    D -->|默认没有 AGE policy| F[TVAGEAdapter]
    F --> G[Swift 提取配置 / 固定 A14 hash]
    G --> H[JSC 新 VM / Swift 解 gzip / WebAssembly.Module + Instance]
    H --> I[同一 Go glue / hxm / 同一 protobuf]
    I --> J[URLSession fetch / 解码 ResponseData]
    J --> K[Swift MD5 + AES / WASM 内层解密 / JSON]
    K --> L[返回 HTTP URL: type 与 player 信息丢失]
    L --> M{directMedia URL 形态?}
    M -->|是| N[TVPlaybackRequest / MPVKit]
    M -->|否| C
    E --> N
```

依据：[T5] L14–92；[T1] L9–97；[T3] L60–114,173–175；[T6] L63–115。AGE Adapter 的异常会从 L67 向上传播，不会在同次调用自动切换成未审查的整页 JS。Common 分支与 Native Adapter 是替代路径，不是本次同时执行两遍协议。

## 3. WASM 初始化与状态 parity

| 检查项 | 状态 | 网站源码依据 | tvOS 源码依据 | 差异、影响及证据强度 |
|---|---|---|---|---|
| HTTP Brotli 与 WASM gzip 边界 | PARTIAL | A14-decoded L494–509；B39 的 A14 wire/decoded 指纹 | T1 L7,65；T3 L219–224；T2 L19–27 | HTTP 内容解码后 hash 相同才执行；Native 内层明确 gzip。平台 HTTP 解码的实际本轮行为未运行确认，不需要把 gzip 改为 Brotli。高（代码/指纹）、不足（运行） |
| packed alphabet 解码 | PARTIAL | A14 L495–503；D15 L1904–1919 | T2 L8–21 | 都用前 64 字符映射 6-bit 数据；网站跳过非法字符，Native 拒绝，Native 另检查 alphabet 唯一性/长度。合法固定 payload 路径相符，畸形输入不同；不能据此推断当前解包损坏。高 |
| gzip 解压 | MATCH | A14 L505–509；D15 L1919 | T2 L25–44 | 正常 gzip 内容目标相同；Swift 有 8 MiB 上限，不需模拟 DecompressionStream/Blob，也不需 Node。高（预期格式），非执行等价证明 |
| 内容完整性 | PARTIAL | A14 L513–515 FNV-1a；D15 fallback L1904–1919 未做同一检查 | T1 L7,40；T3 L220–224；T2 L21 | Native pin 整个解码后 JS SHA-256 并查 WASM header，未复现模块 FNV 检查。固定资产有强 pin，不能说完全无 integrity；也不能说模块校验完全相同。高 |
| instantiate 路径 | DIFFERENT | A14 L519–522 async WebAssembly.instantiate；D15 L32–55 fallback | T1 L67–71 | Native 同步 Module/Instance，传同一 go.importObject；没有网站 JS gunzip fallback。异常/调度不同，合法模块目标相同；不能仅由同步/异步差异断定 hxm 状态失效。高 |
| Go imports/glue | MATCH | A14 L118–465,491–492 | T1 L65,69–71；T3 L220–224 | 复用 pin 内的同一个 Go 类、imports、finalizeRef 替换，不是另一份 Swift Go 模拟器。相同 glue 不保证宿主对象/状态相同。高 |
| Go 启动、注册时序 | PARTIAL | D15 L34,41；A14 L413–444 | T1 L71–72 | 两边都不 await go.run 完成即继续；run 在首个 await 前调用 _start。不能把“不 await”单独判为 tvOS 独有 bug。Native 额外检查 3 个函数名，但吞掉 run rejection，未检查 Code 10 用的 hxm_decrypt。高 |
| hxm_* 注册/实际状态 | UNKNOWN | A14 L299–304 的 valueSet、L458–465 的 callback wrapper；W01 静态 exports | T1 L69–72,76–95 | W01 直接 exports 是 memory、内存分配函数、_start、resume、go_scheduler 等；hxm_* 是运行期 JS 可调用对象，不是直接 WASM exports。typeof function 不证明内部密钥/票据/全局状态正确。缺内部源码/运行证据，不足 |
| 同步调用契约 | MATCH | D15 L1951–1962,1984–1996；A14 L458–465 | T1 L76–95 | 两边都同步调用 hxm 并消费返回值，没有 await hxm。wrapper 返回 event.result；不能自行改成全套异步或加 sleep 假装修复。实际返回值类型为 UNKNOWN。高/不足 |
| 宿主与生命周期 | DIFFERENT | A14 L230–280,413–465；U3 L127–141,319 起 | T3 L67–69,94–99,117–133；T8 L16–19,47–48 | 原版浏览器 realm 与 Native 独立 JSC VM、有限 timer/UTF helper 不等价。Go ticks 用 Date.now−performance.now 的 origin 再加 now，不能仅因 Native now 是 uptime 就断言时钟错误。取消只能结束 Native 结果和排队清理，不能强制中断同步 JS/WASM。高；具体 hxm 依赖不足 |

**WASM 状态结论**：相同模块来源、glue 和启动结构已经存在；“真正复现网站所有 hxm 所需状态”仍是 UNKNOWN。没有证据支持重写 Go Runtime、解密算法或新增完整 Browser Environment。更合理的是保留模块，先建立启动/函数参数/返回值的明确契约和脱敏失败分类。

## 4. UUID、配置与请求构造

| 检查项 | 状态 | 网站依据 | tvOS 依据 | 具体差异与影响；证据 |
|---|---|---|---|---|
| 配置取得 | PARTIAL | P1 L2–6、P2 L3–8：浏览器执行 JS 赋值 | T1 L16–37 | Native 仅解析 var+引号字面量，单引号转义只支持有限集合，并要求 Ticket/Domain 等都存在。浏览器可接受表达式/省略 optional Ticket。当前静态配置可提取不等于任意版本可提取。高 |
| Host / Domain | MATCH | P1 L2：Host=document.domain | T1 L35,63 | snapshot 未见改写 document.domain，page.url.host 与 document.domain 的 hostname 语义相符，均不含端口；Domain 是另一个全局值。没有 Host 漏 8443 的已证实 bug。高（本 snapshot） |
| UUID 随机源与 variant | DIFFERENT | D15 L1922–1929：Math.random、x 随机，y=(r&3)|8 | T1 L74–75；T3 L169–172 | Native 系统随机字节、版本 4、variant 固定 a；网站 variant 8/9/a/b。都是 lowercase hex、相同连字符结构；Native 缩小 variant 分布但仍有效，协议是否检查分布 UNKNOWN。高 |
| Isios/Iswap 与 wap/ios | DIFFERENT | P2 L4–5 按 navigator UA 正则；D15 L1946–1951 转字符串 1/0 | T1 L38–39,64,76；T8 L47 | UA 可来自插件/已保存值，但 flags 恒 false，params 恒 0。移动 UA 会与 flags 不一致；默认桌面 UA 列表下恰好一致，不能直接归因历史 Code 6。高 |
| Vurl / hxm_encrypt | MATCH | D15 L1950–1952 | T1 L63,76 | 都将原 Vurl 字符串直接交同一 hxm_encrypt，结果置对象 url；没有先百分号解码、Base64 解码或 AES_CBC_DE。返回异常类型的运行语义待验证。高 |
| JSON 字段顺序/序列化 | MATCH | D15 L1950–1952 | T1 L37,76 | 内层均由 JS JSON.stringify 对象，顺序 url/wap/ios/host/referer/time，无 pretty-print。外层 Swift config 字典无序不改变显式内层对象构造顺序。值差异另列；不是整个 JSON 序列化不一致。高 |
| Time / Version / Ref | MATCH | P2 L3,6–8；D15 L1951–1962 | T1 L17–37,76–82 | 从页面字面量传递字符串，不重算时钟、不把版本转数字；Ref 是加密 JSON 内字段，不能与 HTTP Referer 混同。高（配置符合支持语法） |
| Params 大小写/类型 | PARTIAL | D15 L1952 直接 hxm_aesencrypt(...).toUpperCase() | T1 L76 | 正常字符串均 uppercase；Native 多了 String(...)，可把 null/undefined/Promise/对象掩成字符串，网站通常在 toUpperCase 阶段失败。应验证返回类型，不能默默接受错误数据。高 |
| Sign material | MATCH | D15 L1962：Host + 分隔符 + uuid + Time + Version + Params | T1 L77 | 正常字段均为字符串时 join(' | ') 与逐项 + 完全同序、同空格、同大写 Params；hxm_aesencrypt 后 uppercase。不存在静态证据支持更换拼接顺序、加 hash 或改大小写。高 |
| Sign 异常输入 | PARTIAL | 同上 | T1 L77 | Array.join 将 null/undefined 元素变空串，网站 + 可能得到字面 null/undefined；Native 再 String(...) 会遮盖异常返回。当前字段被要求为字符串，因此该差异主要是异常边界。高 |

## 5. protobuf wire parity

**MATCH：tvOS 没有独立的 RequestData/Writer/ResponseData 实现；执行的就是 pinned A14 中这些定义。** [D15] L1955–1957,1969–1974 对照 [T1] L65,78–84 和 [A14] L524–745。以下字段定义两边相同，证据强度高；实际服务器返回字段是否存在仍是 UNKNOWN。

| Message / 字段 | 编号 | Wire / Tag | 实际类型与编码 | 缺省/空值行为 | 原版 / tvOS 位置 | 状态 / 影响 |
|---|---:|---|---|---|---|---|
| RequestData.Params | 1 | 2 / 0x0A | JS string → 字节长度 varint → UTF 字节；通常 uppercase hex ASCII | null/undefined 或非 own property 省略；own 空串编码长度 0 | A14 L524–535,550–569；D15 L1952–1957 / T1 L76,78–82 | MATCH；不是 bytes 类型或 JSON body |
| ResponseData.Status | 1 | 0 / 0x08 | reader.int32()，varint | 缺字段无属性；显式 0 保留 | A14 L591–596 / T1 L84–85 | MATCH 编解码；后续判定另见下节 |
| ResponseData.Appkey | 2 | 2 / 0x12 | reader.string()，UTF 字节 | 缺字段 undefined；空串是空串 | A14 L598–603 / T1 L84,88 | MATCH；用于 material 的 JS 类型不能随意补默认值 |
| ResponseData.Version | 3 | 2 / 0x1A | reader.string() | 同上 | A14 L605–610 / T1 L84,88 | MATCH；不是 Time 或请求版本的自动 fallback |
| ResponseData.Code | 4 | 0 / 0x20 | reader.int32()，varint | 缺字段 undefined | A14 L612–617 / T1 L84,87–88 | MATCH；responseCode??0 只用于诊断变量，不给 message.Code 补值 |
| ResponseData.Data | 5 | 2 / 0x2A | reader.string()；外层密文的文本表示 | 缺字段 undefined；空串长度 0 | A14 L619–624 / T1 L84,89 | MATCH；不能把该字段当原始密文字节、HLS 或 JSON |

编码边界检查：

| 检查 | 状态 | 双方依据与差异/影响 | 证据 |
|---|---|---|---|
| Writer.finish / Body | MATCH | A14 L571–573、D15 L1957,1963；T1 L78–82、T8 L86–102、T3 L210：Uint8Array 经 Native Base64 传输再还原 Data，不把 Base64 文本作为 protobuf body | 高（代码），没有发包验证 |
| 大小端 | MATCH | A14 L542–548,655–675：varint 低 7-bit 组在前；无额外 fixed32/64 字段字节交换。Go 内存 DataView little-endian 与 AES/CryptoJS WordArray 是不同层，不能据此给 protobuf 或 AES 乱换端序 | 高 |
| 可选字段/默认值 | MATCH | A14 L582 创建空对象，L636–644 的 toObject 才有默认值；D15 L1974 与 T1 L84 都没调用 toObject。不能在 Native 提前补 Appkey/Version 空串并宣称原版语义 | 高 |
| 非 ASCII/畸形数据 | MATCH | A14 L557–569 的 Writer UTF helper 对 surrogate pair 不完整；Reader L679–719 的 UTF 校验也有限。这是双方共享的同一份实现；正常 Params ASCII 不触发，不是 tvOS 独有原因 | 高 |
| 未知字段/重复字段/越界 | MATCH | A14 L590–628,647–745；都按同一 switch 覆盖重复字段、skip 支持 wire 0/1/2/5；不能把它当完整通用 protobuf 库，异常 varint/skip 边界也共享 | 高 |

本轮未构造或发送任何真实 protobuf 请求；不能据字段 MATCH 宣称服务器必然接受请求值。

## 6. HTTP Headers、Cookie 与签名边界

| 项目 | 状态 | 原版/网站依据 | tvOS 依据 | 差异与影响；证据 |
|---|---|---|---|---|
| Content-Type | MATCH | D15 L1962 | T1 L81 | 都明确 application/x-protobuf；不是表单编码。高 |
| Accept | MATCH | D15 L1962 | T1 L81 | 同上 MIME；Native Headers facade 不改变值。高 |
| Video-Parse-Time | MATCH | D15 L1962 | T1 L81 | 页面 Time 原字符串；不自行取本机 now。高 |
| Video-Parse-Version | MATCH | D15 L1962 | T1 L82 | 页面 Version 原字符串。高 |
| Video-Parse-Sign | PARTIAL | D15 L1962 | T1 L77,82 | 正常签名调用链 MATCH；UUID/输入值及异常 String 转换的差异会影响最终签名。不能从算法名推出字节已经相同。高 |
| Video-Parse-Ticket | PARTIAL | D15 L1962：未定义/falsy 则空串 | T1 L17–21,63,82 | Native 要求页面有可解析 Ticket 字面量，随后原值传递；正常非空值相同，缺字段行为不同。不保存实际值。高 |
| Endpoint/method/timeout | PARTIAL | D15 L1959–1963：POST、15 秒、arraybuffer、processData=false | T1 L31–33,80–84；T4 L36,60–61 | Native 限 API 同源、HTTP 12 秒、整个 JS 30 秒；没有 jQuery。正常 POST URL 构造同序，但 origin/timeout 策略不同。高 |
| X-Requested-With | DIFFERENT | JQ L4 char offset 82059：同源且未设该头时自动加 XMLHttpRequest | T1 L80–82；T3 L202–207；T4 L72–75 | 当前 app-authored fetch 不加这个头。确切头集合有差异；服务端是否依赖它 UNKNOWN。高/不足 |
| Referer / referrer policy | DIFFERENT | P5 L2–8 插入 no-referrer meta；D15 L32–55 异步初始化后 AJAX | T3 L207 | Native 同源强制完整页面 Referer，忽略 meta。静态顺序无法证明网站当次 POST 的实际 Referer：需考虑异步时序/浏览器政策；不能把“网站一定不发 Referer”写成运行事实。高（机制差异）、不足（实际 Header） |
| Origin、浏览器隐式头 | UNKNOWN | D15 L1958–1963 依赖 jQuery/XHR 和浏览器 | T3 L202–211；T4 L72–80 | Native 未显式模拟浏览器 Origin/Sec-Fetch-*；本地没有当次 browser wire trace，不列出猜测的实际值，不建议补造整个浏览器头集 | 不足 |
| User-Agent 一致性 | PARTIAL | U3 L37 设置 WebView UA；UH L68–78 是桌面列表；P2 L4–5 | T5 L28–30,46–47；T1 L38–39；T3 L206 | tvOS 固定一次 UA 跨页面/RPC/媒体，优于每阶段随机；但 UA-derived flags 没跟进，插件保存的 UA 也不必等于原版 WebView UA | 高 |
| Cookie / Set-Cookie | PARTIAL | U3 的浏览器环境；D15 同源 XHR，网站值由浏览器管理 | T9 L8–25；T4 L58–59,76–82,126–137；T5 L31–32,87–92 | Native 共享 resolution jar、显式按目标 URL 取 Cookie，接收 Set-Cookie；不是 WK cookie store，不支持完整 SameSite/第三方/browser-JS cookie 语义。网站当次所需 Cookie UNKNOWN | 高/不足 |
| Redirect / 凭证保护 | DIFFERENT | D15 AJAX 由浏览器处理 | T4 L119–138；T1 L31–33 | Native allowlist、跨 origin 清掉非允许头、禁止重放敏感 POST；这是安全边界，不能为求 parity 取消。实际 AGE 是否跨域重定向 UNKNOWN | 高/不足 |

协议 JSON 的 `referer: Ref` 与 HTTP `Referer` 是两个独立输入；修其中一个不能认为另一个也已对齐。Header 名称大小写按 HTTP 语义不敏感，不应把 Native Headers 小写化当作签名 material 大小写变化。签名使用显式原字符串，不是对整个 Header map 序列化。[D15] L1951,1962；[T1] L76–82。

## 7. 加密和 Response 处理逐项对照

### 7.1 外层 AES 与编码

| 检查 | 状态 | 网站依据 | tvOS 依据 | 差异、影响；证据 |
|---|---|---|---|---|
| 非 Code 10 material | MATCH | D15 L1993：Code + Appkey + Version | T1 L88：String(Code)+Appkey+Version | Code 为整数且 Appkey/Version 为字符串时拼接相同，无额外 separator。高（条件成立时） |
| material 缺字段类型强制 | DIFFERENT | 同上；A14 L582,598–617 | T1 L84,88 | 例如缺 Appkey 时网站先做 number+undefined 得 NaN，再拼 Version；Native 先 String(Code) 会拼出 undefined。缺字段不能静默补空串；当前响应是否有此情况 UNKNOWN。高 |
| Code 10 material/meta | PARTIAL | D15 L1981–1983：两个 meta 的 jQuery attr('id') 相加、去首个 viewport 子串 | T1 L87–88；T8 L138；T10 L17–29 | 两 id 存在时顺序相同；Native 缺 meta/id 回空串，jQuery attr 缺项可能 undefined，表达式/错误不同；DOM snapshot 有深度/节点限制。与 Code 6 无关。高 |
| newmd5 | MATCH | D15 L1939–1942；JQ L10 CryptoJS MD5/Hex/Utf8 | T3 L174 | 正常有效 JS 字符串的 UTF-8 MD5、32 字符 lowercase hex。无证据需要 upper MD5、MD5 原始 16 bytes 或换字段顺序。高 |
| Key / IV | MATCH | D15 L1933–1935 | T2 L48,53–58 | MD5 文本前 16 字符为 key，后 16 为 IV；网站 Latin1.parse，Native UTF-8 bytes。MD5 hex 仅 ASCII，二者相同；**不是 Hex.parse(material)**，不是先把 MD5 hex 转成 16 bytes 再切半。高 |
| Hex / Base64 | PARTIAL | D15 L1932；JQ L10 Hex.parse、Base64.stringify | T2 L48–51 | 标准偶数合法 hex 解成同一密文字节；Native 不需要做一趟 Base64 往返。CryptoJS Hex.parse 较宽松，Native 非 hex/奇数长度拒绝；无证据当前 Data 非法。高 |
| AES-CBC / PKCS7 | MATCH | D15 L1934–1937 | T2 L55–61 | 正常 raw ciphertext、AES-128、CBC、PKCS7 有效 padding、UTF-8 明文路径相同。CommonCrypto 没设置 ECB，不能误判为默认 ECB。高（算法/正常输入） |
| 错误 padding | DIFFERENT | JQ L10 char offset 10257：Pkcs7.unpad 仅按末字节减 sigBytes | T2 L57–61 | CommonCrypto 严格校验；CryptoJS 不逐字节验证。正常明文相同，错误/畸形密文行为不同；不能通过放宽校验或猜 key 伪造明文。高 |
| OpenSSL formatter | DIFFERENT | JQ L10 offset 11094,11416；D15 L1932–1935 传 Base64 字符串 | T2 L49–58 | CryptoJS 默认 OpenSSL.parse 若检测 Salted__ 前缀会剥头/盐；Native 当作纯密文字节。传入 key 是 WordArray，不走 passphrase KDF；不要错误加 EVP_BytesToKey。当次 Data 是否带该格式 UNKNOWN。高/不足 |
| 解密后字符编码 | MATCH | D15 L1937：Utf8.stringify；JQ L10 offset 2662 | T2 L61 | 正常有效 UTF-8 同样返回字符串；无效字节两边均可失败，具体异常路径不同。不要把内层 clear 随意改成 Latin1 或再做 Hex/Base64 解码。高（正常输入） |
| hxm_aesdecrypt 实参 | MATCH | D15 L1984,1994 | T1 L89–90 | 均直接传外层 AES 返回的 clear 文本，没有 trim、upper/lower、decodeURIComponent 或 hex 解码夹在中间。算法内部/当前状态 UNKNOWN。高（调用链） |
| Promise / null / 空串 | PARTIAL | D15 L1952,1962,1984–1996 | T1 L76–97 | hxm 调用均无 await；网站 expects string，Native request 侧 String 转换会吞掉类型差异；response 侧直接 JSON.parse。空串会 JSON.parse 失败；JSON.parse(null) 后访问 info.url 也会失败；Promise 不会自动等到 JSON。没有证据 hxm 必须改异步 | 高（静态） |

### 7.2 Status、Code 和最终 URL

| 检查 | 状态 | 原版位置 | tvOS 位置 | 差异与影响；证据 |
|---|---|---|---|---|
| 空响应/HTTP error | PARTIAL | D15 L1965–1974,2036–2038 | T1 L83–85 | 网站先拒空 body 再 decode；Native 空 buffer 解成空对象后报 RPC status。Native 有显式 response.ok gate；两边错误分类不等价。高 |
| Code 7 | MISSING | D15 L1975–1978：Status 前直接 expired/return | T1 L84–90 | Native 无单独判断；Status=1、Code=7 也会继续 AES。确定会走错错误分支，但不是 Code 6 的内层空串原因。高 |
| Status | MATCH | D15 L1979 `==1` | T1 L85 `!==1` | 同一 decoder 的正常 Status 为 number，结果相同；不能夸大宽/严比较对正常 protobuf 整数的影响。高 |
| Code 10 额外 URL 解密 | PARTIAL | D15 L1985–1990 | T1 L72,95 | 均调用 hxm_decrypt 后 decodeURIComponent；Native 未验证函数存在/返回 falsy。可使错误延后为 invalid URL，不能用 Code 10 特殊链解释 Code 6。高 |
| 其他 Code 的 URL | MATCH | D15 L1993–1996 | T1 L95 | 包括 Code 6：不调用 hxm_decrypt，直接 decodeURIComponent(info.url)。不存在漏了对所有 Code 的第二次 URL 解密的证据。高 |
| type=url | PARTIAL | D15 L1998：下一层 iframe | T1 L96→L52–55；T5 L70–73 | JS 返回 type、Swift 丢失；非 direct URL 继续作为页面，覆盖一部分 iframe 情形；有媒体后缀/嵌套媒体 query 的 wrapper 会被 heuristic 提前当媒体，不能保留网站的明确类型语义。高 |
| info.player | MISSING | D15 L2000–2027：dplayer/h5/h5player/ckplayer 分流 | T1 L96；T5 L70–81 | Adapter 不返回 player。网页播放器 UI 不应移植，但 player/type 的媒体/页面语义必须保留以防误交接；缺它不会倒推导致上游 hxm 返回空。高 |
| 媒体 URL 验证 | DIFFERENT | D15 后续 Hls.loadSource/video.src；U3 L230–275 观测 | T1 L52；T5 L57,70–81；T7 L126–141；T11 L51–80 | Native 先验 HTTP(S)，后按扩展/嵌套 URL 或响应 MIME 分流；URL 扩展不是 HLS body 成功证明，extensionless 媒体需后续 MIME 请求。高 |
| 去重/过期 Session | DIFFERENT | U2 L74–118；U3 L192–198 首次事件 | T5 L14–23,50–52；T6 L40–68,85–115 | Native 有 Session/Generation/proof gate；Adapter evaluate 本身没传 observation，但返回时仍受 resolver cancellation/session guard。不能声称 Adapter 的 protobuf 已经过 Common Sink 媒体验证。高 |

要区分的四种值：

- **协议解出的 HTTP URL**：只是 `info.url` 的值，可能是媒体，也可能是下一层页面。
- **下一层 iframe URL**：网站 `info.type == 'url'` 明确按 HTML 页面处理，不应因 query 含 m3u8 就无条件当最终媒体。
- **video.src**：网页赋给 media element 的资源；可能为 HTTP 媒体或 blob，Native 不应接受 blob 作 MPV URL。
- **HLS manifest URL**：媒体请求/正文确认为 HLS 后的 HTTP URL；不是本次 protobuf POST URL，也不是其 Data 字段。[D15] L1998–2027,2096–2131；[U3] L230–275；[T6] L85–106。

## 8. Code 6 空字符串：原因候选与排除项

历史事实仅为 B3.5 报告中的 Status=1、Code=6、外层返回文本、内层返回空字符串。没有本轮成功响应对照，不把外层“没有抛错”当作密钥/明文必然正确，也不把 round-trip 成功当作能解服务器密文。[B35] L103–105。

| 假设/差异 | 分类 | 证据及可能影响 | 当前能否确定根因 |
|---|---|---|---|
| 请求身份/Headers/Cookie 与浏览器不同，服务器生成不同语义响应 | DIFFERENT | 第 4/6 节：UUID、flags、X-Requested-With、Referer 策略等是实际代码差异，但服务器如何绑定这些输入 UNKNOWN | 不能；差异高，因果不足 |
| Code/Appkey/Version 缺字段或类型造成 material 不同 | DIFFERENT | D15 L1993 vs T1 L88 的强制字符串化；A14 不填默认值 | 不能；缺该次字段存在性/类型的脱敏证据 |
| 外层 AES 的输入格式/formatter/校验差异 | PARTIAL | 第 7.1 节正常路径一致，Salted__、非法 hex/padding 是条件式差异；未取得该次格式分类 | 不能；不允许据此猜 key/换 IV |
| hxm 内部状态、版本、全局/宿主环境或初始化失败 | UNKNOWN | 同 pin、同 glue，但 typeof 不是 ready proof；T1 L71 吞 run rejection；WASM 内部算法源代码未提供 | 不能；需最小调用状态证据，而非直接重写 Runtime |
| hxm_aesdecrypt 入口选错，必须换函数 | UNKNOWN | D15 L1984,1994 明确用同名函数接外层 clear；没有支持换入口的源码证据 | 不应更换；当前调用本身 MATCH |
| Native 多调用 round-trip 改变状态 | DIFFERENT | 网站没有 T1 L92 的额外 encrypt/decrypt；函数是否纯函数 UNKNOWN | 不能解释在它之前的第一次空返回；可能影响后续诊断，不应混入正式路径 |
| round-trip 比较字符串转义错误 | MATCH | 对 T1 L92 作静态字面量解析：input 与 expected 均是同一固定 JSON 文本；Swift raw string 与 JS 转义层已分开核对 | 此疑点已排除；没有运行 round-trip |
| Code 10 meta/hxm_decrypt 缺失、Code 7 gate、info.player 丢失 | DIFFERENT | 这些是实际缺口，但分支或阶段不在 Code 6 首次 hxm_aesdecrypt 之前 | 不能作为这次空串根因 |
| 必须 Response.clone/MutationObserver/完整 WebKit 才能解协议 | UNKNOWN | Native 协议前缀用 protobuf arrayBuffer、固定 glue 和 crypto；D15 解出 info 后才进入网页 UI/下一层页面 | 无支持其为当前解密 blocker 的证据 |

也不能认定只要外层 clear 是 hex，内层就应先 decode hex；网站原样把该字符串传给 hxm。长度/字符集只能用于分类，不能证明内容和状态正确。[D15] L1993–1994；[T1] L89–92。

## 9. Native Runtime 整合与职责

| 模块/能力 | 状态 | 上游/网站依据 | 当前 tvOS 位置 | 建议与影响；证据 |
|---|---|---|---|---|
| Native 数据/HTTP/限额 | DIFFERENT | D15 的浏览器 Ajax、CryptoJS、loadWasm | T2、T4、T9、T11 | 保留 Swift 解包/MD5/AES/URLSession/Cookie scope/cancellation；它们无需浏览器 UI。仅对确认的格式与上下文差异补契约，不复制 jQuery。高 |
| hxm/Go/WASM | PARTIAL | A14、D15 协议调用 | T1 L65–95；T3 新 VM | 暂留 JSC 执行 pin 内网站函数与 Go glue；算法/密钥材料未充分公开，不能声称 Swift 已重现其内部。不要随意放行其他远端 JS。高/不足 |
| 外层 crypto 复用/重复 | DIFFERENT | JQ CryptoJS 外层、A14 hxm 内层 | T2 + T3 L173–175 + T1 L89–90 | Swift 外层替代 CryptoJS，并不是第二次对同一层解密。JSC 内 hxm 仍承担不同层，不能删其中一层“去重”。高 |
| JS 数据提取器 | PARTIAL | D15 实际 RPC/WASM 流 | T12 L7–36,44–67 | 有限数据表达式解释器不支持整套 AGE 协议，不能在 Adapter 失败后靠 regex 找到真实媒体；也不应扩成完整浏览器。高 |
| Common Media Sink | DIFFERENT | U3 Response/XHR/DOM Hook | T6 L72–115；T3 L8–10,79–86；T5 L59–67 | Sink 负责观测候选真实性/Session；当前 AGE Adapter 返回 URL，不经伪造 response/xhr/dom Candidate。以后可做 typed provider result，不能冒充已观察 HLS。高 |
| Common page policy | MISSING | 原版浏览器正常执行来源网页/iframe | T5 L9–10,59–67 | 正式默认 AGE 没有 reviewed policy。此为整页执行缺口，与“已有 Native 协议前缀却内层空串”的故障不是同一问题，不应混修。高 |
| 媒体交接 | PARTIAL | U1 L622–650、D15 L1998–2027 | T5 L70–92、T7 L132–141 | 保留 TVPlaybackRequest→MPVKit；增加明确 media/page 语义、URL/MIME 验证，Headers/Cookie 仅交真实媒体引擎。不得把 AVPlayer 变为 fallback。高 |

原版 Common Hook 主要在网站真正请求/消费媒体时发挥作用；RPC 是二进制 protobuf，不会因为 fetch 改成 XHR 或额外调用 Response.text 就自然变成 HLS。Native Adapter 若能可靠解出 direct media，完全可以跳过网页播放器 UI；若解出下一层页面，就应继续受审查的解析流程。此处不需要为了协议 parity 实现完整 DOM、MSE 或浏览器。

## 10. 最小修复方案（本轮没有实施）

| 优先级 | 下一轮具体改动 | 预计范围 | 完成证据/边界 |
|---|---|---|---|
| P0：定位实际失效边界 | 在 hxm 调用前后验证参数/返回类型、非空、字段存在性、状态；对 Go 初始化 rejection、outer-aes、wasm-aes、media-json 区分安全错误码；移出真实链的额外 round-trip | TVAGEAdapter.swift；必要时仅 TVJavaScriptRuntime.swift 的受限错误分类 | 不记录 clear/cipher/Appkey/Ticket/Sign/完整 URL；不改 crypto 算法；先用授权受控 fixture 验证错误分类，不以 fixture 宣称 AGE 成功 |
| P1：请求输入 parity | 使用同一最终 transport UA 推导 flags 并写入 globals/params；UUID 按原 variant 位规则；保留字段顺序、类型和大小写，拒绝错误 hxm 返回而非 String 掩盖 | TVAGEAdapter.swift | 桌面/移动 UA、UUID 版本/variant、固定字段的确定性构造测试；不保证因此修复 Code 6 |
| P1：显式响应状态与类型 | Code 7 前置终止，Code 10 falsy guard；typed provider result 保留 type/player；显式区分下一层 page 和已验证媒体，避免 query heuristic 越级 | TVAGEAdapter.swift、TVSourceResolver.swift，必要时小型 provider result 类型 | 受控 Code 7/6/10、media/page fixture；不新增网页 UI、不改 MPV/AVKit |
| P2：HTTP 上下文最小对齐 | 对照公开源码的 X-Requested-With/Referrer policy、现有 Cookie scope；只在有证据时配置 provider 级语义，不全局伪造浏览器头 | TVAGEAdapter.swift、TVJavaScriptNetworkBridge/Runtime 的窄接口 | 受控请求捕捉验证；真实 AGE 请求需另轮授权，保留跨 origin 凭证保护/限额 |
| P2：数据格式精确核对 | 固定 pin/模块校验、合法 raw AES 与 OpenSSL formatter 分支明确化；仅在证据证明某格式出现后实现相应支持 | TVJavaScriptDataCodec.swift、相关既有 XCTest | 比较公开/合成向量，不猜密钥、不开暴力尝试，不降低 padding/URL 校验 |

不建议同时改 flags、Referer、AES、WASM 然后只看最终成功/失败；应分别给可重现的输入契约证据，以便确认首个差异，避免把历史 Code 6 原因继续隐藏在大 catch 中。

明确回答：

- **TVAGEAdapter 是否有基础？有。** 同一 A14/Go/WASM/protobuf、外层标准 crypto、Network/Cookie/Session 均已接好；成功协议状态尚未证明。
- **最关键三个差异？** 请求身份/flags 构造、HTTP 浏览器上下文、响应与错误分流，详见第 1/4/6/7 节。它们是实现差异，不是三项已证实的 Code 6 根因。
- **是否需要修改现有 WASM Runtime？** 目前没有重写或修改模块算法的证据。先完善调用契约、初始化错误可见性及 pin/输出校验；实际内部状态是否一致 UNKNOWN。
- **是否需要新增 JavaScript API？** 已审查的协议前缀没有新增 Browser API 的已证实必要性。使用现有 JSC/WASM、Promise、有限 DOM meta 与 Native codec 足够表达该调用链；内部 hxm 是否读取未实现宿主属性、下一层 iframe 需要哪些 API 仍 UNKNOWN。
- **下一轮先修哪个具体问题？** `TVAGEAdapter.swift` L71,89–97 的解密失败边界与错误分类/诊断隔离；再修 flags/UUID、响应类型和请求上下文。不是先替换 hxm_aesdecrypt、猜 AES key 或重建浏览器。

## 11. 尚未确认的事项

1. 同一 AGE 1.6、番剧、线路、集数在原版当前是否成功，最终 info.type/info.player、媒体 URL 和 Hook 类型是什么：UNKNOWN。
2. Code 6 当次 Response 字段存在性/类型、Data 是否 raw hex 或 OpenSSL 格式、outer clear 的正确语义、hxm 内部返回空的判定分支：UNKNOWN。不得从历史长度/round-trip 推导密钥正确。
3. W01 内部 hxm 算法、状态绑定/纯函数性质、对 navigator/location/document/timing 的具体读取：缺源级证据。相同字节不等于相同宿主状态。
4. 网站实际 POST 的完整 Header 集及 no-referrer 生效时序、必要 Cookie、服务器是否校验 UUID/flags/X-Requested-With：UNKNOWN；本轮未发请求，不补写假定值。
5. 当前 SDK/Simulator/真机执行该 pin 的行为及内存/长期生命周期：本轮没有编译或运行，不重新授予 Runtime PASS。

## 12. 本轮检查及保护结果

已执行的命令类别：两边 `git status --short --branch` / `git rev-parse HEAD` / `git remote -v`；tvOS `git diff --stat` / `git diff --cached --stat` / `git diff --check`；`rg --files`、`rg -n`、`nl -ba`、`sed` 的有界源码读取；Python 的静态字符串定位、字面量转义分析、SHA-256 文件核对。没有调用 JavaScript/WASM 引擎，也没有通过 Python 执行网站脚本。

保护基线：研究开始记录 453 个既有 tracked/untracked 文件及 42 个 B3.9 本地资产的 SHA-256；结束核对所有基线文件不变。45 个 AVKit Results 诊断文件完整保留。最终 tracked diff、staged diff 为空；本轮唯一新增 untracked 为本报告，其余 48 个 untracked 原样保留。原版 Repository 保持干净、HEAD 不变。最终 `git diff --check` 通过；没有 stage/Commit/Push。

## 源码索引

下列链接均指本机实际文件。私人资产只链接本地快照，不在报告中复制配置值、Cookie、Ticket、签名或完整签名 URL。

- [U1] `VideoPageController`：集数入口、resolve、播放器交接，L449–473,589–650。
- [U2] `WebViewVideoSourceService.resolve`：Headless WebView service、事件与 VideoSource，L64–118。
- [U3] `VideoWebviewAppleImpl`：UA、Common 注入/Native handler，L37,127–141,185–317。
- [UH] 原版默认 UA 列表，L68–78。
- [P1]/[P2]/[P5] A05 的既有 inline 派生快照；配置、UA flags、referrer meta。
- [A14] `__wb/loadWasm`、Go runtime、RequestData/Writer/ResponseData/Reader；避开 L490 巨型 packed literal。
- [D15] 网站协议的静态可读派生；[A15] 为原始单行文件，函数 offset 见第 1.3 节。
- [JQ] A13.js：jQuery L4（X-Requested-With column 82059，零基）；CryptoJS L10（Hex 2063、Utf8 2662、Pkcs7.unpad 10257、OpenSSL formatter 11094、SerializableCipher 11416，零基字符列）。
- [T1] Adapter；[T2] Native codec；[T3] JSC context/bridge；[T4] Network；[T5] Resolver；[T6] Media Sink；[T7] Static Resolver；[T8] Browser bootstrap；[T9] Cookie Jar；[T10] DOM snapshot；[T11] Page HTTP client；[T12] JS data extractor。

[U1]: /Users/azhu/Developer/Kazumi/lib/pages/video/video_controller.dart:589
[U2]: /Users/azhu/Developer/Kazumi/lib/services/video_source/webview_video_source_service.dart:64
[U3]: /Users/azhu/Developer/Kazumi/lib/webview/video/impl/video_webview_apple_impl.dart:127
[UH]: /Users/azhu/Developer/Kazumi/lib/utils/constants.dart:68
[TH]: /Users/azhu/Developer/Kazumi-Swift-tvOS/ios/Runner/NativeApp/Features/Plugins/Network/HTTPHeaders.swift:13
[P1]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A05-inline-01.js:2
[P2]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A05-inline-02.js:3
[P5]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A05-inline-05.js:2
[A14]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A14-decoded.js:491
[A15]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A15.js:1
[D15]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A15-static-readable.txt:1943
[JQ]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/.validation/b3-9/A13.js:10
[T1]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift:9
[T2]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptDataCodec.swift:8
[T3]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptRuntime.swift:60
[T4]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptNetworkBridge.swift:65
[T5]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/TVSourceResolver.swift:14
[T6]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVMediaObservation.swift:85
[T7]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/TVStaticMediaResolver.swift:126
[T8]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVBrowserBootstrap.swift:12
[T9]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVCookieJar.swift:8
[T10]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVBrowserEnvironment.swift:14
[T11]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/TVMediaPageClient.swift:51
[T12]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptMediaExtractor.swift:7
[B35]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/TrackB35.md:103
[B39]: /Users/azhu/Developer/Kazumi-Swift-tvOS/tvos/TrackB39-AssetAudit.md:61
