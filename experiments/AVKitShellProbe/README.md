# Kazumi AVKit Shell — B1.2 / B2

B3.1：正式 tvOS App 已按文件引用此 Shell；默认 Original Player，可在正式 App 的 Developer Tools 选择 AVKit Shell (Experimental)。当前独立实验入口仍保留；`ShellCompatibility.swift` 仅为独立 Target 提供值型别／日志替身，正式 App 不引用。Shell 关闭与 EOF 可通过回调交给 SwiftUI Router，固定黑片同时支持 Media 子目录或 Bundle 根目录。正式 App 的两种 SDK 编译通过，未进行新播放验收，详见 [TrackD0 B3.1](../../tvos/TrackD0.md)。本文件以下 B2／B1 的“未整合”叙述为原阶段历史。

獨立 tvOS 實驗，尚未整合正式 App。**本輪完成程式實作與 Simulator 編譯；新功能尚未做 Simulator 播放／真機驗收。** B1.1 精準觸控 Scrubber 仍為 BLOCKED，不以程式 Seek 代替。

目前入口是 `ShellFeatureLauncher` → `ShellFeaturePlayer`（標準 AVPlayerViewController 的容器，沒有 subclass）。舊 B1 Launcher／檢查函式保留作歷史；新入口不會執行 `--b1-checks`。

- MPV 唯一負責真實影片、音訊、Headers、Cookie、速度與音軌／字幕。
- `ShellPlaybackRequest` 接收現有 TVPlaybackRequest，補 Cookie、Series Title、isLive。URL／Headers／Start Position 僅給 MPV Adapter。
- `ShadowTimeline.make(duration:title:)` 只有時長與標題輸入，永遠使用 Bundle/Media/black.mp4 的無音軌 Composition。由 MPV duration 建立／更新 VOD 時間軸，不載入真實媒體 URL。
- Bridge 處理 rate/defaultRate、明確 Play/Pause、導航 Seek、latest-wins、八秒 Seek ACK timeout 回復、EOF／重播、cache pause 與錯誤。每 0.2 秒讀取狀態，普通時鐘校正至少相隔兩秒且差值 >0.35 秒；每十秒記錄 Bridge STATE。原 MPV core 自身日誌仍沿用原實作。
- VOD 使用原生控制列、Scrubber、0.5／1／1.5／2× 選單；音軌／字幕與 Off 使用 `transportBarCustomMenuItems` 交給 MPV。
- Live／無可靠 duration 不建立 Shadow item，沒有假固定時間軸，也不提供 Live DVR Seek。使用播放器容器中的可聚焦 Play/Pause、音軌／字幕、速度、Back；它們不在 contentOverlayView 中。呼叫方應對已知 Live 設定 `isLive=true`，即使 MPV 回報滑動窗口的有限 duration。
- Buffering／Seeking／錯誤時切換到同一組明確 MPV 控制，避免停住的 Shadow 被誤當成使用者暫停意圖；與 AVKit 控制列互斥。Loading／錯誤及 `visualOverlay`（未接入彈幕／OSD 的擴充點）不接收互動。
- `Restore Controls` 清除非致命控制錯誤，或重建失敗的 Shadow Composition；致命 MPV 錯誤須 Back 後重開來源。
- Back／進背景會先取消 Timeline Task、清理 Bridge，再銷毀 MPV Core、移除 Metal View、清理 Shadow。回前景停留 Launcher，不自動播放；換來源先銷毀舊 session。

一般啟動後選擇本地 MP4，或輸入受控 HTTP(S) URL 並選 VOD／Live。完整輸入接口見 `ShellPlaybackRequest.swift`；目前 Launcher 不提供 Headers／Cookie 編輯器，可由 B3 呼叫方直接傳入。

PiP 與 External Playback 關閉。tvOS 的 `updatesNowPlayingInfoCenter` 為 unavailable，**未解決 Shadow 對系統 Now Playing 的完整隔離**，不宣稱支援 MPV Now Playing／AirPlay／PiP。AVKit 沒有通用 Play/Pause origin delegate，KVO 來源辨識仍受系統回呼順序限制，見報告。

編譯沿用下方命令；最終成功日誌為 `Results/b2-build.txt`。沒有更新 MPVKit、沒有新依賴、沒有重建影片、沒有操作 Native Scrubber，也沒有本輪 UI PASS。完整修改與限制見 [TrackD0 B1.2/B2](../../tvos/TrackD0.md)。

---

以下保留 B1 階段說明與既有證據；其 PASS 僅適用當時版本，不代表 B2 已驗收。

# KazumiAVKitShellProbe — B1 Control Bridge

獨立 tvOS 27.2 XcodeGen 實驗；MPVKit 固定 1.1.0-n9.0.2，與正式 tvOS App 相同。
直接引用 `tvos/KazumiTVMPVProbe/PlaybackMVP.swift`、`TVPlaybackRequest.swift` 與既有測試影片；B1 僅為共享控制器增加明確控制與狀態讀取接口，初始化、Metal 與釋放不變。
MPV 在 AVPlayerViewController 的公開 contentOverlayView 內播放真實本地 MP4；原生控制列位於畫面上方。
Shadow AVPlayer 只播放 Bundle/Media/black.mp4 Composition，靜音、無音軌、12 秒，依真實測試片 metadata duration 建立。

從 repo root：

```sh
xcodegen generate --spec experiments/AVKitShellProbe/project.yml --project experiments/AVKitShellProbe
xcodebuild build -project experiments/AVKitShellProbe/KazumiAVKitShellProbe.xcodeproj \
  -scheme KazumiAVKitShellProbe -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath experiments/AVKitShellProbe/.validation/DerivedData \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

使用 Xcode 開啟生成的工程，選擇 KazumiAVKitShellProbe scheme 與 Apple TV Simulator；或使用 simctl install/launch（完整實際命令見報告）。不需要重新生成已存在的 black.mp4。工具會拒絕覆蓋原檔。

操作：選擇 Open native player；影片與音訊由 MPV 負責，overlay view 不接收遙控器／焦點事件。AVKit 自行處理原生控制列。
**B1：原生 Play/Pause 與導航 Seek 已連接 MPV，MPV 狀態主導 Shadow。** 倍速暫限 1×，沒有速度橋接。MPV 播放完 12 秒後留住末幀。
控制列顯示時 Back 先關閉控制列，再按 Back 返回 launcher 並銷毀 MPV、釋放 Shadow；進背景也會清理。

**B0 Simulator 結果**：編譯／安裝／啟動、MPV 真實畫面與原生控制同時顯示、12 秒時長與退出釋放均已有實測。AudioUnit 48 kHz 輸出建立成功，實際喇叭聽證仍 Pending。原生短片時間數字顯示 `00:00` 的原因待確認，item duration=12 與 currentTime 有日誌。詳見 [TrackD0.md](../../tvos/TrackD0.md)。

Results 保存 Phase A 歷史與 `b0-*` 編譯、執行日誌、兩張原始 Simulator 截圖；`.validation/` 和生成工程忽略。
Phase A 曾驗證 23:40、1.5×／2×、Select 暫停／繼續及至少一次原生 Scrubber 提交；專用 Play/Pause 標記 Simulator 操作限制。B0 沒有重測該矩陣。

不要將本實驗接入正式 PlayerScreen。B1 編譯、Select 播放／暫停、原生導航提交、暫停保留與 Back 清理已有 Simulator 實測。**精準原生 Scrubber 2→8 秒尚未完成驗收**；同一 Bridge 路徑的 2→8 秒只有程式檢查通過。完整結果、初始失敗與限制見 TrackD0 的 B1 段落。

可選的 `--b1-checks` 啟動參數會自動打開播放器，執行少量公開 AVPlayer／Bridge／MPV 控制呼叫，再以 libmpv 實際讀值檢查；結束後停在暫停 2 秒，供人工操作。它不是原生 UI 測試，不替代遙控器 Scrubber 驗收。一般啟動不會執行此序列。
