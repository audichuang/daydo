# 三平台架構深化（1–5）

基準 c2c7e92。保留一個 target、三種外殼與 DayDoCore；不改產品功能、不換平台、不重寫 CalendarScreen。正常操作的 UI 行為要實測。

- [ ] 1、5：iPad 共用遮罩隔離與滑入手勢（arch-unify-pad）
- [ ] 2：集中任務詳情 presentation transitions（arch-unify-editor）
- [ ] 3：統一桌面欄寬尺寸策略與搜尋適配（arch-unify 主線）
- [ ] 4：共用日曆／今天時間軸排程寫入協調（arch-unify-schedule）
- [ ] 整合 Astra 審查，獨立驗證 finding，完成護欄、所有三平台實測
- [ ] main push；TestFlight 自己、Mac Homebrew 更新驗收

維持既有日期未確認取消語意、內容 autosave、Mac 浮動搜尋、iPad modal、Mac 桌面欄位與 iPhone 底部導航。證據存主 checkout `.agent-work/arch-unify/`。
