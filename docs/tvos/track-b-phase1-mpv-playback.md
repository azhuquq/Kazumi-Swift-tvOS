# Track B Phase 1：播放器功能開發紀錄

日期：2026-12-02；分支 `feature/tvos-phase0-mpv-validation`。保留所有上一階段檔案，沒有 Commit／Push，也沒有修改 iOS／Catalyst。

## 功能實作

- `tvos/project.yml`：明確排除 source 自動掃描的 Resources，再以 folder reference 加入 resources build phase。App 顯示名稱為 Kazumi TV，原有 Bundle Identifier 不變。
- `tvos/KazumiTVMPVProbe/Resources/phase1-test.mp4`：既有原創 12 秒 720p30 H.264／AAC，這次策略調整後未重新生成。
- `PlaybackMVP.swift`：`TVMPVPlaybackController` 管理 MPV、指令、事件、狀態與銷毀；`PlaybackMetalView` 提供無 UIView delegate 的獨立 CAMetalLayer。VO 使用 gpu-next / Vulkan / MoltenVK；AO 使用 audiounit；Simulator 使用軟解，device 預留 VideoToolbox。
- `TVPlaybackRequest.swift`：URL、HTTP Headers、Title、Episode Name、Start Position，與 resolver／WebKit 完全無關。
- `TVPlayerView.swift`：首頁、本地播放、網路 URL 輸入、全屏影片、時間／時長、狀態、播放暫停、Seek、Back；離開播放頁／退背景停止音訊並銷毀核心。
- `MPVProbeApp.swift`：啟動進入播放器首頁；上一階段 null-output 核心檢查留在 diagnostics，不當作正式播放配置。
- `tvos/README.md`：使用方式與手動驗證。

在 gpu-next 路徑由 MPV 自己管理 VO，未另外建立 `mpv_render_context`。CAMetalLayer 保持強引用直到 `mpv_terminate_destroy` 返回，再釋放；銷毀前取消事件 timer。HTTP(S) loadfile 使用完整 URL，本地使用 file path。Headers 使用 MPV NODE_ARRAY 而非逗號拼接，避免破壞 header 值；起播位置在載入前設定。

## missing fixture

歷史 log 為 `MPV_PLAYBACK FAILED missing fixture`。歷史生成專案與 build product 後來已含 root 下 MP4，不能僅靠這個 log 斷定原始碼設定是唯一原因；生成資源／舊 App 安裝時序也可能相關。

本輪改為明確且對稱的配置：`Resources` folder reference → App Bundle 的 `Resources/phase1-test.mp4` → `Bundle.main.url(..., subdirectory: "Resources")`。已檢查生成專案中的 PBXResourcesBuildPhase／folder path；仍須最終 build/install 驗證，不能稱為已證明播放成功。

## 執行與驗證

實際執行：`git status --short --branch`、讀取現有 source／報告、`xcodegen generate --spec tvos/project.yml --project tvos`、`xcrun swiftc -frontend -parse` 四個 App Swift 檔、資源階段檢查、`git diff --check` 與 `git diff --exit-code -- ios`。

| 項目 | 結果 |
|---|---|
| 分支、上一輪檔案保留 | 已確認，未 reset／clean／stash |
| XcodeGen 生成 | 通過 |
| 最終 Swift syntax parse | 通過；不是 typecheck 或完整 build |
| 調整前 Simulator／device SDK build | 通過，見原本 phase1-build 日誌 |
| 最終版編譯及重裝 | Blocked：自動核准審查用量限制 |
| 實際畫面、AAC 聲音、VO／AO readback | Pending；沒有可宣稱通過的最終執行紀錄 |
| Play/Pause、Seek、Back、退出無聲 | 已實作，手動執行待驗證 |
| HTTP／HTTPS MP4、HLS | 已接受 URL／headers，未執行驗證 |
| Apple TV 真機 | Pending；沒有可用實體裝置 |

先前嘗試的 `xcodebuild test` 未執行：自動核准回覆「You’ve hit your usage limit」，並明示 review failure 而非安全性判定；未繞過或持續重試。本次策略調整後停止自動化測試擴充，保留已存在的 UITest 原始碼及配置，不把它們列為通過。

## 日誌與限制

- `tvos/.validation/phase1-runtime.log`：完整 missing fixture／三輪 self-test 失敗紀錄。
- `tvos/.validation/phase1-build-simulator.log`：早期編譯紀錄。
- `tvos/.validation/phase1-build-simulator-final.log`、`phase1-build-device-final.log`：調整 request／資源配置之前的成功編譯。
- `tvos/.validation/media-generator-build.log`、`media-generator-run.log`：既有 AVFoundation 原創媒體生成紀錄。本機無 ffmpeg，未安裝任何軟體。

上述 `.validation/` 均為本機生成證據、不入 Git。已遇到並修正的 tvOS 編譯差異：`CAMetalLayer.wantsExtendedDynamicRangeContent` 不可用，採 BGRA8 SDR 並移除該設定。沒有 AVPlayer 替代實作，也沒有修改 MPVKit 版本。

## 下一步

先依 `tvos/README.md` 用 Xcode Build & Run 最終版本，確認本地彩條／計數與交替測試音，再手動驗證 Pause／Seek／Back。核准審查恢復後才由 agent 重試最終 build/install；若出現實際 VO／AO 錯誤，使用目前事件日誌修復。沒有新建測試框架、Bangumi UI 或 WebKit 整合。


## 最終版重試（2026-12-02 晚間）

本輪核准已恢復，依授權重新生成並編譯 `KazumiTVMPVProbe`，未執行 UI automation，未改播放器、WebKit 或 iOS 原始碼。

- `xcodegen generate --spec tvos/project.yml --project tvos`：成功。
- 最終版 Simulator arm64 Debug `xcodebuild build`：exit 0、**BUILD SUCCEEDED**。完整 log：`tvos/.validation/playback-final-build.log`。僅有未依賴 AppIntents 的 metadata extraction skipped warning。
- build 參數：`-project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe -configuration Debug -destination 'generic/platform=tvOS Simulator' -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -derivedDataPath tvos/.validation/DerivedData-simulator -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES`。
- 最終 App 內已確認 `Resources/phase1-test.mp4` 存在（539 KiB）；`plutil -p` 與 `plutil -lint` 確認 Info.plist 正確，Bundle ID 為 `dev.azhu.kazumi.tv.mpvprobe`。
- Simulator：tvOS 27.2，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B`，已 Booted。

安裝未成功，故沒有對最終版執行 launch 或播放操作。三次針對性嘗試（工作區相對路徑、絕對路徑、`ditto` 暫存相同 App 到 `/private/tmp/KazumiTV-playback-verification.app`）均返回：

```text
An error was encountered processing the command (domain=IXErrorDomain, code=13):
Simulator device failed to install the application.
Missing bundle ID.
Underlying error (domain=IXErrorDomain, code=13):
  Failed to get bundle ID from <App path>
  Missing bundle ID.
```

此錯誤與已檢查的 plist 內容矛盾；目前無法確認安裝服務拒絕原因，不應憑此更換 Bundle ID 或大幅重構。已停止重試，未 reset Simulator 或刪除既有 App。`simctl spawn ... log show --last 4m --style compact --predicate 'process == "installd"'` 沒有取得進一步的安裝紀錄（見 `tvos/.validation/playback-install-system.log`）。

已執行 `simctl io ... screenshot --type=jpeg`：原圖 `tvos/.validation/playback-install-blocked.jpg`，預覽 `playback-install-blocked-preview.jpg`。截圖為**舊安裝版本**的首頁，仍顯示 Missing phase1-test.mp4；不是本輪最終版，也不是最終版資源遺失的證據。

| 本次驗收 | 結果 |
|---|---|
| 最終版 Simulator 編譯／連結 | 通過 |
| 最終 build product 資源與 plist | 通過檔案檢查 |
| 最終版安裝／啟動 | 安裝受阻，未啟動 |
| 真實影片、Metal 畫面、聲音 | 未驗證 |
| Play/Pause、Seek、Back | 未驗證 |
| Apple TV 真機 | 未驗證 |

下一步：在 Xcode 直接選該 Simulator Build & Run，確認是否同樣出現安裝錯誤；成功更新 App 後，依 README 手動選 Play local test MP4 並確認彩條／計數與測試音。若 Xcode 也無法安裝，再針對 CoreSimulator 安裝服務診斷；本輪不額外重啟／清除模擬器。沒有 Commit／Push。


## 根因修復與成功驗證（後續診斷）

先前將問題判為安裝環境限制不正確。真正根因是 App 根目錄出現保留名稱 `Resources/`，造成系統 Bundle 解析行為不同：

1. 實際 Xcode DerivedData 產物的根 Info.plist 存在，plutil 可讀 `CFBundleIdentifier=dev.azhu.kazumi.tv.mpvprobe`、`CFBundlePackageType=APPL`、`CFBundleExecutable=KazumiTVMPVProbe`、`CFBundleSupportedPlatforms=[AppleTVSimulator]`。
2. 同一包由 Foundation `Bundle(path:).bundleIdentifier` 讀取卻得到 nil、infoDictionary 為空。
3. 在診斷副本只移出 `Resources/`，完全不改 Info.plist，Foundation 即可讀到正確 ID 與 APPL。因此不是缺少 PRODUCT_BUNDLE_IDENTIFIER，也不需要更換 Team／簽署或另加自訂 plist。

外部對照：[dotnet/macios 同類 Resources 目錄問題](https://github.com/dotnet/macios/issues/22852)。本案結論以本機受控副本與修復後安裝結果為證，不僅依賴外部討論。

使用者確認保留磁碟 ID `dev.azhu.kazumi.tv.mpvprobe`，並批准資源路徑的單行例外。修改：

- 原 `tvos/KazumiTVMPVProbe/Resources/phase1-test.mp4` 移至 `Media/phase1-test.mp4`，內容不變。
- `tvos/project.yml`：資源 source/exclusion 改 Media；將已存在於生成工程的 DEVELOPMENT_TEAM 原值保留於 XcodeGen，以免重新生成抹除使用者設定。前後所有 XCBuildConfiguration 的 CODE_SIGN* 與 DEVELOPMENT_TEAM 字典比對完全一致。
- `TVPlayerView.swift`：只把 Bundle 查找的 subdirectory 字串由 Resources 改 Media，未變更播放邏輯。
- README／本紀錄：更新實際狀態。

Info 設定仍為 `GENERATE_INFOPLIST_FILE=YES`；未設定自訂 `INFOPLIST_FILE`，也未覆寫 `INFOPLIST_KEY_CFBundleIdentifier`。自動生成的 Identifier 正確來自 PRODUCT_BUNDLE_IDENTIFIER。

驗證命令：重新 xcodegen；xcodebuild build（相同 Scheme、Simulator arm64、既有 package exact version），使用 `.validation/DerivedData-bundle-fix` 新產物目錄避免舊檔殘留；plutil 及 Foundation Bundle 檢查；simctl install 絕對路徑；simctl launch。完整 build log 為 `.validation/bundle-fix-build.log`，完整 runtime log 為 `.validation/bundle-fix-runtime.log`。

結果：**BUILD SUCCEEDED（exit 0）、install exit 0、App 成功啟動**；Foundation 也可查到 `Media/phase1-test.mp4`。透過 Device Hub 的 Select 選 Play local test MP4，實際顯示彩條／移動方塊／逐幀計數與總時長 12 秒。Play/Pause、向右 Seek 至 3.033 秒、向左 Seek、繼續、Back 返回首頁已人工操作；Back 後 log 有 `DESTROYED core` 與 Vulkan GPU memory 0 MB 的銷毀資訊。

MPV 實際讀回 `vo=gpu-next`、`ao=audiounit`、音訊 48000 Hz mono；不能僅由後端讀回推論人耳可聽見聲音，因此可聽聲音保留待使用者確認。未做真機驗收。

截圖：`tvos/.validation/bundle-fix-playback.jpg`，為修復版的彩條畫面、Paused、3.0/12.0 秒及 VO/AO 顯示。無 MPVKit、WebKit、iOS/Catalyst、Entitlements 或憑證變更；沒有 Commit／Push。
