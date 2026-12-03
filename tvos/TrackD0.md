# Track D0 — AVKit Shell

驗證日期：2026-12-03。以下保留 Phase A 歷史記錄；本輪新增的 **Phase B0：MPV Overlay** 結果見文末。B1 雙向控制同步未開始。

## Phase A 歷史記錄

## 結論與驗收狀態

**獨立實驗已建立、編譯、安裝並實際操作；追加驗證已證明原生連續快轉預覽可提交至 Shadow AVPlayer。精準指定時間與實體觸控拖動仍未驗證。**

已證明：Bundle 內 12,299 bytes 的原創黑色 MP4，可以用 `AVMutableComposition` 建成精確的 1420 秒時間軸，交由未繼承的 `AVPlayerViewController` 顯示原生控制列、時間軸及倍速選單。實際選擇 1.5×、2× 均有 AVPlayer 狀態與計時日誌佐證。沒有真實遠端媒體、MPV 或規則解析依賴。

追加驗證取得 `NATIVE_SEEK from=28.150 to=166.452`，緊接著 Shadow 時鐘為 `166.452` 並從該位置繼續播放，解決了「是否只改變預覽」的疑問。未能精準停在預設的 05:00；不能把此次遙控器方向鍵連續預覽提交，當作實體觸控拖動已驗收。Simulator 專用 Play/Pause 按鈕標記為 **Simulator 操作限制，不阻塞實驗**；Select 暫停／恢復已有成功證據。沒有證據判定 AVKit 本身不支援這些功能。

## 工作區保護與檔案

開始時分支為 `feature/tvos-phase0-mpv-validation`，`git status --short --branch` 沒有變更；`git diff`、`git diff --stat` 與未跟蹤檔案列表皆空。既有 `docs/`、`experiments/WebKitRuntimePoC/`、`tvos/` 已被 Git 追蹤，沒有刪除或覆蓋。

本輪新增：

- `experiments/AVKitShellProbe/project.yml`：獨立工程、Target、Scheme。
- `experiments/AVKitShellProbe/Sources/main.m`：UIKit launcher、Scene lifecycle、Composition、Shadow AVPlayer、原生 AVKit UI、觀察與清理。
- `experiments/AVKitShellProbe/Media/black.mp4`：原創 H.264，128×72、30 FPS、10 秒、無音軌。
- `experiments/AVKitShellProbe/Tools/GenerateBlack.swift`：使用 Apple AVFoundation 生成上述影片，不下載、不安裝工具。
- `experiments/AVKitShellProbe/.gitignore`：只忽略自己的生成工程與 `.validation/`。
- `experiments/AVKitShellProbe/README.md`：重現命令與待補手動驗收。
- `experiments/AVKitShellProbe/Results/`：原始截圖、編譯與執行日誌、SDK 與 Bundle 證據。
- 本文件 `tvos/TrackD0.md`。

沒有修改 `ios/`、`tvos/project.yml`、既有 MPV Probe、MPVEngine、PlayerSurfaceModel、PlayerController、PiP controller 或正式 PlayerScreen。未修改既有 Bundle ID、Signing、Team、Entitlements、套件；未建立 Commit 或 Push。

## 工程與架構

```text
experiments/AVKitShellProbe/
  project.yml
  Sources/main.m
  Media/black.mp4
  Tools/GenerateBlack.swift
  Results/
  .validation/                 # 生成 Info.plist、DerivedData；忽略
  KazumiAVKitShellProbe.xcodeproj/  # 生成；忽略
```

獨立 XcodeGen 工程／Scheme：`KazumiAVKitShellProbe`，部署版本 tvOS 27.2，新的實驗 Bundle ID `dev.azhu.kazumi.tv.avkitshellprobe`。沒有 Swift Package Dependencies。Media 以 folder resource 複製，透過 `Bundle/Media/black.mp4` 取得，避免使用特殊的頂層 `Resources` 目錄。

流程：`ShellSceneDelegate → ShellLauncher → Bundle AVURLAsset → AVMutableComposition → AVPlayerItem → Shadow AVPlayer → AVPlayerViewController`。

同一個 10 秒 video track 連接 142 次。每次插入長度以剩餘時長裁切，總長度用 CMTime 比較必須等於 1420 秒，否則報錯並停止。沒有生成 23 分鐘的大型 MP4，也沒有高頻 seek 或時鐘橋接。

`contentOverlayView` 只有關閉互動的識別 UILabel，沒有自訂播放控件。原生 Transport Bar、Scrubber、速度設定均由 AVKit 管理。Shadow 靜音、原始資源無音軌，關閉 External Playback、PiP，背景策略為 Pauses。Back 完成時移除 KVO 與 periodic observer、清空 item、釋放 player；進背景時另 dismiss shell，避免回前景留下空容器。

## 公開 API 與 SDK 證據

實際環境：Xcode 27.2 (27B52)、AppleTVSimulator27.2 SDK、arm64 Simulator，tvOS 27.2 runtime (24K150)，Apple TV 4K (4th generation)。

| API | SDK／編譯結果 | 本輪使用 |
|---|---|---|
| AVPlayerViewController、contentOverlayView、showsPlaybackControls | tvOS 公開；Simulator 編譯成功 | 原生 shell、非互動識別層 |
| AVMutableComposition / insertTimeRange | tvOS 公開；編譯及 1420 秒播放成功 | 本地 video track 重複插入 |
| playbackControlsIncludeTransportBar | tvOS 11+ | 開啟原生控制列 |
| transportBarIncludesTitleView | tvOS 15+ | externalMetadata 標題 |
| AVPlaybackSpeed、speeds、selectedSpeed、selectSpeed: | tvOS 16+ | 1×、1.5×、2× 原生選單 |
| AVPlayer defaultRate | tvOS 16+ | KVO 記錄原生倍速選擇 |
| AVPlayer rate / timeControlStatus | 公開 KVO；實際收到變化 | 記錄播放、暫停與等待 |
| timeToSeekAfterUserNavigatedFromTime:toTime: | tvOS 10+ | 僅記錄並原樣返回，不接 MPV |
| transport bar visibility delegate | tvOS 11+ | 真實顯示／隱藏回呼 |
| allowsPictureInPicturePlayback | tvOS 14+ | NO |
| allowsExternalPlayback | tvOS 9+ | NO |
| audiovisualBackgroundPlaybackPolicy | tvOS 15+ | Pauses |
| updatesNowPlayingInfoCenter | SDK 明確 `API_UNAVAILABLE(tvos)` | **沒有呼叫；不能宣稱已關閉系統 Now Playing 自動接管** |

檔案：[`sdk-api-audit.txt`](../experiments/AVKitShellProbe/Results/sdk-api-audit.txt)。取自本機 SDK 公開 headers 並附行號；[`build.txt`](../experiments/AVKitShellProbe/Results/build.txt) 是最終成功編譯日誌。

影片生成工具與實驗的部分 AVFoundation 資產讀取 API 有 deprecation warning，仍是公開 API，沒有使用反射、私有 selector、runtime bridge、AVPlayerViewController subclass 或私有 view hierarchy。

## Simulator 實測

| 項目 | 結果 | 證據與界線 |
|---|---|---|
| XcodeGen、Simulator arm64 編譯 | 通過 | `BUILD SUCCEEDED` |
| 安裝、啟動、進入 shell | 通過 | 真實 launcher 與原生播放器畫面、runtime log |
| Bundle 資源 | 通過 | URL 為 app/Media/black.mp4；fileOnly=1；Bundle 與原檔 SHA256 相同 |
| Composition / item duration | 通過 | `sourceDuration=10`, `segments=142`, `compositionDuration=1420`；播放中 `duration=1420` |
| 原生 Transport Bar / 標題 | 通過 | 截圖與 visibility delegate；自動隱藏／再次顯示 |
| 時間軸長度 23:40 | 通過 | 1420 秒；AVKit 介面顯示目前位置及剩餘時間，播放中秒數取整有四捨五入差異 |
| 原生暫停／恢復（Select） | 通過 | rate=0/status=0，恢復 rate=1/status=2；UI 暫停圖示 |
| Simulator 專用 Play/Pause 按鈕 | **Simulator 操作限制；不阻塞** | 未得到可可靠歸屬的狀態變化；Select 暫停／恢復已通過，不將兩者混為一談 |
| 方向鍵 ±10 秒 | 通過基本前進 | `NATIVE_SEEK from=20.800 to=30.800`、`37.453 to=47.453`；未聲稱完整雙向矩陣 |
| 原生 Scrubber 連續預覽並提交 | **通過一次實際跳轉** | 追加驗證：28.150 → 166.452 秒，Shadow 實際時鐘 166.452 秒並恢復播放；精準 05:00 定位未通過 |
| 觸控拖動 Scrubber 並提交 | **未驗收** | 滑鼠 drag 未取得可重現的成功證據，Select/Return 嘗試不足以確認落點 |
| 原生 1× / 1.5× / 2× | 通過 | 1.5× 與 2× 的 defaultRate、rate、selectedSpeed 及時鐘均有實際日誌 |
| 黑色视频穩定性 | 基本目視未見意外亮色閃爍 | 播放跨多個 10 秒拼接點；沒有逐幀錄影分析，不能保證全部 23:40 無閃爍 |
| Back 返回與釋放 | 通過基本操作 | `Back dismissal: shadow paused`、`shadow released; returned to launcher` |
| 真機 | **未驗證** | 未執行真機編譯、簽署或實體 Siri Remote 測試 |

1.5× 證據（第一次執行）：03:02:39 `defaultRate=1.5`、`rate=1.5`；03:02:41.621 clock=65，03:02:44.955 clock=70，約 3.334 秒前進 5 秒。

2× 證據（恢復執行）：09:16:14 `defaultRate=2`、`rate=2`；09:16:16.273 clock=165，09:16:18.773 clock=170，2.5 秒前進 5 秒，`selectedSpeed=2`。這只證明 Shadow 原生速度功能，沒有 MPV 同步或雙時鐘漂移結論。

### 追加：最多兩次的 Scrubber 定點驗證

2026-12-03，同一 tvOS 27.2 Simulator、同一已安裝成品；沒有重新建置或修改程式。使用 Device Hub 模擬遙控器的方向鍵與 Return（Select），不是實體 Siri Remote。預期定位約 05:00，但工具往返期間連續快轉／倒轉預覽仍會前進，未取得精準停在 05:00 的操作結果。

| 嘗試 | 操作前 Shadow 時間 | 目標／預覽 | 最終 Shadow 時間 | 結果 |
|---|---|---|---|---|
| 1 | 00:28.150（28.150 秒），已暫停 | 原先希望約 05:00；提交時 AVKit delegate 的實際 target 為 02:46.452（166.452 秒） | 02:46.452；隨後 166.453、170、175 秒，rate=1 | 原生 Scrubber 提交確實改變 AVPlayer 時間，並非只顯示預覽；未達預定 05:00 |
| 2 | 03:32.146（212.146 秒），已暫停 | 希望停住預覽再提交；畫面先見 03:50，方向操作及 Return 後見約 01:00 的暫停預覽 | 最後可確認的 Shadow currentTime 仍為 03:32.146；沒有第二個 NATIVE_SEEK 或新 clock 證據 | 未證明提交成功；不能將畫面的 01:00 當作實際 currentTime |

第一個結果的關鍵日誌（本地時間）：

```text
09:30:08.671 D0 observation rate=0 time=28.150 error=(null)
09:30:37.667 D0 NATIVE_SEEK from=28.150 to=166.452
09:30:37.669 D0 clock=166.452 duration=1420.000 rate=0.00
09:30:37.686 D0 observation rate=1 time=166.452 error=(null)
09:30:37.691 D0 clock=166.453 duration=1420.000 rate=1.00
09:30:41.238 D0 clock=170.000 duration=1420.000 rate=1.00
09:31:23.407 D0 observation rate=0 time=212.146 error=(null)
09:31:23.414 D0 clock=212.146 duration=1420.000 rate=0.00
```

第二次後額外一次 Return 被自動審批拒絕，理由是前一步已標示第二次且最後一次提交，再按可能超出使用者的兩次限制並改變狀態。該動作沒有執行；沒有改用其他按鈕或指令繞過，也沒有第三次測試。後續僅讀取日誌與更新本文件。

本輪使用 `simctl launch --console` 啟動既有 App，但 stdout 檔為空（既有程序未取得 console 輸出），改以只讀 unified log 取得現有 NSLog，不因此重啟或重新測試。完整證據為 [scrubber-verification-final.txt](../experiments/AVKitShellProbe/Results/scrubber-verification-final.txt)；較早的 broader predicate 快照另保留於 `scrubber-verification-unified.txt`。

```sh
xcrun simctl launch --console 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  dev.azhu.kazumi.tv.avkitshellprobe \
  > experiments/AVKitShellProbe/Results/scrubber-verification-runtime.txt 2>&1
xcrun simctl spawn 594537D4-94B9-4AD8-90E3-38BAD9651D5B log show \
  --last 6m --style compact \
  --predicate 'process == "KazumiAVKitShellProbe" AND eventMessage BEGINSWITH "D0 "' \
  > experiments/AVKitShellProbe/Results/scrubber-verification-final.txt
```

## 截圖與完整日誌

全部在獨立實驗的 [Results](../experiments/AVKitShellProbe/Results/)：

- [01-transport.png](../experiments/AVKitShellProbe/Results/01-transport.png)：原生 Transport Bar。
- [02-native-speed-menu.png](../experiments/AVKitShellProbe/Results/02-native-speed-menu.png)：原生倍速選單。
- [03-native-2x-selected.png](../experiments/AVKitShellProbe/Results/03-native-2x-selected.png)：系統選單勾選 2×。
- [04-paused-timeline.png](../experiments/AVKitShellProbe/Results/04-paused-timeline.png)：暫停時間軸。
- [05-scrub-preview.png](../experiments/AVKitShellProbe/Results/05-scrub-preview.png)：連續預覽，**不是已提交落點的證明**。
- `first-runtime.txt`、`final-runtime-before-interruption.txt`、`resumed-runtime.txt`：完整 stdout/stderr 快照；原 `.log` 亦保留在磁碟。
- `build.txt`、`media-generation.txt`、`sdk-api-audit.txt`、`bundle-proof.txt`。
- `initial-scene-lifecycle-crash.ips`：第一次啟動因未採用 Scene lifecycle 被 UIKit 終止；已加入公開 Scene manifest / UIWindowSceneDelegate，之後成功啟動。

`bundle-proof.txt` 包含最終 CFBundleIdentifier、APPL、AppleTVSimulator、MP4 雜湊及 `otool -L` 結果；沒有 MPVKit/libmpv 連結。

## 執行命令

從 repository root 執行：

```sh
git status --short --branch
git diff --stat
git diff
git ls-files --others --exclude-standard
xcode-select -p
xcodegen --version
xcodebuild -version
xcrun --sdk appletvsimulator --show-sdk-path
xcrun simctl list devices booted

swiftc -module-cache-path /private/tmp/kazumi-d0-swift-cache \
  experiments/AVKitShellProbe/Tools/GenerateBlack.swift \
  -o experiments/AVKitShellProbe/.validation/generate-black
experiments/AVKitShellProbe/.validation/generate-black \
  experiments/AVKitShellProbe/Media/black.mp4

xcodegen generate --spec experiments/AVKitShellProbe/project.yml \
  --project experiments/AVKitShellProbe
xcodebuild build \
  -project experiments/AVKitShellProbe/KazumiAVKitShellProbe.xcodeproj \
  -scheme KazumiAVKitShellProbe -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -derivedDataPath experiments/AVKitShellProbe/.validation/DerivedData \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  experiments/AVKitShellProbe/.validation/DerivedData/Build/Products/Debug-appletvsimulator/KazumiAVKitShellProbe.app
xcrun simctl launch --console 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  dev.azhu.kazumi.tv.avkitshellprobe
```

實際建置與執行有重導 stdout/stderr 至 Results/*.log。另使用 `plutil` 等效的 Python plistlib 讀取成品 Info.plist、`otool -L` 檢查成品、Python 複製本輪 Simulator Screenshot 原圖與計算 SHA256。UI 全程使用 Device Hub 的遙控器按鈕／鍵盤及截圖功能；未建立 UI Automation framework。

初次曾以 `swift -module-cache-path ... GenerateBlack.swift .../black.mp4` 在 sandbox 執行，失敗並留下空檔；保留自己的空檔至 `.validation/failed-black-empty.mp4` 後，經審查允許的編譯工具執行成功。生成器拒絕覆蓋已存在媒體，**重現時不要再次生成已有 MP4**。

第一次 Scene 啟動修正後曾重新建置、install；六小時中斷後又使用 `simctl terminate <UDID> dev.azhu.kazumi.tv.avkitshellprobe`、`simctl launch --console ...` 啟動同一個實驗，保留前次日誌。沒有操作 Git 清理命令。

## 尚未解決與下一步

1. 原生連續預覽提交已取得一次 Seek + currentTime 的完整證據。精準指定 05:00 及實體觸控拖動仍待未來人工／真機驗證；本輪兩次上限已用完，不追加。Simulator 專用 Play/Pause 標記操作限制，不作為本實驗阻塞項。
2. 原生控制列有正常自動隱藏。工具審查及截圖往返延遲會錯過焦點；元素編號亦曾變更。後續有兩次控制工具回報外部操作改變 Device Hub 狀態，未執行該批動作。這些輸入嘗試不作為 API 不支援的結論。
3. 一次 2× 選擇因用量限制導致自動審查無法完成，動作未執行；恢復後以正常審查流程完成 2× 實測，沒有繞過。
4. tvOS 的 `updatesNowPlayingInfoCenter` 不可用。若日後考慮 Shadow 與真實播放核心共存，必須另外評估系統媒體狀態、Audio Session 與遠端命令歸屬；本輪不推定已解決。
5. Phase A 當時沒有 MPV、Overlay 真實視頻、彈幕、AVKitMPVBridge 或雙時鐘同步，不能單憑 Phase A 推論完整架構可行。後續 B0 結果如下；B1 仍未開始。

## Phase B0 — AVKit Shell + MPVKit Overlay

### 結果與範圍

**Simulator 已確認真正的 MPV 影片畫面與原生 AVKit 控制列同時顯示，原生控制列在 MPV 畫面上方；Back 後核心正常銷毀。MPV AudioUnit 輸出成功建立，但實際喇叭聽證仍待人工確認，因此不宣稱所有音訊驗收已完成。**

只修改獨立實驗，沒有更動正式播放器或進入 B1。開始時 Git 分支仍為 `feature/tvos-phase0-mpv-validation`，已有未跟蹤的 `experiments/AVKitShellProbe/` 及 `tvos/TrackD0.md`；全部保留。原有 `ios/`、`tvos/project.yml`、`tvos/KazumiTVMPVProbe/`、WebKit PoC 沒有 diff，沒有 Git 清理、Commit 或 Push。

### 工程修改清單與整合方式

- `experiments/AVKitShellProbe/project.yml`：新增與正式 tvOS 工程相同的 MPVKit **1.1.0-n9.0.2 非 GPL product**，Swift 6 / strict concurrency；按路徑引用既有 `PlaybackMVP.swift`、`TVPlaybackRequest.swift` 與 `Media/phase1-test.mp4`。未引用 iOS 頁面、規則解析或整個主 App。實驗 Bundle ID 保持 `dev.azhu.kazumi.tv.avkitshellprobe`；顯示名稱更新為 AVKit Shell B0。
- `experiments/AVKitShellProbe/Sources/ShellMPVAdapter.swift`（新增）：Objective-C 可見的薄 Adapter，持有既有 `TVMPVPlaybackController`、`PlaybackMetalView`，負責 local request、surface attach、非互動設定、診斷及 stop。附上兩個最小值／診斷相容型別，避免為 `TVMediaTrack`、`TVTrace` 引入主 App 頁面與規則服務。沒有重新實作 MPV 初始化、輸出或渲染管線。
- `experiments/AVKitShellProbe/Sources/main.m`：取得測試 MP4 的 **metadata duration**，以此裁切／重複黑色 track；建立 Adapter，將其 render UIView 加入公開 `contentOverlayView`；退出與進背景時先停止 MPV，再移除 view。
- `experiments/AVKitShellProbe/README.md`：更新 B0 使用方式與控制尚未同步的界線。
- `experiments/AVKitShellProbe/Results/b0-*`：編譯、執行日誌、Bundle／套件證據及實際截圖。
- 本文件：新增 B0 結果，保留 Phase A 日誌與截圖。

MPVKit pin 的 revision 為 `98c3453e252922e3136422da3fbb2e341ed9edc8`，與 `tvos/KazumiTV.xcodeproj/.../Package.resolved` 完全一致。使用既有 `tvos/.validation/SourcePackages` 快取，沒有升級依賴或修改其 Package.swift。

```text
AVPlayerViewController（未繼承）
  player: Shadow AVPlayer
    AVPlayerItem: AVMutableComposition（只插入 Media/black.mp4 的 video track）
  contentOverlayView（userInteractionEnabled = NO）
    PlaybackMetalView（非互動、隱藏 accessibility elements）
      CAMetalLayer ← 已驗證 TVMPVPlaybackController ← Bundle/phase1-test.mp4
    非互動 B0 識別文字
  原生 AVKit controls（由 AVKit 自行管理；未存取其私有 view）
```

影片 view 四邊約束至公開 overlay bounds，沒有互動控件或 focusable surface；沿用原本 Metal drawable resize 與 MPV 預設 aspect 處理。此 16:9 測試影片已正常滿屏，其他比例未額外測試。識別文字沿用邊距，視訊本身不以 safe area 縮小。

實際解碼管線保持原樣：`wid = CAMetalLayer pointer` → `gpu-next` → `gpu-api=vulkan` → `gpu-context=moltenvk`；Simulator `hwdec=no`，`ao=audiounit`。沿用此 VO 所擁有的渲染生命週期，沒有另建 mpv_render_context。退出時保留 layer 直到 `mpv_terminate_destroy` 完成，才移除 render view。

### Shadow 與真實媒體隔離

既有測試片沒有重新生成：`phase1-test.mp4`，551,985 bytes，1280×720、30 FPS、H.264、mono AAC 48 kHz，原創 440/880 Hz 測試音。Bundle 與原檔 SHA256 相同。

實測 MPV duration 與 AVFoundation metadata 均為 **12.000 秒**。Composition 使用原有 10 秒黑片，插入 10 秒 + 2 秒，共兩個 segment，CMTime 比較必須等於 metadata duration；不再使用 23:40。

真實片僅以 `AVURLAsset` 讀 duration metadata；**沒有為它建立 AVPlayerItem，也沒有將該 URL 交給 AVPlayer**。Shadow 的唯一 item 是黑片 Composition，無 audio track、muted=YES、External Playback=NO、PiP=NO。Shadow 仍解碼合成黑片；所有真實測試片的視訊與音訊解碼／輸出由 MPV 負責。

```text
09:42:10.004 D0 SHADOW_RESOURCE=.../app/Media/black.mp4
  fileOnly=1 sourceDuration=10 sourceAudioTracks=0 segments=2 compositionDuration=12
09:42:10.425 B0 MPV_RESOURCE=.../app/phase1-test.mp4 localOnly=1
09:42:12.013 D0 clock=0.023 duration=12.000 rate=1.00
MPV_PLAYBACK [cplayer][info] AO: [audiounit] 48000Hz stereo 2ch floatp
MPV_PLAYBACK [cplayer][info] VO: [gpu-next] 1280x720 yuv420p
MPV_PLAYBACK FIRST_FRAME_EQUIVALENT playback-restart + vo-configured + video-params;
  vo=gpu-next ao=audiounit
09:42:12.425 B0 MPV status=Playing time=0.400 duration=12.000 firstFrame=1
  vo=gpu-next ao=audiounit drawable=(3840.0, 2160.0)
09:42:20.426 B0 MPV status=Playing time=8.400 duration=12.000 firstFrame=1
```

來源 AAC 為 mono，AudioUnit 日誌顯示映射為 stereo output，兩者不矛盾。沒有音訊輸出初始化錯誤；這些是輸出建立及播放進度證據，不是「已親耳聽到測試音」的證據。

### B0 驗收

環境沿用 Xcode 27.2 / arm64 tvOS 27.2 Simulator（Apple TV 4K 4th generation），不是實體 Apple TV。

| 項目 | 實測結果 |
|---|---|
| 獨立工程生成及編譯 | 通過，最終 `BUILD SUCCEEDED` |
| 安裝、啟動、進入 overlay player | 通過 |
| MPV 播放既有 MP4 | 通過；彩條、計時字與移動方塊可見，首幀等效事件及進度 0.4→11.4 秒 |
| 原生 AVKit 控制列顯示 | 通過；標題、scrubber、倍速按鈕實際可見，未重測 Phase A 操作矩陣 |
| 控制列位於 MPV 畫面上方 | 通過；實際截圖，影片仍透過原生漸層背景可見 |
| MPV 畫面不被黑片遮住 | 本次播放觀察通過；包括 Shadow 到片尾與重新播放後，沒有看到黑片覆蓋 |
| MPV 音訊輸出 | AudioUnit / 48 kHz 實際建立成功；**實際可聽聲音待人工確認** |
| Back 釋放 | 通過；回 launcher、mpv 核心銷毀、GPU 剩餘分配 0 MB |
| 真機／完整可用播放器／B1 同步 | 未驗證／未實作，不計作 B0 成功項 |

為保存播放中的原生控制列，除首輪播放外另進入一次截圖；共兩次短片呈現，沒有壓力測試或 UI Automation。原生控制顯示時第一次 Back 隱藏控制列，再按 Back 返回 launcher。兩次退出均有 destroy 日誌。結束時 App 停在 launcher，MPV 已停止。

```text
09:43:00.864 D0 Back dismissal: shadow paused
[mvk-info] Destroyed VkPhysicalDevice ... with 0 MB of GPU memory still allocated.
MPV_PLAYBACK DESTROYED core; Metal layer may now detach
09:43:01.451 B0 MPV stopped and core destroyed before render view detached
09:43:01.462 D0 shadow released; returned to launcher
```

### 截圖、日誌與實際命令

- [b0-mpv-playing-native-controls.png](../experiments/AVKitShellProbe/Results/b0-mpv-playing-native-controls.png)：**MPV 播放中**的 frame 025 / 00.83 秒，與 AVKit 原生控制列同時顯示。Simulator Screenshot 原始 PNG，未合成／修改。
- [b0-mpv-avkit-overlay.png](../experiments/AVKitShellProbe/Results/b0-mpv-avkit-overlay.png)：片尾 frame 359 保留畫面，AVKit 控制列仍在上方。
- [b0-runtime.txt](../experiments/AVKitShellProbe/Results/b0-runtime.txt)：完整 MPV / MoltenVK / AVKit 執行日誌，包含兩次播放與退出。
- [b0-build.txt](../experiments/AVKitShellProbe/Results/b0-build.txt)、`b0-install.txt`：最終成功編譯與安裝（安裝成功無 stdout）。
- [b0-bundle-dependency-proof.json](../experiments/AVKitShellProbe/Results/b0-bundle-dependency-proof.json)：實際成品 Info.plist、兩個 MP4 SHA256、MPVKit pin 對照、共享原檔未修改證明。
- `b0-build-initial-failure.txt`、`b0-build-log-format-failure.txt`：兩次初始編譯錯誤完整保留。Swift Adapter 的 Objective-C 可見性及 CGSize 字串 API 名稱已在 Adapter 內修正；沒有改動共享核心。

```sh
xcodegen generate --spec experiments/AVKitShellProbe/project.yml \
  --project experiments/AVKitShellProbe
xcodebuild build \
  -project experiments/AVKitShellProbe/KazumiAVKitShellProbe.xcodeproj \
  -scheme KazumiAVKitShellProbe -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath experiments/AVKitShellProbe/.validation/DerivedData \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  > experiments/AVKitShellProbe/Results/b0-build.txt 2>&1
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  experiments/AVKitShellProbe/.validation/DerivedData/Build/Products/Debug-appletvsimulator/KazumiAVKitShellProbe.app \
  > experiments/AVKitShellProbe/Results/b0-install.txt 2>&1
xcrun simctl launch --terminate-running-process --console \
  594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.avkitshellprobe \
  > experiments/AVKitShellProbe/Results/b0-runtime.txt 2>&1
git diff --check
git status --short --branch
```

另以 Python plistlib / hashlib 讀取實際成品與來源 hash，以 `git show HEAD:<path>` 比對共享檔；複製 Device Hub 保存的 Screenshot 至 Results，不修改桌面原圖。一次未升權的 `simctl list devices booted` 因 sandbox 無法連 CoreSimulatorService；後續 install / launch 經正常審批成功，沒有重設 Simulator。

### 已知限制與 B1 建議（僅建議，未實作）

1. **沒有控制或時鐘同步**。原生 Pause / Seek / Speed 只影響黑片 Shadow，MPV 仍獨立播放 12 秒並 keep-open 留住末幀。這是 B0 的刻意邊界，不能當作已完成可用播放器。未連接 AVKitMPVBridge。
2. 原生短片時間標籤在保存截圖顯示 `00:00`，但實際 item duration=12、currentTime=0→5→10→12 有日誌。其 UI 顯示原因尚未釐清，不能以截圖宣稱原生 12 秒數字標示完全正確，也不為此擴大 B0。
3. MoltenVK 有 `VK_ERROR_FEATURE_NOT_PRESENT: Metal does not support disabling primitive restart` warning；libplacebo shader 有不支援 `GL_ARB_texture_buffer_object` warning，但 compile status success，畫面正常。保留日誌，不改已驗證核心設定。
4. 實際測試音聽證與 Apple TV 真機仍 Pending；未以畫面或 AO 初始化日誌取代聽證。沒有測試 HDR、其他畫面比例、長片、遠端媒體或彈幕。
5. B1 若獲授權，才實作 MPV 主狀態、Shadow 輔助時鐘、公開原生控制觀察、防同步迴圈及低頻誤差校正。另需評估共用 AVAudioSession、Shadow 重播／片尾行為、Now Playing 與系統遠端命令歸屬；tvOS 不提供 `updatesNowPlayingInfoCenter`，本輪未宣稱隔離此功能。

本輪停在 B0，等待審核；沒有開始 B1、WebKit 或正式 App 整合。

## B1 — Native Controls ↔ MPV Bridge（2026-12-03）

**結論：B1 Bridge 已實作並可在 Simulator 操作，整體驗收仍未全部通過。** 原生導航已能驅動 MPV；指定的「實際遙控器 Scrubber 從 2 秒拖至 8 秒」未完成，不能用程式呼叫的 2→8 秒 PASS 取代。未整合正式播放器，未開始下一階段。

### 修改範圍與架構

開始時 branch 為 `feature/tvos-phase0-mpv-validation`，tracked diff 為空；`experiments/AVKitShellProbe/` 與本文件均為既有未跟蹤工作，完整保留。沒有 reset、clean、stash、切換分支、Commit 或 Push。

本輪新增／修改：

- `experiments/AVKitShellProbe/Sources/AVKitMPVBridge.swift`：新 Bridge、Observer、狀態同步、Seek generation，以及可選的少量整合檢查。
- `experiments/AVKitShellProbe/Sources/ShellMPVAdapter.swift`：暴露現有 session 的狀態、明確 pause 與絕對 Seek；仍只有一個 MPV Core。
- `experiments/AVKitShellProbe/Sources/main.m`：建立／釋放 Bridge，轉發兩個公開導航 Delegate，實驗標籤改 B1，速度限定 1×；選用 `--b1-checks` 才會自動檢查。
- `tvos/KazumiTVMPVProbe/PlaybackMVP.swift`：只增加 `setPaused(_:)`、`seekAbsolute(_:)`、`bridgeState` 及 value type `TVMPVBridgeState`（31 行）。既有 `attach`、初始化選項、Metal View、poll、stop 原封不動；正式頁面沒有呼叫新接口。
- `experiments/AVKitShellProbe/README.md`、本文件，以及 `Results/b1-*` 日誌／原始截圖。

XcodeGen spec、Bundle Identifier、MPVKit pin、Package.resolved、iOS/Catalyst、正式 PlayerScreen／PlayerSurfaceModel／MPVEngine 均未修改。重新生成的實驗 xcodeproj 與 DerivedData 仍在既有忽略路徑。

```text
AVPlayerViewController（標準實例；不 subclass）
 ├─ AVPlayer → Bundle/Media/black.mp4 → 12 秒無音軌 Composition
 ├─ contentOverlayView → 同一套 PlaybackMetalView / MPV gpu-next / audiounit
 └─ 公開 Delegate + Shadow rate KVO → AVKitMPVBridge → ShellMPVAdapter
                                      ↑ MPV property readback → Shadow clock/rate
```

真實媒體仍是 Bundle `phase1-test.mp4`，12 秒。Shadow `muted=YES`、`allowsExternalPlayback=NO`；只為測量 duration 而讀取真實影片 AVURLAsset metadata，沒有為它建立 AVPlayerItem。實際執行日誌開頭記錄黑片 `sourceDuration=10`、`sourceAudioTracks=0`、`segments=2`、`compositionDuration=12`。Adapter 既有的 `B0 ... independent of Shadow controls` 字樣是沿用 B0 的診斷文字；B1 控制已由新 Bridge 同步，不能依該舊字樣判斷同步行為。

### Observer、事件流程與防回授

1. Bridge 在 MainActor 序列化控制；同步 KVO 讀取 `AVPlayer.rate` 的 old/new。程式設定 Shadow 時以 `mutationDepth` 標記來源，在同一次 setter 的 KVO 回呼直接抑制，不透過 async Task 延後猜測。此 Simulator 的程式設定實測均同步回呼；若收到 off-main rate KVO，只記錄 LIMITATION 並拒絕推斷來源，並非跨系統保證。
2. `timeControlStatus` 僅作診斷。等待黑片資料不等於使用者 Pause。外部 rate 0/1 才轉換為明確 MPV `set pause yes/no`；每次命令後仍讀取真實 MPV 狀態作驗證。
3. 原生 Seek 使用 `timeToSeekAfterUserNavigatedFromTime:toTime:`。實測另有只呼叫 `willResumePlaybackAfterUserNavigatedFromTime:toTime:` 的路徑，亦必須轉發。兩個 Delegate 若成對，使用 from／target 媒體時間及 seek generation 去重，不用牆鐘時間窗。
4. 實測原生 Scrubber 提交後，即使之前暫停，AVKit 仍會設 rate=1。現在公開 `willResume...` Delegate 建立一次導航恢復 transaction，對應下一次 rate=1；若 Seek 前 MPV 暫停，立即以帶來源標記的 Shadow pause 保留 MPV 暫停。未使用「忽略未來 N 毫秒」策略。此事件順序為 Simulator 實測結果，不能宣稱所有 tvOS 版本／失敗導航均有此保證。
5. 黑片自行到片尾亦會 rate=0；透過確切的 Shadow 媒體末端判斷忽略此變化，讓 MPV 自行達到 EOF。初版誤轉成 MPV Pause 的失敗日誌保留。
6. 每 0.1 秒讀取 libmpv `time-pos`、`duration`、`pause`、`seeking`、`paused-for-cache`、`eof-reached`；每 0.5 秒輸出一筆對照。`videoReady` 沿用既有首幀等效判定。MPV 暫停、緩衝、Seek、EOF 時 Shadow 停止計時；MPV 恢復時 Shadow 恢復 1×。
7. 普通校正只在時鐘差 >0.35 秒時 Seek；同時最多一個 Shadow correction。暫停時保留尚未提交的原生預覽，不用它反推 MPV 時間。MPV 自身位置變更與已完成的 Seek 仍校正 Shadow。

公開 Delegate 的語意參考 [Apple AVPlayerViewControllerDelegate](https://developer.apple.com/documentation/avkit/avplayerviewcontrollerdelegate)、[導航後恢復回呼](https://developer.apple.com/documentation/avkit/avplayerviewcontrollerdelegate/playerviewcontroller(_:willresumeplaybackafterusernavigatedfrom:to:))；全部由 tvOS 27.2 SDK 實際編譯，無私有 API、反射或私有 View Hierarchy。公開 API 可用不等同 Apple 保證支援此 Shadow 架構。

### Seek 競態與生命週期

`pendingSeekTime` 只代表待驗證目標；mpv_command 返回不等於 Seek 完成。必須觀察最新目標附近（<0.25 秒）的 `time-pos` 且 `seeking=false`，才 ACK。快速 3→6→4.5 秒只以最後 generation ACK。每次新 Seek 取消舊 Shadow seek，completion 同時檢查 load generation／shadow seek generation／active，舊結果不能寫回新 session。

`shouldResumePlaybackAfterSeek` 在提交時取自 MPV 暫停／EOF 狀態，絕對 Seek 不使用 toggle。錯誤有 ERROR 日誌，不用假 URL 或 Shadow 時間當作 MPV 成功。

Back 的順序：先 invalidate Bridge、取消檢查 Task／Timer／KVO／pending seek，再釋放 Bridge，接著 MPV terminate/destroy，最後移除 render view 與清理既有 Shadow Observer。Scene 進背景同樣走 cleanup；重複 invalidate 無副作用。

### 實際編譯與驗收

環境：Xcode 27.2、tvOS 27.2 SDK／Simulator，Apple TV 4K（4th generation）arm64，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B`。最終 `b1-build.txt` 為 **BUILD SUCCEEDED**；安裝及啟動成功。未測 Apple TV 真機、Device SDK build、網路／HLS、字幕、倍速、彈幕或真實緩衝。

| 項目 | 結果 | 實際證據／界限 |
|---|---|---|
| Play/Pause | **PASS** | 最終版真實 Remote Select：11:56:43.686 native-play；MPV 1.967→2.333；11:56:44.078 native-pause，MPV pause=1，後續時間保持 2.333。專用 Play/Pause button 不作獨立 PASS。 |
| Scrubber（指定完整驗收） | **FAIL／未完成** | 程式直接呼叫 Bridge 的 2→8 精確讀值 PASS，非 UI 拖動。真實原生導航 target=1.968，MPV=1.967 已 PASS；尚未用遙控器精準提交 2→8，因此不宣稱該指定操作通過。 |
| 時間同步 | **PASS（本地基本場景）** | MPV 暫停／恢復、獨立 Seek 及 EOF 均有實際 MPV readback。沒有一分鐘連續播放／長片漂移驗證。 |
| 防回授 | **PASS（已操作場景）** | 程式同步 rate 被抑制；MPV 主動暫停／恢復不增加 MPV 反向命令；導航自動恢復被 transaction 識別。未知系統自發 rate 變化仍有限制，非全場景保證。 |
| 生命週期 | **PASS** | Back→CLEANUP→BRIDGE deinit→DESTROYED core；MoltenVK GPU 0 MB；Launcher 重新顯示，停止後無 Bridge STATE 輸出。 |
| 快速連續 Seek | **PASS（控制接口）** | 3→6→4.5；latest generation ACK；MPV=4.500、pause=1、Shadow=4.500。非快速拖動 UI 壓力測試。 |
| 暫停 Seek 不恢復 | **PASS（控制接口與原生導航）** | 原生 target=1.968，ACK MPV=1.967 pause=1；willResume 導致的 rate=1 被識別抑制，之後仍 pause=1。 |
| MPV 影片／輸出 | **PASS／聽證 Pending** | 首幀等效事件、實際測試圖案、gpu-next / audiounit 均有日誌；不以 AO 狀態代替人耳聽證。 |

最終版 `--b1-checks` 的九項 CHECK 均 PASS。這個短序列只執行實際公開 AVPlayer／MPV 呼叫與 readback，**不是 UI Automation**，不把它的 external-shadow-play/pause 或 delegate-path 直接當成 Remote 操作。

關鍵原始日誌（`b1-final-runtime.txt`）：

```text
11:54:42.788 CHECK delegate-path-two-to-eight-paused PASS mpv=8.000 pause=1 shadow=8.000 rate=0
11:54:42.844 CHECK rapid-seek-latest-wins-paused PASS mpv=4.500 pause=1 shadow=4.500 rate=0
11:54:42.951 CHECK mpv-resume-no-feedback PASS ... commands=6
11:54:44.977 CHECK mpv-eof PASS mpv=11.972 eof=1 shadow=11.957 rate=0
11:55:55.868 NATIVE_WILL_RESUME from=11.968 target=1.968 shadowRate=0
11:55:55.869 SEEK request generation=6 target=1.968 resume=0
11:55:55.940 SEEK acknowledged generation=6 target=1.968 mpv=1.967 paused=1
11:55:56.289 RATE source=native-navigation-resume suppressed generation=6
11:56:44.541 STATE mpv=2.333 shadow=2.338 drift=0.005 ... pause=1 rate=0
11:57:11.484 CLEANUP observations=0 timer=0 pending=0 commands=10 suppressed=6
11:57:12.077 BRIDGE deinit
MPV_PLAYBACK DESTROYED core; Metal layer may now detach
11:57:12.110 D0 shadow released; returned to launcher
```

時鐘數據：最終執行 298 筆 STATE，扣除兩筆正處於已發起、尚未完成的 Shadow Seek 校正後，296 筆最大絕對誤差 0.043 秒（大部分為暫停狀態）。兩筆瞬時差為 -5.473、+9.957 秒，分別為 MPV 自身 Seek 到 10 秒及由 EOF 回到 2 秒，不能隱藏；各自隨後有 CLOCK completion。初版普通播放採樣最大差 0.118 秒。這些不是「連續播放一分鐘漂移 <0.5 秒」的證明。

### 證據與執行命令

- [b1-final-play-pause.png](../experiments/AVKitShellProbe/Results/b1-final-play-pause.png)：最終版本真實 MPV 畫面＋原生控制列。
- [b1-final-paused-seek.png](../experiments/AVKitShellProbe/Results/b1-final-paused-seek.png)：原生回退 Seek 後的畫面；精確 pause 判定以日誌為準。
- [b1-final-native-seek.png](../experiments/AVKitShellProbe/Results/b1-final-native-seek.png)：最終版原生導航測試。
- [b1-launcher.png](../experiments/AVKitShellProbe/Results/b1-launcher.png)：Back 釋放後再次前景顯示的同一 process Launcher。
- [b1-final-runtime.txt](../experiments/AVKitShellProbe/Results/b1-final-runtime.txt)、[b1-build.txt](../experiments/AVKitShellProbe/Results/b1-build.txt)、`b1-install.txt`、`b1-generate.txt`：最終程式執行、編譯與安裝證據。
- `b1-initial-runtime.txt`／`b1-runtime.txt`：初版 Shadow EOF 被錯認 Pause；`b1-checks-runtime.txt`／`b1-native-runtime.txt`：原生 Scrubber 自動 Resume；`b1-unpaired-navigation-runtime.txt`：只有 willResume 而漏掉 MPV Seek 的中間版本。這些失敗日誌皆保留，不能當成最終版本結果。
- `b1-checks-actor-build-failure.txt`：檢查 helper 的 Swift 6 actor 編譯錯誤，已以明確 MainActor 修正；其餘 `b1-*-build.txt` 為保留的過程編譯。

全部截圖由 Device Hub 的 Screenshot 按鈕保存，再複製到 Results；未合成、裁切或修改。UI 透過 Device Hub Remote 方向／Select／Back 操作，沒有新增 UI 測試框架。

```sh
xcodegen generate --spec experiments/AVKitShellProbe/project.yml --project experiments/AVKitShellProbe
xcodebuild build \
  -project experiments/AVKitShellProbe/KazumiAVKitShellProbe.xcodeproj \
  -scheme KazumiAVKitShellProbe -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath experiments/AVKitShellProbe/.validation/DerivedData \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  > experiments/AVKitShellProbe/Results/b1-build.txt 2>&1
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  experiments/AVKitShellProbe/.validation/DerivedData/Build/Products/Debug-appletvsimulator/KazumiAVKitShellProbe.app
xcrun simctl launch --terminate-running-process --console \
  594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.avkitshellprobe --b1-checks \
  > experiments/AVKitShellProbe/Results/b1-final-runtime.txt 2>&1
git diff --check
git status --short --branch
```

另執行 simctl list devices booted、git diff／rg／讀檔，以及 Python 複製原始 Screenshot、計算日誌誤差；第一次一般啟動沒有 `--b1-checks`。上述 xcodebuild 在必要的修正後重跑，過程記錄保留。Back 第二次亦退出 App 到系統首頁；隨後 `simctl launch <UDID> <bundleID>` 將同一 process（15303）帶回 Launcher 截圖，沒有再次建立 MPV Core。

### 尚存限制與下一步建議（未執行）

1. B1 全部驗收尚未完成：應由能精準操作 Scrubber 的 Simulator Remote 或真機完成原生 2→8 秒，並檢查暫停／連續提交；現階段不應整合正式播放器。
2. KVO `rate` 本身沒有 user/program origin。這個實作對自己的 setter 有來源標記，對已觀察的導航恢復／片尾有明確事件判斷；仍無法保證辨識任意系統發出的 rate 變化。若 SDK 改變 KVO 執行緒／導航順序、導航失敗後沒有對應 rate 事件，需另行驗證，不能加時間窗掩蓋。無法建立可靠公開事件契約時，替代方案是沿用 MPV 的自訂 tvOS 控制介面，保持 MPV 狀態單一來源。
3. Shadow 的暫停預覽與 MPV 真實畫面在提交前可能不一致，這是 native preview；沒有實作 MPV 預覽解碼。速度僅 1×；沒有 buffering 注入測試、遠端串流、長片／一分鐘播放、音軌／字幕菜單、Now Playing 完整隔離或真機驗收。
4. 繼續保留 B0 的 MoltenVK／shader warnings；沒有改渲染管線、MPV pin 或加入 workaround。MPV audiounit 初始化與影片畫面不是人耳聽證。

本輪停在 B1 驗收邊界；未開始新階段、正式 App 整合、HLS Proxy、PlaybackSession、WebKit 或彈幕整合。

## B1.1 — Native Scrubber 真實觸控 UI 驗收（2026-12-03）

**結果：目前工具／Remote 輸入能力受限，依本輪停止條件停止。完整 UI Seek 提交次數：0／最多 2 次。** 沒有將方向鍵 ±10 秒、長按方向鍵、程式 Seek 或 `--b1-checks` 當成精準 Scrubber 拖動。

### 既有工作與 Build

檢查並沿用 B1 的實驗 Sources、既有成品與 `Results/b1-final-runtime.txt`。開始時仍為 `feature/tvos-phase0-mpv-validation`；既有 `PlaybackMVP.swift` 的 31 行接口修改，以及未跟蹤的實驗目錄／本文件皆保留。本輪沒有修改任何程式、project.yml、生成工程、Package.resolved 或 Build；沒有重新生成、編譯、安裝或啟動 App，也沒有呼叫 Bridge／MPV 的 Seek 或執行 `--b1-checks`。

### Remote 能力檢查及阻塞原因

透過 CUA 檢查 Device Hub 的 Apple TV 4K（4th generation）tvOS 27.2 compact 視窗、Controls／More 選單，以及「Show in Device Hub」展開介面。觀察到的 Remote 輸入為 Back、Play/Pause、Home、Select、Up／Down／Left／Right；完整視窗另有 Capture Keyboard／Zoom 等工具。

**目前可見介面沒有可辨識的 Siri Remote 觸控板或 Remote 觸控拖動入口。** 選單亦未提供此模式；因此不能把 CUA 通用滑鼠 drag、在電視畫面上拖曳，或方向鍵跳轉視作真實 Remote 觸控。這是目前可用介面及工具的限制，不宣稱所有版本的 Simulator 或真實 Siri Remote 都不支援。

依使用者要求，確認此限制後停止 UI 操作，沒有嘗試繞過、私有 API、私有 View Hierarchy 或修改程式以模擬結果。檢查期間只開關 macOS 選單、展開 Device Hub、保存初始截圖；沒有對 Remote 提交 Seek。一次過期的選單索引回報 `-10005 invalid element ID`，重新讀取 AX 並用選單公開 Cancel 動作關閉，沒有產生播放／Seek 事件。

初始 Simulator 畫面為系統 App Switcher，**不是 MPV 暫停 2 秒的播放器**。既有日誌雖含較早的 MPV=2.433、pause=1，以及 `--b1-checks`／其他 Remote 操作，均屬本輪操作前的背景資料，不能當成本輪初始條件或 UI PASS。

### 結果與證據分層

| 驗收項目 | 結果 | 說明 |
|---|---|---|
| Native Scrubber 2→8 | **BLOCKED** | 未進行觸控拖動或提交；沒有本輪 target／MPV 8.0±0.25／generation／ACK。 |
| Native Scrubber 8→4 | **BLOCKED** | A 未執行，且有同一輸入限制；沒有本輪 MPV 4.0±0.25 的讀值。 |
| 暫停狀態保留 | **FAIL（驗收未完成）** | 本輪沒有 UI Seek 後的 pause／seeking 讀值，不能給 PASS。此 FAIL 表示驗收未完成，不表示觀察到暫停自動恢復的程式錯誤；B1 的既有局部 PASS 不變。 |

本輪三層證據均未成立：① 沒有完成真實 UI 拖動，② 沒有對應的 Native Delegate 事件，③ 沒有本輪提交後的 MPV 到達／pause／seeking 驗證。沒有從其中一層推論其他兩層成功。

新增證據（皆未覆寫既有檔案）：

- [b1-1-initial-simulator.png](../experiments/AVKitShellProbe/Results/b1-1-initial-simulator.png)：12:10:11 由 Device Hub Screenshot 保存的初始系統畫面，原始 PNG 複製，沒有修改；不能當作播放器操作前的 2 秒截圖。
- [b1-1-observation.txt](../experiments/AVKitShellProbe/Results/b1-1-observation.txt)：實際可見 Remote 控制、選單項目、停止原因及零提交記錄。
- [b1-1-evidence.json](../experiments/AVKitShellProbe/Results/b1-1-evidence.json)：結果、來源檔 SHA256、截圖 SHA256、缺失的證據欄位均明確記為 null。
- [b1-1-preexisting-context.txt](../experiments/AVKitShellProbe/Results/b1-1-preexisting-context.txt)：既有 B1 日誌尾部唯讀摘錄，明確標為歷史背景；不作本輪 UI 驗收。

移動中／提交後截圖、Delegate target、MPV time-pos／pause／seeking、Seek generation 與 ACK：**本輪沒有，原因是測試在觸控能力檢查階段已 BLOCKED**。不以其他截圖或歷史日誌補成成功證據。

### 人工驗證要求與停止邊界

需要人工使用具備真實觸控輸入的 Siri Remote，在可操作的測試環境沿用同一 B1 Build：先透過正常播放與暫停建立約 2 秒初始位置，記錄真實 MPV pause=true；觸控原生 Scrubber 至 8 秒並提交，再由 8 秒移至 4 秒提交（合計最多兩次）。每次保存前／移動中（可取得時）／提交後截圖，並對照 Delegate target、generation／ACK、MPV time-pos（±0.25 秒）、seeking=false、pause=true。準備初始位置亦不能用程式 Seek 代替。

若需將 Build 放到 Apple TV 真機，裝置、簽署及部署應另行確認；本輪沒有操作真機。現在不應據本結果修改 Bridge，也不進入 B2。

本輪執行 git status／diff、檔案閱讀、`simctl list devices booted`、唯讀 unified log 查詢、Python 複製截圖／摘錄歷史日誌／記錄 hash，及最後的 diff／hash 檢查。只新增本節與 `b1-1-*` 證據，未 Commit／Push。

## B1.2 / B2 — Shell 功能實作（2026-12-03）

**本輪結果：程式碼實作及最終 tvOS Simulator 編譯成功；不代表新播放器功能已完成實際操作驗收。** B1.1 的兩項 Native Scrubber 觸控驗收保持 **BLOCKED**。沒有重試 Device Hub Remote，沒有播放／音訊／網路／長片實測、沒有真機驗收，亦未執行舊 `--b1-checks`。沒有開始正式 App 整合。

### 新入口與依賴邊界

獨立工程沿用原 MPVKit 1.1.0-n9.0.2。Scene 現在建立 `ShellFeatureLauncher`，開啟 `ShellFeaturePlayer` 容器，內含標準 AVPlayerViewController；未 subclass AVPlayerViewController。舊 B1 Objective-C Launcher 與可選檢查函式保留作歷史，未作本輪入口。

`ShellPlaybackRequest` 包裝既有 TVPlaybackRequest，提供 URL、HTTP Headers、Cookie、Title、Series Title、Episode Name、Start Position、isLive。Cookie 轉成 MPV 的 Cookie header（拒絕 CR/LF）；完整真實請求只進入 ShellMPVAdapter → 原 TVMPVPlaybackController。沒有新增規則解析、WebKit、HLS Proxy、資料庫或第三方依賴。沒有修改另一份 KazumiTV clone。

Shadow 工廠 `ShadowTimeline.make(duration:title:)` 的參數沒有 URL／Headers，工廠只讀 Bundle `Media/black.mp4`。以 `AVMutableComposition.scaleTimeRange` 調整黑片至 MPV 的可靠 duration（沒有音軌），避免長片產生大量重複 segments。新入口不再透過 AVFoundation 讀取真實媒體 metadata。這個縮放黑片策略已通過 API 編譯，但長片 Seek／倍速是否被 AVKit 接受仍待實測。

### 已實作功能（以下不是 UI PASS）

| 功能 | 實作方式 | 驗證界限 |
|---|---|---|
| Play/Pause、速度雙向 | rate/defaultRate KVO → 明確 MPV pause／speed；MPV speed readback → Shadow rate/defaultRate 與 selectedSpeed。0.5／1／1.5／2× | 編譯通過；原生選單是否完整觸發新 Bridge 待操作驗證。 |
| duration／時鐘 | MPV duration 建立或更新 Shadow item；只有 duration 變化 >0.5 秒時重建；Task generation 排除過時結果 | 未測遠端 duration 從未知轉 VOD 或長片。 |
| Seek | 兩個公開導航 Delegate；媒體時間配對去重；保留 MPV pause；latest-wins、取消舊 Shadow seek、generation／load guard | B1.1 觸控仍 BLOCKED；沒有新 UI Seek PASS。 |
| Seek 失敗 | 命令失敗或八秒未見 time-pos／seeking ACK，清 pending／導航 transaction，恢復原暫停意圖、校正至實際 MPV 位置並顯示錯誤 | Timeout 使用 monotonic uptime，是操作失敗期限，不是來源推斷時間窗；錯誤注入未測。 |
| Buffering／Seeking | 讀 paused-for-cache／seeking，停止 Shadow 時鐘、顯示非互動 Loading，恢復時以 MPV pause／speed 決定是否繼續 | 不能將停止計時的 Shadow UI 當成 MPV 的播放意圖，因此此時切換成明確 MPV 控制；緩衝及使用者 Pause 競態未實測。 |
| EOF／重播／錯誤 | MPV EOF 主導 Shadow 停止；Play 從 MPV EOF 回零；MPV 初始化／播放失敗由實際 status 顯示 | 無本輪 runtime 證據；B1 原有結果不沿用為 B2 PASS。 |
| 低頻校正 | 每 0.2 秒讀取，普通漂移 >0.35 秒且距前次校正至少兩秒才 Seek；顯式 Seek ACK 不受普通校正節流限制 | 每十秒 Bridge STATE，保留既有 Core 診斷；一分鐘／長片漂移未測。 |
| 音軌／字幕 | 原 MPV track-list、aid/sid；AVKit transportBarCustomMenuItems 的 UIAction／UIMenu；字幕 Off；顯示選取狀態 | 本地 fixture 沒有多字幕／多音軌測試；未宣稱切換實測成功。 |
| Overlay | MPV Metal View + 被動 visualOverlay、Loading、錯誤文字；可預留 OSD／彈幕／資訊 | 只提供接口，未實作彈幕或 OSD 業務。 |
| HTTP(S)／HLS VOD | URL、headers、start 交給現有 MPV 載入流程 | 程式路徑已接通；本輪未連網驗證各級 HLS headers、cookie、key/map/segment。 |
| Live／未知時長 | 無可靠 duration 或 isLive=true 時不建立 Shadow item，禁用 native scrub；另有可聚焦 Play/Pause、tracks、速度、Back | 非偽造 Live timeline；無 DVR Seek；已知 Live 的正確分類須呼叫方傳入 isLive，未做來源解析或 HLS Live 自動辨識。 |

### Focus、錯誤與生命週期

VOD 正常播放使用原生控制列；Live／未知時長、緩衝／Seek／錯誤時用容器中的原生 UIButton／UIAlertController 操作 MPV，與 AVKit 控制列互斥。互動控件不放 contentOverlayView，避免爭奪焦點。焦點切換與 Menu 回傳的真實體驗尚未驗證。

`Restore Controls` 清除非致命控制提示；Shadow 建立失敗可重新嘗試工廠，沒有換播放引擎。致命 MPV error 仍由 readback 顯示，須 Back 再打開來源，不掩蓋為成功。尚未加入自動重試／網路恢復策略。

返回／背景／換來源會先取消 Timeline Task、invalidate Bridge／Observer／Timer，再 MPV terminate_destroy、移除 Metal View、釋放 Shadow item。回到前景顯示 Launcher，沒有自動恢復播放。維持 MPV 持有 CAMetalLayer 至 core 釋放完成的原順序。這些是本輪程式路徑，未跑反覆建立／釋放驗收。

### 公開 API 與無法完成的系統功能

實際由 tvOS 27.2 SDK 編譯 `transportBarCustomMenuItems`、AVPlaybackSpeed／speeds／selectSpeed、requiresLinearPlayback、AVPlayer defaultRate 等。新 Swift Delegate 以 `@preconcurrency` 處理 SDK 協定未隔離與 UIViewController MainActor 邊界；UI 回呼仍須在主執行緒，不代表解決跨執行緒事件來源推斷。

PiP 與 Shadow external playback 明確關閉。SDK Header 的 `updatesNowPlayingInfoCenter` 為 **API_UNAVAILABLE(tvos)**，沒有使用此屬性，也沒有私有 API 替代。**Shadow 的 Now Playing 完整隔離仍未解決**，沒有實作 MPV 的 MPRemoteCommandCenter／Now Playing publisher，不宣稱系統背景／AirPlay／PiP 可用。即使這些 API 個別公開，Apple 也沒有保證 Shadow+MPV 是 AVKit 的完整支援模型。

rate KVO 仍沒有使用者／系統 origin。B1 的 setter 來源標記與導航 transaction 保留；無法保證 SDK 改變回呼順序時仍能辨識所有系統操作。沒有時間窗猜測 workaround，亦不將此風險標為已解決。

官方參考：[AVKit 自訂 Transport Menu](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/transportbarcustommenuitems)、[公開 Overlay Controller](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/customoverlayviewcontroller)。本輪只使用前者建立選單；自訂互動 fallback 是容器的 sibling view，沒有私有階層操作。

### 檔案清單與建置

新增：`Sources/ShellPlaybackRequest.swift`、`Sources/ShadowTimeline.swift`、`Sources/ShellFeaturePlayer.swift`（均在 experiments/AVKitShellProbe）。

修改：`Sources/AVKitMPVBridge.swift`、`Sources/ShellMPVAdapter.swift`、`Sources/main.m`、實驗 README、本文件；共享 `tvos/KazumiTVMPVProbe/PlaybackMVP.swift` 在既有 B1 接口上增加 seekable／speed／error 讀值與明確速度命令，**初始化、Metal、poll／stop 均未改動**。正式 PlayerScreen、iOS/Catalyst、Bundle ID、簽署、Entitlements、MPVKit pin、project.yml 未改動。只重新生成實驗工程，沒有正式工程整合或新依賴。

最終 [b2-build.txt](../experiments/AVKitShellProbe/Results/b2-build.txt)：**BUILD SUCCEEDED，tvOS Simulator arm64**。第一次必要編譯發現 Delegate actor conformance，第二次發現 UIFont.largeTitle 對 tvOS 不可用，均已修正；完整錯誤保留在 `b2-actor-compile-error.txt`、`b2-font-api-compile-error.txt`。原 B1 歷史 Objective-C Launcher 的 deprecated AVAsset 方法警告保留，未為清警告改寫歷史測試。

命令沿用：

```sh
xcodegen generate --spec experiments/AVKitShellProbe/project.yml --project experiments/AVKitShellProbe
xcodebuild build -project experiments/AVKitShellProbe/KazumiAVKitShellProbe.xcodeproj \
  -scheme KazumiAVKitShellProbe -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath experiments/AVKitShellProbe/.validation/DerivedData \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  > experiments/AVKitShellProbe/Results/b2-build.txt 2>&1
```

必要錯誤及程式碼審查修正後再編譯，最終成功結果保存在上述單一最終日誌。沒有建立新測試框架、沒有新增 Unit Tests 或 UI Automation，沒有安裝／啟動新 Build 或重建測試影片。因此本輪唯一驗證 PASS 是編譯，不能從它推導播放、速度、字幕、緩衝、Focus 或資源釋放 PASS。

下一階段應先在受控媒體上驗證新入口本地播放、原生速度 readback、音軌字幕切換、Live fallback 及錯誤回復，再安排真實 Siri Remote 的 Scrubber 2→8／8→4；Now Playing 的公開 API 隔離需保留為獨立未解決事項。未開始 B3 整合，未 Commit／Push。

## B3.1 — 正式 App 的雙播放器 Presentation Router（2026-12-03）

**整合程式與正式 App 的兩個 SDK 編譯完成；沒有播放驗收。** 僅在 `/Users/azhu/Developer/Kazumi-Swift-tvOS` 工作，pwd 與 git root 相符，分支維持 `feature/tvos-phase0-mpv-validation`。開始時已有 PlaybackMVP 的 B1/B2 未提交接口、未跟蹤的實驗及本文件，全部保留。未操作另一個 KazumiTV clone，沒有 reset／clean／stash／checkout／Commit／Push。

### Router 選擇與介面

新增 `Application/TVPlayerPresentationRouter.swift`。`kazumiTV.playerPresentation.v1` 的 UserDefaults 設定預設及不合法值均回退 Original Player。Developer Tools 的 Picker 提供 Original Player／AVKit Shell (Experimental)；`open` 當下讀取設定並固定在帶 UUID 的 presentation，播放中不觀察設定來替換引擎。

正式 `KazumiTVRoot` 的唯一 fullScreenCover 改由 Router 呈現：Original 使用原 TVPlayerView；Shell 使用 UIViewControllerRepresentable 嵌入既有 ShellFeaturePlayer 容器。沒有在 Shell 上疊 SwiftUI 播放按鈕。原 NavigationStack 與集數頁留在 cover 下方，Back／結束只關閉 cover，不重建番劇頁面。

Developer Tools 的本地影片及 PlaybackHome 工具的本地／網路按鈕也交給 Router，避免設定被旁路。TVPlayerView.swift 只改 **PlaybackHome 工具部分**的可選播放回呼及其生命週期 guard；TVPlayerView 本身的控制、焦點、返回與停止邏輯未改。使用外部 Router 時不再讓工具頁閒置的 controller.stop 去停用新播放器的 AVAudioSession；舊自測只在獨立工具播放路徑可用，本輪未執行。

### 播放資料與資源

TVPlaybackRequest 增加預設值欄位 `cookie`、`seriesTitle`、`isLive`，保留原 URL／httpHeaders／title／episodeName／startPosition 及既有呼叫語法。集數頁僅補番劇名，沒有修改規則解析器。現有 Headers 中的 Cookie／Referer／UA 原樣保留；若有明確 cookie 欄位，準備給 MPV 的副本會以大小寫不敏感方式合併成唯一 Cookie header，並拒絕 CR/LF。起始位置驗證有限且非負。

ShellPlaybackRequest 從完整 request 取得 seriesTitle、isLive、Cookie，仍可由獨立實驗顯式覆寫。正式規則流程尚不提供所有欄位的實際資料：沒有恢復歷史 Start Position／新 Cookie 登入流程／Live 自動識別，缺少的資料維持 nil／false，不猜測或編造。

所有真實網路資料只傳給 MPV Adapter。ShadowTimeline 工廠只收 duration／title，只有固定 Bundle 黑片 URL。`tvos/project.yml` 明確引用五個 Swift 檔及 `Media/black.mp4` 單一資源，黑片進入正式 Bundle 根目錄，工廠同時支援實驗的 Media/black.mp4 與正式根目錄 black.mp4。原測試影片仍在正式 Bundle Media 目錄，沒有移動／複製或重建影片。

Adapter 中原有 TVMediaTrack／TVTrace 替身移到新的實驗專用 ShellCompatibility.swift；正式 App 引用其原有值型別與診斷。正式工程排除實驗 main.m、Compatibility、生成工具、Results，沒有額外 App Entry，也沒有第二套 MPV Core 實作。實驗工程亦重新生成以納入拆出的 compatibility 檔，未建置或啟動實驗 App。

### Session／生命週期設計（靜態檢查，未 runtime 驗收）

- Original prepare 只在 Original 分支執行；Shell 分支只建立自己的 Adapter。Router 保留的 Original controller 未 attach 時沒有 MPV Core。每次建立新 Shell 前先 stop 舊 Shell；UIKit teardown 只對當時的 controller instance 操作。
- 有活動 presentation／dismiss 動畫時，新請求先排隊並停止舊引擎，關閉舊 cover；等 onDismiss 後才 prepare／建立新 Session，避免舊 Original onDisappear 停掉新 Core。排隊的新請求為 latest-wins；各關閉回呼以 UUID 排除過時 Session。
- Shell 的 Back／Menu／AVKit dismissal 經可選回呼交給 Router；獨立實驗無回呼時仍自行 dismiss。Representable dismantle 亦執行冪等 stop。只有真正移除／dismiss 才觸發 viewDidDisappear 清理，不能因暫時呈現選單而停掉媒體。
- VOD EOF：Shell 透過可選 onPlaybackEnded 回呼，Original 由 Router view 的可取消 0.5 秒工作讀取真實 MPV EOF；停止後返回原頁。不改 MPV keep-open 或 Core 設定，不自動播放下一集。Live 不依 VOD EOF 自動關閉。
- scenePhase background 丟棄排隊請求、清理 Shell Bridge／Task、停止 Core、關閉 cover；Root 只在 active 接受開片，忽略進背景後才完成的解析結果；前景不自動開片。沒有雙引擎同播的設計路徑，但實際時序／焦點恢復仍待驗證。
- 清理順序維持 Bridge／Observer／Task → MPV terminate_destroy → Metal View 移除 → Shadow item 清理，原 core 對 CAMetalLayer 的持有順序不變。

### 檔案清單

新增：

- `tvos/KazumiTVMPVProbe/Application/TVPlayerPresentationRouter.swift`
- `experiments/AVKitShellProbe/Sources/ShellCompatibility.swift`（只供實驗）

本輪修改：

- `tvos/KazumiTVMPVProbe/Application/TVApplication.swift`：Root cover／設定選擇器／工具播放入口。
- `Application/TVSourceViews.swift`：播放請求補 seriesTitle。
- `TVPlaybackRequest.swift`：完整資料欄位與 MPV transport copy。
- `TVPlayerView.swift`：僅 PlaybackHome 的回呼及停用閒置生命週期操作，沒有改 Original 控制 UI。
- `tvos/project.yml`：明確引用 Shell 元件及黑片；SDK 最低版本、套件、Bundle ID、Team、Signing／Entitlements 設定不變。
- 實驗 `Sources/ShellFeaturePlayer.swift`：容器關閉／EOF 回呼、清理 callback、真正 dismiss 的判斷。
- 實驗 `Sources/ShellMPVAdapter.swift`：移出實驗替身，MPV 初始化邏輯不變。
- 實驗 `Sources/ShellPlaybackRequest.swift`：從完整 App request 保留 metadata／Live／Cookie。
- 實驗 `Sources/ShadowTimeline.swift`：固定黑片的兩種 Bundle 路徑。
- `tvos/README.md`、本文件、實驗 README 的 B3.1 說明。

`PlaybackMVP.swift` 的 41 行 diff 是本輪開始前已存在的 B1/B2 接口，**本輪未修改**。未修改 iOS/Catalyst、MPVEngine／渲染、套件版本或其他 clone。

### 最終編譯結果

| 項目 | 結果 | 範圍 |
|---|---|---|
| XcodeGen 正式工程 | 成功 | `b3-1-xcodegen.txt` |
| Simulator SDK arm64 | **BUILD SUCCEEDED** | `b3-1-simulator-build.txt`，沒有安裝／啟動。 |
| generic tvOS Device SDK arm64 | **BUILD SUCCEEDED** | `b3-1-device-build.txt`，CODE_SIGNING_ALLOWED=NO，非真機部署。 |
| Bundle／資源靜態檢查 | 通過 | 兩個成品 ID 均 dev.azhu.kazumi.tv.mpvprobe，平台分別 AppleTVSimulator／AppleTVOS，最低 tvOS 26.0；黑片 hash 符合來源、原測試片存在。 |
| 播放／返回／字幕／Focus／無雙 Core | **未測** | 不以編譯成功推導實際播放成功。 |
| Native Scrubber 2→8／8→4 | **BLOCKED 歷史保留** | 未進行 Remote／觸控。 |

所有本輪編譯及靜態證據位於 `tvos/.validation/b3-1-*`；[bundle-check.json](.validation/b3-1-bundle-check.json) 記錄實際成品平台／資源、原 Team、兩個實驗檔排除及 MPVKit／Fuzi pin。既有未跟蹤檔案並未當作空工作區覆寫。

實際命令（repo root）：

```sh
xcodegen generate --spec tvos/project.yml --project tvos
xcodegen generate --spec experiments/AVKitShellProbe/project.yml --project experiments/AVKitShellProbe
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-1-simulator \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -configuration Debug -destination 'generic/platform=tvOS' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-1-device \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

生命週期靜態審查修正後兩個 SDK 均再編譯成功；本輪沒有執行 simctl install／launch、CUA、Remote、網路播放或真機部署。git diff --check 及未跟蹤 Swift 檔 whitespace 檢查另行執行。

### 待驗證與已知限制

預設仍為 Original。Shell 標為 Experimental，待允許操作時驗證：切換設定後各開一次本地片、集數進出、背景／前景、EOF 返回、切換來源、選單與 Live fallback，以及實際 Core／Layer 釋放。兩個 presentation 都維持 MPV 唯一播放引擎；沒有改為 AVPlayer 備援。

Now Playing 完整隔離仍無 tvOS 公開停用 API，未解決／未宣稱解決；PiP／AirPlay 不支持。B1 的原生 KVO origin 限制、B2 的未知時長／長片／HLS runtime 待驗證事項仍適用。未進一步重構 MPV，未 Commit／Push；本輪完成後等待使用者下一步。

## B3.2 — Dual Player Runtime Acceptance（2026-12-03）

**結論：部分基本操作通過，有失敗項，尚不具備將 AVKit Shell 切成正式預設的條件。** 此輪使用正式 B3.1 App 的既有 Simulator 成品，沒有重編譯或修改程式。只新增驗收證據及更新本文件／README。音訊聽證不以 AudioUnit 初始化代替；精準觸控 Scrubber 仍 BLOCKED。

### 環境、工作區與執行方式

工作目錄 `/Users/azhu/Developer/Kazumi-Swift-tvOS`，分支維持 `feature/tvos-phase0-mpv-validation`。開始前 git status／diff 已確認 B3.1 的未提交及未跟蹤檔案並保留。來源 SHA256 前後比對無變更（含所有 tvOS／實驗 Swift 及 project.yml），詳見 `.validation/b3-2/source-hashes.json`、`observations.json`。沒有操作另一個 clone，沒有重設工作區、Commit／Push。

Apple TV 4K（4th generation）Simulator、tvOS 27.2，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B`。安裝 B3.1 `DerivedData-b3-1-simulator/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app`，Bundle ID 不變。PID 15749；回前景沿用同一 PID。所有影片測試均為 Bundle 內原有 12 秒 phase1-test.mp4，未重建影片。首頁載入 Bangumi 資料不算網路影片播放。

透過 Device Hub 的 Remote 方向／確認／Play/Pause／Back／Home 按鈕操作。沒有直接呼叫 Bridge、Surface Seek、`--b1-checks` 或自測參數。測試初始保存的使用者偏好為 Shell，先透過 UI 選 Original；完成時恢復初始 Shell 偏好，沒有改產品的預設 Original。最後停在 Developer Tools，沒有活動 Core。

### Phase 1 — Original 回歸

| 測試 | 結果 | 實際證據／邊界 |
|---|---|---|
| 單次開啟本地 MP4、實際畫面 | PASS | 測試圖案／frame counter，MPV time 0.6→11.6，duration=12，gpu-next／audiounit。不是僅 Core 初始化。 |
| Pause／Resume | PASS | Remote Play/Pause 後 time=6.633、pause=true 多筆保持；恢復後 time=0.2→1.2…、pause=false（中間執行回退）。 |
| Seek | PASS | 遙控器操作後 `CONTROL seek -10`，6.633→片頭附近，接續 `CONTROL toggle-pause` 恢復。不是 Native Scrubber 驗收。 |
| Back 返回操作來源頁 | PASS | Stopped／播放頁可 Back 回 Developer Tools；實測來源頁為工具頁。 |
| Back 返回集數頁 | NOT TESTED | 本輪未從規則解析的集數頁開片，不將工具頁返回當成集數頁 PASS。 |
| 資源釋放 | PASS | 每個 Original Core 都有 DESTROYED，對應 MoltenVK GPU 0 MB；精確 layer 物件 deinit 沒有獨立 instrumentation。 |
| 開片轉場快速連按確認 | FAIL | 兩次相似的快速 Return 輸入後，首幀等效事件後即 destroy，仍顯示 Stopped／0:00 的播放頁；單次開片則可正常播放。停止此快速輸入案例，未修程式。 |

因此只能說 Original 的普通操作有 PASS，不能說 Router 整合完全無退化。初始快速輸入包含轉場期間的確認，不能精確證明第二次事件是「再次開片」或「播放器內確認」；實際異常可見，根因尚未確認。

### Phase 2 — AVKit Shell

| 測試 | 結果 | 實際證據／邊界 |
|---|---|---|
| 正常進入 Shell、MPV 真實畫面 | PASS | 選 Shell 後本地測試圖案可見、MPV time-pos 前進、FIRST_FRAME_EQUIVALENT。 |
| AVKit 原生控制列在影片上方 | PASS | Native transport／scrubber、speed／audio adjustments 按鈕與 MPV 畫面同時顯示，見 shot-10／12／13。 |
| AVKit Pause → MPV | PASS | 15:07:33.332 rate 1→0；`BRIDGE set-pause=true`；MPV=0.933、Shadow=0.774、pause=1 多筆保持。 |
| AVKit Play → MPV、時間前進 | PASS | 15:08:09.563 外部 rate 0→1，MPV set-pause=false；15:08:12.468 MPV=3.833／Shadow=3.678、rate=1。 |
| MPV → Shadow 普通時鐘／暫停 | PASS | Bridge STATE 顯示實際 MPV／Shadow 時間與 rate；暫停不前進，普通播放差約 0.16–0.19 秒。未做長片漂移。 |
| 1× 普通播放 | PASS | 正常速率下實際進度與 Shadow rate=1；不等於驗證三種速率都成功。 |
| 原生 1.5× 選擇流程 | FAIL | paused 時 Up→Speed→確認開啟選單，可見 0.5／1／1.5／2；Down→確認嘗試 1.5 後變成播放，Shadow rate=1，沒有 MPV speed=1.5 的命令或讀值證據。目標未達，停止該項；不能把選單存在當成變速成功。 |
| 原生 2× | NOT TESTED | 1.5× 流程失敗後未反覆選速。 |
| Native 導航 Seek 與 time-pos／ACK | NOT TESTED | 曾用方向／確認嘗試導航，但沒有取得 Native Delegate commit／SEEK request／ACK，只有恢復播放；不能給 Seek PASS，也不能把未確認的 commit 當引擎 Seek FAIL。 |
| 預期 MPV 音軌／字幕選單可達性 | FAIL | Up→Right→確認後看到的是 AVKit「Audio Adjustments → Reduce Loud Sounds」，未找到預期 Audio／Subtitles 自訂入口。停止此選單案例；這個系統項不能當成 MPV 音軌控制。 |
| 多音軌／字幕切換、字幕 Off | NOT TESTED | 沒有可達的 MPV 選單，且 fixture 只有一條音軌、無字幕；未執行切換。 |
| Back 關閉 Shell | PASS | paused 時 Back 關閉 cover 回工具頁，15:11:28 有 Bridge 清理、Core destroy、view detach 順序。 |
| 標題資訊 | FAIL | 此次可見原生控制列沒有呈現預期番劇／集數標題；不可因 metadata 已寫入便當 UI PASS。 |

### Phase 3 — Router／Session

| 測試 | 結果 | 邊界 |
|---|---|---|
| Original → Shell | PASS | 先停止 Original，再 UI 選 Shell 開片，有 Shell Bridge／Shadow 與實際圖案。 |
| Shell → Original | PASS | Shell 已清理後切 Original，看到 frame 024／0.80 秒，之後關閉；沒有 Shell 僵死畫面。 |
| 快速連續開不同集數 | NOT TESTED | 沒有不同集數資料；前述同一本地片快速確認失敗，未再擴大。 |
| 換來源 | NOT TESTED | 沒有進行規則／遠端來源播放。 |
| 普通 EOF 返回工具頁 | PASS | Original 與 Shell 均有完整約 12 秒進度、decoder EOF 日誌及隨後返回／銷毀。MPV eof-reached flag 在清理前沒有獨立取樣，不宣稱已有該 flag 的完整時序。 |
| 本輪觀察不到兩個同播 Core | PASS | 日誌逐事件計算：11 create／11 destroy，活動峰值 1，結束 0。僅限本輪，非快速不同集數競態的證明。 |
| 舊 Session 絕不停止新 Session | NOT TESTED | 普通切換可用；快速確認的 Stopped 根因未定位，不能給完整保證。 |

### Phase 4 — Lifecycle

| 測試 | 結果 | 實際證據／邊界 |
|---|---|---|
| Shell 播放中進背景 | PASS | Home 後系統首頁可見，time 約 1.3 秒時先 Pause，15:10:37 清理 Bridge 與 MPV，非 EOF。 |
| 回前景不自動建 Core | PASS | simctl launch 回到同一 PID 的 Developer Tools，未新增 Core，見 shot-16。 |
| 前景後再開片 | PASS | 主動確認後新的 Shell Core 出圖，可 Pause，再 Back 關閉。 |
| 重複開啟／關閉 | PASS | 本輪有多次普通 Original／Shell 開閉；所有建立／銷毀及 Bridge 計數平衡。不是壓力測試；快速確認異常另列 FAIL。 |
| Observer／Timer／Bridge 清理 | PASS | 6 次 Bridge created、6 次 CLEANUP／deinit，CLEANUP observations=0 timer=0 pending=0。 |
| MPV／Metal VO 清理順序 | PASS | Core DESTROYED 後才出現 Adapter view detach 日誌，MoltenVK GPU 0 MB；CAMetalLayer 物件的實際 dealloc 未單獨測量。 |
| Original 播放中背景／回前景 | NOT TESTED | 背景情境本輪只驗 Shell。 |

### Phase 5／6 與音訊

| 測試 | 結果 | 原因 |
|---|---|---|
| 遠端 HLS VOD | NOT TESTED | 前面已有 FAIL，按門檻不進行。 |
| HTTP Headers／Cookie | NOT TESTED | 沒有網路媒體請求，未暴露或記錄憑證。 |
| Buffering | NOT TESTED | 未注入緩衝，不將本地 Loading 當 Buffering PASS。 |
| 多音軌／字幕進階切換 | NOT TESTED | 前置選單失敗／沒有多軌 fixture，未換測試媒體。 |
| Live／Unknown Duration | NOT TESTED | 沒有提供或猜測 isLive。 |
| 錯誤恢復 | NOT TESTED | 沒有注入錯誤或測 Restore Controls。 |
| 真實 Siri Remote 2→8 | BLOCKED | 現有 Device Hub 只有按鈕，無已驗證的真實觸控入口；未用程式 Seek／±10 秒代替，延續 B1.1。 |
| 真實 Siri Remote 8→4 | BLOCKED | 同一工具限制。 |
| 精準 Scrubber 後 pause 保留 | BLOCKED | 沒有對應觸控 commit、generation／ACK，不能推導 PASS。 |
| 聲音人工聽證 | BLOCKED | 工具無可聽證輸出；AO 48000Hz stereo 只證明輸出路徑建立。 |

### 原始證據與限制

全部在 `.validation/b3-2/`：

- [runtime-snapshot.txt](.validation/b3-2/runtime-snapshot.txt)：完成測試時凍結的原始本地日誌副本，原 console 輸出亦保留在 runtime.txt。包含 MPV 首幀、time／duration／pause、Shadow time／rate、EOF、清理；原程式**沒有**輸出每次 MPV speed readback／Core UUID／stop caller，因此此輪不能憑空補足它們。未出現 Seek generation／ACK，`observations.json` 的 nativeSeekRequests 為空。
- [key-events.txt](.validation/b3-2/key-events.txt)：對原始日誌行號的關鍵事件索引。
- [observations.json](.validation/b3-2/observations.json)：Core 計數、Bridge 計數、無來源修改、恢復的使用者偏好、沒有 speed=1.5／2 命令證據。
- [screenshots.json](.validation/b3-2/screenshots.json)：19 張 Device Hub Screenshot 原圖與桌面來源名稱／時間對照，未合成或修改。
- [shot-02.png](.validation/b3-2/shot-02.png)／[shot-04.png](.validation/b3-2/shot-04.png)：Original Stopped 問題；[shot-06.png](.validation/b3-2/shot-06.png)：Original paused 6.63；[shot-07.png](.validation/b3-2/shot-07.png)：Seek 後片頭與恢復。
- [shot-10.png](.validation/b3-2/shot-10.png)：Shell 圖案＋原生控制；[shot-12.png](.validation/b3-2/shot-12.png)：實際 Audio Adjustments；[shot-15.png](.validation/b3-2/shot-15.png)／[shot-16.png](.validation/b3-2/shot-16.png)：背景系統畫面與回前景；[shot-17.png](.validation/b3-2/shot-17.png)：切回 Original 的真實畫面。

圖片可能捕捉轉場中畫面（例如選單仍疊在影片上），不是每張都能當 settled state。日誌 stdout 的 MPV 行沒有 wall-clock prefix，Bridge NSLog 有時間；因此不可虛構快速確認案例的精確毫秒或 session ID。raw log 掃描沒有 Authorization／Cookie／Bearer header 行；只播放 Bundle 影片，未輸出敏感 Headers。

代表性原始值：

```text
Original: CONTROL toggle-pause
STATE time=6.633333333333334 duration=12.0 paused=true vo=gpu-next ao=audiounit
Original: CONTROL seek -10
Original: CONTROL toggle-pause
STATE time=0.2 duration=12.0 paused=false
15:07:42.468 B1 STATE mpv=0.933 shadow=0.774 drift=-0.159 ... pause=1 ... rate=0
15:08:09.563 B1 RATE source=external old=0 new=1 mpvTime=0.933 mpvPause=1
15:08:12.468 B1 STATE mpv=3.833 shadow=3.678 ... pause=0 ... rate=1
15:10:37.821 B1 CLEANUP observations=0 timer=0 pending=0
15:10:37.822 B1 BRIDGE deinit
Destroyed VkPhysicalDevice ... with 0 MB of GPU memory still allocated
MPV_PLAYBACK DESTROYED core; Metal layer may now detach
15:10:37.827 B0 MPV stopped and core destroyed before render view detached
15:10:37.836 B2 shell stopped; task/observers/core/layer released in order
```

### 問題、最小重現與修復建議（僅建議，未修改）

1. **快速確認後 Stopped**：Developer Tools 選 Original，對「播放本地測試影片」確認後，在 cover 轉場尚未穩定時再次確認；可見首幀後快速 destroy／Stopped。先為 Router open／dismiss／onDismiss、Original onDisappear 加入 Session UUID 與 stop reason 的脫敏診斷，確認第二次輸入實際命中哪個 action。之後只在確認競態來源後修正 presentation／dismiss ownership 或轉場輸入門控，不重寫 MPV，也不直接把任意 delay 當修復。
2. **1.5× 選擇未達目標**：Shell 開本地片並暫停，Up→speed→確認，Down→確認嘗試 1.5×；結果恢復 1×，沒有 MPV speed 命令。`ShellFeaturePlayer.update` 在每次狀態回呼以 MPV 值呼叫 selectSpeed，而 Bridge 只觀察 Shadow rate/defaultRate；可能在 native selection 尚未轉成 rate 前被回寫。這是待驗證假設，不是已證實根因。建議記錄 selectedSpeed／defaultRate／rate 事件與 MPV speed readback，針對明確的 native 選速意圖建立 transaction，避免在未確認時回寫覆蓋。
3. **MPV 自訂選單不可見／不可達**：Shell paused，Up→Right→確認，只見 Reduce Loud Sounds。檢查 `transportBarCustomMenuItems` 在主執行緒的實際元素、可視 image／identifier、track-list 更新時機與焦點入口，為 MPV 菜單提供明確可視標識；不要把系統 Shadow audio adjustments 當成 MPV 效果。fixture 無字幕不代表不需要 Off／空狀態入口。根因仍須帶最小診斷定位。
4. **標題未見**：metadata 建立不等於 title UI 已開啟；檢查公開 transportBarIncludesTitleView 設定與 item metadata 是否在 replacement 後保留。沒有因此修改本輪 App。

本輪只記錄／提出方案，沒有新增功能、重構或為 PASS 改程式。上述 FAIL 加上進階項未測及原生觸控 BLOCKED，**不應切換正式預設**。下一輪應先修復並重驗這些局部問題，再開放 Phase 5；Now Playing／PiP／AirPlay 保持原限制。

實際執行：git status／diff、來源 hash、simctl list devices booted；simctl install 正式既有成品；`simctl launch --terminate-running-process --console ... dev.azhu.kazumi.tv.mpvprobe` 保存 runtime；Home 背景後以不帶 terminate 的 simctl launch 帶回同一 process；CUA Remote／Screenshot；唯讀來源檢查及 Python 日誌／截圖索引。沒有重新生成／編譯、沒有網路影片播放、沒有直接呼叫 Bridge、沒有真機部署，未 Commit／Push。


## B3.3 — Targeted Runtime Bugfix (2026-12-03)

### 範圍與基線

在 `feature/tvos-phase0-mpv-validation` 上延續現有 dirty/untracked 工作；未 reset/clean/stash/checkout、未 Commit/Push。先閱讀 git status/diff/stat、未追蹤來源、B3.2 證據及 Router／Original／Shell 實作，建立問題與程式位置對照後，先加診斷重現 Original，再修改行為。沒有更動 `tvos/project.yml`、依賴、Bundle ID、Team、Signing、iOS/Catalyst 或另一份 KazumiTV clone。本輪新增程式診斷不含媒體 URL、Cookie 或 Headers；新 runtime 擷取檔中的既有 libmpv URL 另行脫敏。

### 問題與修復

| 問題／原始重現 | 根因與程式位置 | 修改與差異 | Runtime 結果 |
|---|---|---|---|
| Original 本地影片轉場期間連按兩次確認 → Stopped | `TVPlayerPresentationRouter.open` 把第二次相同請求當成換片，呼叫 dismiss；`didDismiss` 準備下一場後，舊 `TVPlayerView.onDisappear` 仍操作共用 controller，清掉新 prepare。不是推測第二次確認的用途：診斷記錄確實有兩次 open。 | 相同已準備請求以 Equatable 比較忽略重複開啟；每個 presentation 持有自己的 Original controller。onDismiss 不再無條件 stop；沒有待關閉場次時忽略 stale callback。stop 對已清理的 controller 冪等，避免舊 View 再解除新音訊 session。 | PASS：修復前重現，修復後兩次快速確認均持續播放；最後一次播至 EOF 自動返回。 |
| AVKit 選 1.5× 後回到 1× | `ShellFeaturePlayer.update` 每次輪詢依舊 MPV 值呼叫 selectSpeed，可能覆蓋原生選速；Bridge 又將非零 rate（包括 Play）當成速度。 | 只有 MPV 實際速度改變才更新 native 選取。依 AVKit 公開契約，defaultRate KVO 表達速度；rate 只處理 Play/Pause。Speed transaction UUID → MPV set speed → 即時 readback → native 確認，programMutation 保留防回授。 | PASS：原生 1→1.5→2→1，選單勾選、MPV readback 與時間增長一致；暫停選速保留 pause。 |
| 使用者只找到系統 Audio Adjustments | 原先兩個沒有 image/identifier 的頂層 UIMenu 缺少可辨識入口。B3.2 無法證明它們完全未註冊；不能將 Apple 系統音訊調整當作 MPV 軌道。 | 合併為帶 captions.bubble image、固定 identifier 的「Kazumi MPV Tracks」，巢狀 Audio Tracks／Subtitle Tracks；保留選取勾選、Off 與無替代軌道提示，主執行緒註冊與 action 日誌。 | PASS：新入口、Audio Track 1 勾選、Subtitle Off 顯示及 Off action→MPV 命令。多軌切換 NOT TESTED，見限制。 |
| 原生列無番劇／集數 | Shadow metadata 沒有 extendedLanguageTag，亦只合併成一個 title，沒有獨立集數 subtitle。只打開 transportBarIncludesTitleView 仍未顯示，已實際對照。 | `ShadowTimeline` 的 commonIdentifierTitle 與 iTunesMetadataTrackSubTitle 都加 language=und；顯式開啟 title view。每個新 item 在 install 前設 metadata。 | PASS：最終版實際顯示「学生会也有洞！」與 01，下一集顯示 02。 |

Original 診斷檔 `diagnostic-runtime-restored.txt` 的關鍵順序：15:38:31.718 open #1 → 31.818 open #2/dismiss/stop hasCore=true → 32.887 新 request/session prepare → 舊 onDisappear 用新 session ID stop hasCore=false，清掉剛準備的 request。修復後 `fix-runtime.txt` 的 15:40:40.568 與最終版 15:48:17.209 均記錄 duplicate ignored，同一場不再重建。

### 公開 API 依據

本機 tvOS 27.2 `AVPlayerViewController.h`：speeds/selectedSpeed/selectSpeed 為 tvOS 16+，transportBarIncludesTitleView/transportBarCustomMenuItems 為 tvOS 15+。selectedSpeed 的公開說明明確指出它與 AVPlayer.defaultRate 相互反映；本輪實際接到 native-defaultRate KVO，不依賴未收到的 selectedSpeed KVO，也不靠延時窗猜來源。

[Apple tvOS playback customization](https://developer.apple.com/documentation/avkit/customizing-the-tvos-playback-experience) 說明標題與集數使用 commonIdentifierTitle/iTunesMetadataTrackSubTitle，範例使用 extendedLanguageTag=und。[AVPlayerViewController](https://developer.apple.com/documentation/avkit/avplayerviewcontroller) 為所用公開原生控制 API 入口。未使用私有 hierarchy、selector 或 swizzling。

### Runtime 驗收與證據

裝置：Apple TV 4K (4th generation) Simulator，tvOS 27.2，arm64。透過 Device Hub 的實際 Remote 按鍵操作，沒有呼叫測試 Bridge 代替 UI。先使用既有 12 秒本地 MP4，再依使用者授權播放 giriGiriLove 2.6《学生会也有洞！》cht 01／02。

| 項目 | 結果 | 證據／範圍 |
|---|---|---|
| Original 快速確認 | PASS | 同一 session duplicate ignored、真實色條畫面及持續 time-pos，最終 EOF 返回 |
| Original Pause／向後 Seek／Back | PASS | 實際 Remote：7.3 秒暫停、向後跳至 0、Back 返回 Developer Tools；不是精確 Native Scrubber |
| Shell 本地及 giriGiriLove 畫面 | PASS | MPV FIRST_FRAME_EQUIVALENT、gpu-next/audiounit 與實際影片畫面；Shadow 僅 local black composition |
| 原生 1→1.5、1.5→2、2→1 | PASS | 三個 transaction readback=1.50/2.00/1.00，加實際選單勾選截圖 |
| 暫停選速 | PASS | 1→1.5 transaction pause=1，之後 time-pos 保持 13.827、Shadow rate=0 |
| 播放選速 | PASS | 1.5→2→1 在 pause=0；時間增長見下表 |
| Play/Pause 與速度分離 | PASS | Remote Pause/Resume 沒有額外 speed transaction；1.5× 恢復仍為 1.5 |
| MPV 主動選速反映 native | NOT TESTED | 只測 native 操作及 MPV readback 回寫；獨立 MPV-menu 主動變速未另操作 |
| MPV Tracks 入口／目前音軌 | PASS | Kazumi MPV Tracks → Audio Tracks → ✓ Track 1，與系統 Reduce Loud Sounds 為不同按鈕 |
| Subtitle Off | PASS | 真實 UI action subtitles-off → MPV CONTROL track type=sub selected=-1 |
| 更換不同音軌／字幕 | NOT TESTED | 本地及 giri 媒體只有 1 音軌、0 獨立字幕；不能以 Off 或勾選單軌冒充切換成功。未建立或打包新 fixture |
| 原生番劇／集數標題 | PASS | 最終版 01／02 的實際截圖，metadataCount=2 language=und |
| Original ↔ Shell | PASS | 兩方向正常進入；原 Core 先 destroyed，新場才 initialized |
| Original／Shell EOF | PASS | 本地 12 秒自然 EOF，兩者都返回 Developer Tools；最後 Shell commands=0，非程式 seek 模擬 EOF |
| Back 返回選集 | PASS | giri 影片 Back 返回原選集，01/02 選取狀態保留 |
| Shell 背景／前景／再開 | PASS | 15:46:37 背景 cleanup/deinit/destroyed；15:46:45 同 PID 回前景未自動建 core；之後開 02 建新場 |
| Core 生命週期 | PASS（已測場景） | fix-runtime: 2 created/2 destroyed；final-runtime: 4/4；每份紀錄推算同時存活峰值 1 |
| 快速更換不同請求／來源競態 | NOT TESTED | 本輪修復相同請求重入；不同影片在返回後重開，沒有重新做大規模競態測試 |
| Native 精確 Scrubber 2→8、8→4 | BLOCKED | 保留 B1.1 歷史，未操作或以程式 seek 替代 |
| 音訊人工聽證／Apple TV 真機 | NOT TESTED | audiounit、MPV audio playing 只證明輸出狀態，不代表已人工聽到 |

速度時間證據（排除暫停／seeking／buffering，相鄰 MPV readback 對 systemUptime）：

| MPV speed | MPV time-pos | 經過秒數 | 實際媒體秒／秒 |
|---|---|---|---|
| 1 | 2.065 → 4.067 | 2.000 | 1.001 |
| 1.5 | 14.619 → 17.622 | 2.000 | 1.502 |
| 2 | 42.480 → 46.484 | 2.001 | 2.001 |
| 回到 1 | 65.462 → 67.464 | 2.000 | 1.001 |

完整抽樣在 `.validation/b3-3/speed-evidence.json`。播放真實 HLS 只作本輪功能驗證，沒有擴大重新測全部來源、Headers/Cookie 或 Live。

### 修改檔案（本輪增量）

- `tvos/KazumiTVMPVProbe/Application/TVPlayerPresentationRouter.swift`：request/session UUID、open/dismiss/EOF 診斷、相同請求去重、Original controller 的 session ownership、onDismiss 清理責任。
- `tvos/KazumiTVMPVProbe/Application/TVApplication.swift`：scenePhase 診斷。
- `tvos/KazumiTVMPVProbe/TVPlaybackRequest.swift`：Equatable，供完整準備請求比較；不輸出 URL/Headers。
- `tvos/KazumiTVMPVProbe/TVPlayerView.swift`：Original onDisappear stop reason。
- `tvos/KazumiTVMPVProbe/PlaybackMVP.swift`：stop/session 診斷及冪等 stop；初始化、Metal/Vulkan/MoltenVK 選項與渲染邏輯不變。
- `experiments/AVKitShellProbe/Sources/AVKitMPVBridge.swift`：速度事件來源分離、transaction/readback、MPV speed/單調時鐘診斷。
- `experiments/AVKitShellProbe/Sources/ShellFeaturePlayer.swift`：只在 MPV 變速後更新選速、明確 Tracks 選單、標題 view。
- `experiments/AVKitShellProbe/Sources/ShadowTimeline.swift`：標題／集數及 und 語言 metadata。
- `tvos/README.md`、本記錄與 `.validation/b3-3/` 的本輪日誌／截圖。舊 B3.1/B3.2 檔案保留。

### 編譯與執行命令

未改 XcodeGen 配置，故本輪不需重新生成。

```sh
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-1-simulator \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-1-device \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcrun simctl install 594537D4-94B9-4AD8-90E3-38BAD9651D5B \
  tvos/.validation/DerivedData-b3-1-simulator/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app
xcrun simctl launch --terminate-running-process --console \
  594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
# Home 背景後，以不終止原程序的 launch 返回前景：
xcrun simctl launch 594537D4-94B9-4AD8-90E3-38BAD9651D5B dev.azhu.kazumi.tv.mpvprobe
git diff --check
git status --short --branch
```

最終 `final-build-simulator.txt` 與 `final-build-device.txt` 都是 **BUILD SUCCEEDED**。這是未簽署 SDK 編譯，不是真機部署驗收。修復前診斷編譯與第一次修復編譯另存 diagnostic-build/fix-build-*，沒有以編譯代替 Runtime。

證據目錄：`.validation/b3-3/`；`runtime-evidence.txt` 為脫敏關鍵事件索引；`diagnostic-runtime-restored.txt` 保留修復前重現，`fix-runtime.txt` 記錄速度/Tracks 操作，`final-runtime.txt` 記錄 metadata、前後景、最終快速確認與 EOF；`source-hashes.json` 對應最終已編譯原始碼。

截圖：`original-rapid-confirm.png`、`mpv-tracks-menu.png`、`native-speed-1_5.png`、`native-speed-2.png`、`native-speed-1.png`、`subtitle-off-menu.png`、`native-series-title.png`、`native-episode-02.png`，都由 Simulator Device Hub Screenshot 保存，非合成圖。

### 操作事故與剩餘事項

診斷準備時在設定轉場未穩定便確認，誤進來源頁移除 aafun 1.2。已向使用者說明；從原官方規則庫取回同名 1.2 JSON，恢復至 App 的原清單第 2 項，其餘 16 項保留。容器偏好檔與實際設定頁都確認回到 17 項，來源頁亦再次看見 aafun。未把這次誤操作算入播放器結果。

尚不能切 Shell 為正式預設：精確 Remote 觸控 Scrubber 仍 BLOCKED，多音軌／真字幕切換、人工聽證與真機待驗收。Now Playing 隔離、PiP、AirPlay 原有限制不變。下一步應以可控多軌字幕 fixture 與實體 Siri Remote 做剩餘針對驗收，不擴大重寫核心或替換 MPV。本輪停止於 B3.3。
