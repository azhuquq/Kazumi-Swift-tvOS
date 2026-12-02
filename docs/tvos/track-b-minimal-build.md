# Track B：MPVKit 最小編譯驗證結果

日期：2026-12-02。基線：`df8db17a`。分支：`feature/tvos-phase0-mpv-validation`。本輪只完成最小工程、編譯／連結與模擬器核心初始化；未開始完整播放器 MVP、WebKit PoC 或 Phase 2。

## 新增檔案與工程結構

```text
docs/tvos/
  track-a-phase0.md                  # 並行完成的原始碼分析
  track-b-minimal-build.md           # 本報告
tvos/
  .gitignore                        # 只忽略新工程生成物和驗證輸出
  project.yml                       # 獨立工程；唯一 Target/Scheme KazumiTVMPVProbe
  README.md                         # 可重現命令及後續階段邊界
  KazumiTVMPVProbe/MPVProbeApp.swift  # 獨立 SwiftUI 入口 + Libmpv 核心探針
  KazumiTV.xcodeproj/                # XcodeGen 生成，未入庫
  .validation/                      # 本地 logs、套件、build、畫面，未入庫
```

既有 tracked files 沒有變更；未更動 `ios/`、根 `.gitignore`、CI、原 Bundle Identifier／Signing／Entitlements 或 Git Remote；沒有建立 Commit。新探針不引用原 App 的 Controller／View／Store，不需要 Fuzi 或 WebKit。

## 環境、依賴與結果

| 項目 | 實際結果 |
|---|---|
| Xcode | 27.2，build 27B52 |
| XcodeGen | 2.49.0 |
| Host architecture | arm64 |
| SDK | AppleTVOS 27.2、AppleTVSimulator 27.2 |
| App deployment target | tvOS 26.0；未在 tvOS 26 runtime 執行 |
| MPVKit | exact `1.1.0-n9.0.2`，revision `98c3453e252922e3136422da3fbb2e341ed9edc8` |
| SwiftPM 直接 package | 只有 MPVKit；其必要傳遞二進位依賴由原 package 管理 |
| Simulator arm64 Debug | **BUILD SUCCEEDED**，exit 0 |
| Device SDK arm64 Debug | **BUILD SUCCEEDED**，exit 0；命令列 `CODE_SIGNING_ALLOWED=NO` |
| Simulator 實際執行 | **PASS：核心建立、初始化及銷毀完成** |
| Simulator 裝置 | Apple TV 4K (4th generation)，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B` |
| Simulator runtime | tvOS 27.2，build **24K150** |
| Apple TV 實體裝置 | **未驗收**；`devicectl list devices` 只列出 simulated 裝置，沒有可用實體 Apple TV |
| 影片／音訊／GPU／硬解／Siri Remote | **未測試**；不由本輪結果推論 |
| Release / x86_64 Simulator | **未測試** |
| iOS / Catalyst | 原檔案未變更；本輪未重建、未做執行回歸，不能宣稱已驗收 |

最終程式在模擬器輸出：

```text
MPV_PROBE_RESULT {"mpvVersion":"mpv v0.41.0-dirty","detail":"Core initialized and destroyed with vo=null, ao=null. Playback is not tested.","passed":true,"clientAPIVersion":"2.5"}
```

`-dirty` 是上游二進位回報的原始版本字串，本輪沒有改動 MPVKit 原始碼或依賴版本。

probe 使用 `config=no`、`terminal=no`、`vo=null`、`ao=null`，檢查每個 option 及 initialize 回傳碼，讀取並釋放版本字串，最後釋放核心。此結果確認實際載入與所呼叫 C API 可用，不等於已驗證完整 MPV 解碼／渲染功能。

`vtool -show-build` 確認最終 `.debug.dylib`：device 為 `platform TVOS`，simulator 為 `TVOSSIMULATOR`，兩者 `minos 26.0`、`sdk 27.2`。沒有使用 iOS 切片冒充 tvOS。

## 執行命令與證據

完整 generate／resolve／build／boot／install／launch 命令見 [tvos/README.md](../../tvos/README.md)。本次還執行：

```sh
git status --short
git branch --show-current
git log -1 --format='%h %s'
git switch -c feature/tvos-phase0-mpv-validation
xcodegen --version
xcodebuild -version
xcodebuild -showsdks
xcrun simctl list devices available
xcrun simctl list runtimes --json
xcrun devicectl list devices
xcrun vtool -show-build tvos/.validation/DerivedData-device/Build/Products/Debug-appletvos/KazumiTVMPVProbe.app/KazumiTVMPVProbe.debug.dylib
xcrun vtool -show-build tvos/.validation/DerivedData-simulator/Build/Products/Debug-appletvsimulator/KazumiTVMPVProbe.app/KazumiTVMPVProbe.debug.dylib
xcrun simctl io 594537D4-94B9-4AD8-90E3-38BAD9651D5B screenshot tvos/.validation/mpv-probe-simulator.png
git diff --check
git diff --exit-code -- ios .github .gitignore testdata LICENSE
```

本地證據（忽略於 Git，重新 checkout 不包含）：

- [套件解析 log](../../tvos/.validation/resolve.log)
- [Simulator build log](../../tvos/.validation/build-simulator.log)
- [Device SDK build log](../../tvos/.validation/build-device.log)
- [最終 probe console](../../tvos/.validation/runtime-console.log)
- [模擬器畫面預覽](../../tvos/.validation/mpv-probe-simulator-preview.jpg)

第一次完整建置以及 stdout 修正後的增量建置都通過；上方 log 保留最終版本的建置結果。實際執行的 launch 將輸出重導至 `runtime-console.log`，結束 App 後 console session 正常返回。

## 遇到的問題與處理

1. 沙箱不允許寫入 `.git` ref：依已批准的 Feature Branch 要求，透過核准的 elevated command 建立分支，沒有 reset／clean／stash。
2. 沙箱阻擋 CoreSimulator／CoreDevice 與 GitHub DNS，首次 package resolve exit 74：核准後用相同命令於沙箱外重試成功。這些不是 MPV 或 tvOS 依賴不相容。
3. `print` 對持續運行 App 的 stdout 存在緩衝，畫面已成功而 console 尚無輸出：改用 Foundation FileHandle 寫入結果，再重新編譯兩個 destination 並在模擬器執行，取得上方 JSON。
4. 唯一 build warning：AppIntents metadata extraction skipped，因沒有 AppIntents.framework 依賴；不為了清除此警告新增依賴。
5. 沒有必要加入原 iOS 工程的 explicit-module／debug-dylib workaround；本輪維持 Xcode 預設模組及 Debug dylib 行為即可編譯連結。

## 未解決事項與下一階段

- 無實體 Apple TV：真機簽署、安裝、核心初始化與播放仍待驗證，不能由 unsigned device SDK build 取代。
- null 輸出未涵蓋 CAMetalLayer、MoltenVK、VideoToolbox、音訊路由、影片格式或網路來源；後續 MVP 先使用受控本地媒體。
- 原 iOS／Catalyst 檔案未變更，但整合共享碼之前仍應另行建立回歸基線。
- Track A Phase 0 已有獨立報告；Phase 1 WebKit Runtime PoC 尚未建立。基本 Runtime probe 失敗不得擅自加入私有 workaround，也不得阻止 Track B。
- 下一輪建議分別批准 Track A Phase 1 與 Track B 播放器 MVP；不整合 Runtime，不直接複製 Orbrisa 程式碼，不執行 Phase 2。

本輪階段到此停止，等待下一階段確認。
