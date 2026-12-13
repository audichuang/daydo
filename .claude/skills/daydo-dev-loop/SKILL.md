---
name: daydo-dev-loop
description: DayDo 的開發與優化迴圈：agy 實作、Codex 審查、Claude 審 diff 並自測，最後出 TestFlight 給「自己」到 READY 並發 Mac 版。Use when 在 DayDo 做功能、UI 改版、優化或修 bug，或使用者說「持續優化」「修到沒問題」「確定 app 沒問題」「出一版」。
---

# DayDo 開發迴圈

## 先分流

| 任務 | 路徑 |
|---|---|
| 只讀架構評估、審查、文件或技能維護 | 只做指定工作，不啟動 App 發版迴圈 |
| 一兩行修正、已可重現的小 bug | 主線直接改，局部測試與相稱審查 |
| 功能、UI 改版、跨平台架構或多張票 | 先列實作範圍、驗收條件、分工與測試資源，走下列完整流程 |
| 已完成的 App 發版 | 直接讀 `ios/RELEASE.md`，從已合併 main 驗收發版 |

使用者要求 App 優化或修 bug 時，沿用本專案「修到好並發給自己」的授權；明說不發版、只做某部分時從其指示。新功能的產品範圍先確認；版面 A/B 取捨用 nas-artifacts 做可點網頁原型（含切換與示範），不只貼局部示意圖。發給「家人」或 `void deploy` 仍要明說，不用 App 發版授權推定。

## 1. 開工與分工

- 工作樹、commit/push、重工作及模擬器所有權照 repo/全域 AGENTS.md。多票先以 `docs/plans/` 記依賴和驗收；互不相依的票可從同一基底並行，同檔相互依賴的票依序做，主線整合。
- **使用者指定寫手、模型或審查員優先**（如多 agent 實作、Astra 審查），不再套固定 agy/Claude/Opus 分工。未指定時功能/UI 用 agy implement，Codex 唯讀審查，主線讀 diff、判斷、實測。派工限制工作樹、責任範圍、不得自行 push/發版；UI 只用 `ios/scripts/uitest.sh`、不 down/park 別人的機器，新 UI 測試留 `shot()`。只改某平台時，驗收另外兩邊原行為。
- 多票規劃時，每張票的驗收只寫該票的單元測試、定點 UI 測試與編譯；iPhone/iPad 全套與 Mac 實際操作不寫進票、寫手與關卡都不跑，只在最後整合 commit 跑一次（12-13 18 張票把全套與 Mac 實測寫進個別票，寫手與關卡各跑一次，整批拖到 13 小時）。
- 跨三平台或多票一開始就用 `heavy status`、`ios-remote --check` 決定測試在哪台跑；依近期實際紀錄回報實作、局部測試、全套、審查與發版的時間預估。兩台可用時按 verify 技能分機，不讓兩個全套在同一把鎖後面排隊；無 remote 才照專案名額排程，不能中斷其他工作。

## 2. 實作、審查與收斂

- 每票先跑受影響的單元/針對性測試，UI 測試及編譯檢查走 `ios/scripts/uitest.sh`（不裸跑 xcodebuild）；先看結果再做全套。主線讀 diff、整合、實測。新增 UI 測試須獨立過一次，最終全套也要過；不要依目前時段。畫面截圖、手勢錄影、失敗診斷、實際操作走 `ios/.claude/skills/verify/SKILL.md`；`verify` 不是只看測試綠燈。
- 審查走 review-gate 與根 AGENTS.md 的 Code Review Rules。焦點引用計畫/規格原文，不自己發明更嚴的 invariant；互動/狀態另派未看過第一位結論的審查員獨立審查（有指定角色照使用者）；主線再判定。只有正常使用可發生且經確認的 Act on 才交回寫手；極端時序或異常 client 依專案規則記已知限制，避免為假設蓋機制。只審上輪尚未解決的差異；第 3 輪仍有 Act on 停下診斷，不進合併/發版，交使用者決定。多票可在審查第 N 票時開工不互相覆寫的第 N+1 票，整合後核對一起使用的行為。
- UI 全套只跑凍結的最終整合 commit（不與修改原始碼同時）；iPad 全套、Mac 實際操作依 `ios/AGENTS.md`；共用 UI 加 iPhone 全套。先重現並重跑失敗案例與鄰近路徑，再重跑所需全套，避免修錯後多等一整套。Mac 必須有主線實際操作截圖，不以 CLI 審查或編譯替代。建置引起的 Package.resolved 雜訊依 `uitest.sh` 規則還原，不提交非任務變更。

## 3. 合併、發版、收尾

合併前整合最新 main、確認乾淨且必要檢查通過；已驗證的凍結樹未變不重跑純因分支名不同的測試。合併、push；只有本任務含發版授權才由同一 main 依 `ios/RELEASE.md` 發 TestFlight 給「自己」至 `RESULT READY` 並發 Mac Homebrew 版。正式服務或家人不在此授權內。

收尾照根 AGENTS.md：手動取得的 lease 自己 down，整批結束才 park 用過的常駐機；以 `sim-vault status --json` 確認租約及封存。遠端臨時機由 verify 的 remote-suite 工具只收自己建立的 UDID；遇其他持有者不要清理。保留驗收證據再收 worktree。

回報以使用者的目標、實際測試/截圖（及未實測原因）、審查收斂與發布終態為準；不是代理聲稱完成或上傳成功就算交付。
