# 來源相容性測試

只引用正式 tvOS App，重用同一份 RuleEngine／靜態 Resolver／MPV。沒有獨立播放器核心或 UI Automation Framework。

1. `xcodegen generate --spec tvos/project.yml --project tvos`。
2. 受控測試用 `KazumiTVSourceTests` Scheme。普通 Scheme 不執行 live audit。
3. 實際 17 來源測試需 App 已安裝完整規則，選 `KazumiTVSourceAudit`（KAZUMI_SOURCE_AUDIT=1），並使用 `-only-testing:KazumiTVSourceTests/TVSourceLiveTests/testInstalledSources`。不會安裝或更換規則。
4. 快速實際回歸使用 `-only-testing:KazumiTVSourceTests/TVSourceLiveTests/testVerifiedPlaybackSources`，只測 giriGiriLove 與 MXdm。

所有 xcodebuild 命令、現行 SDK／Simulator／DerivedData 選項與結果見 [TrackB34](../TrackB34.md)。測試程式的 Cookie／Authorization 值全部是明確的 fixture-only 假資料。

live test 的 TEST SUCCEEDED 只表示 audit 完成；每個來源要看 B34_SOURCE JSON 的 overall，不能將 Search 或 Media URL PASS 當作端到端 PASS。MPV PASS 須實際建立 GPU VO、首幀與 time-pos 前進；不等同人工聽音、Remote UI 或 Apple TV 真機驗收。最多前四條線路首集，不擴大成所有來源／所有番劇的成功保證。

SourceCompatibility.json 不含完整媒體 URL 或規則中的公開／私人 Token。原始網路回應不作 repository fixture；私有調查資料及完整 runtime/build logs 僅保留本機。
