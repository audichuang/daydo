# 視覺規矩

改字級、顏色、圓角、間距時讀這份。版面依據是 `design/v3/boards/`（D1 色彩、D2 字級、D3 圓角間距、D4 方向）。iPhone、iPad、Mac 共用同一套 token，改一處三邊一起變。

## 色彩

- 顏色只走 `DayDo/Theme/Theme.swift` 的 `Palette`。`Screens`、`Components` 裡不寫 `Color(hex: "#…")`，固定色（左滑按鈕、檔案徽章）也收成具名常數；`ArchitectureTests` 會擋。
- 每種顏色只做一件事：主題色給今天、選取、主要按鈕、未來日期文字；清單色只上小方點與日曆長條；優先級只上勾選框外框與旗標；逾期紅只上日期字。
- 日期圈：選取日＝主題色實心；今天（未選）＝`Palette.todayFill` 淡底。
- Mac 便利貼視窗：`Palette.stickyBackground`（淺色 `#FFF7D1`／深色 `#2B2617`）、分隔線 `Palette.stickySeparator`（淺色 `#EDE0A8`／深色 `#403923`）、次要控制底 `Palette.stickyControl`（淺色 `#F5E9B4`／深色 `#3A331E`）；文字沿用 `text`／`textSecondary`／`textTertiary`，淺深色皆 ≥ 4.5。
- 標籤膠囊：自己的標籤走 `Palette.tagStyle` 的粉彩色（未指定色時依名稱雜湊）；他人或未收錄於自己標籤表的標籤（例如共享任務上的陌生標籤）走中性樣式 `Palette.neutralTagStyle`（`Palette.chip` 底、`Palette.textSecondary` 字，淺深色對比皆 ≥ 4.5）。
- 滑動動作圓鈕（淺深色固定同色）：白圖示用 `Palette.swipeForeground`（置頂黃底用深色 `Palette.swipePinText` `#1A1206`）；清單抽屜用 `swipePin`（`#F7B500`）、`swipeEdit`（`#FF8A1E`）、`swipeDelete`（`#F2555A`）；任務列右滑用 `swipeComplete`（`#2BB673`），左滑用 `swipeDate`（`#4772FA`）、`swipeMove`（`#8B6CE8`）、`swipeDelete`（`#F2555A`）。
- 重複任務未來預覽：日曆長條、時間區塊、週清單與 Widget 的未來發生日使用 `Palette.projectedOccurrenceOpacity`（0.65，與 `CalendarProjection.projectedOccurrenceOpacity` 共用）淡化呈現；清單列不顯示勾選框，標題與日期採次要／註記灰階。
- 深色值不動。改版只調淺色，深色是使用者已經習慣的樣子。
- 訂閱桌曆紙卡：`Palette.paperCard`（淺色 `#FFFFFF`／深色 `#1C1D20`）、背面捲頁 `Palette.paperBack`（`#F6F6F8`／`#43464D`，深色要明顯亮過紙卡才看得出是背面）、底部露出的紙緣 `Palette.paperStackMid`／`paperStackBack`、活頁環金屬漸層 `Palette.paperRingMetalLight`／`Mid`／`Dark` 與裝訂孔 `Palette.paperPunchHole`；已扣款角標勾選 `Palette.subscriptionBilled`（淺色 `#22A06B`／深色 `#34D399`）；今天實心圈 `Palette.subscriptionTodayFill`／`subscriptionTodayText`；無圖示服務首字底色走 `Palette.subscriptionFallbackColor(for:)`。

## 灰字三階

| token | 用途 | 淺色對比 |
|---|---|---|
| `text` | 標題、內文 | 16.8 |
| `textSecondary` | 描述、次要資訊 | 7.2 |
| `textTertiary` | 清單名、時間戳、提示 | 4.6 |

三階都要 ≥ 4.5（對 `background`）；原本淺色的次要與註記擠在 5.2–5.8，看起來一樣灰、分不出主次。停用（`textDisabled`）不受 4.5 限制。新文字先挑這三階，不再加新的灰。

尚未併入三階的舊灰：`textBody`／`textMuted`／`textNav`／`textFaint`／`textDay`、已完成用的 `done`／`flatRowDone`。平面列（`flatRow*`，DayDoCore `FlatTaskRowColors`）在選取底色（主題色 18%）上也要 ≥ 4.5，所以只有次要階對到 `#4A524F`；註記與已完成若改成 `#68706D`，選取列上只剩 3.7–4.0。

## 字級

只用 8 階，一律 `.txt(size, weight)`：它乘上 `textScale`，跟著使用者的文字大小走（預設「跟隨系統」，夾在 90%–130%）。

| pt | 用途 |
|---|---|
| 30 | 頁面大標題（今天、設定） |
| 22 | 詳情標題 |
| 17 | 任務標題、分組標題（semibold） |
| 15 | 內文、設定列、Mac 任務標題 |
| 14 | 描述、日期 |
| 13 | 輔助資訊、Mac 描述 |
| 12 | 清單名、倒數、分區小標 |
| 11 | 導覽列、星期列 |

- 受空間限制、依版面算的字（日曆格、時間區塊大數字、啟動與登入主視覺）可以不在 8 階，但要放成具名的 `static let`，附一行說明為什麼；畫面裡不寫裸數字，`ArchitectureTests` 會擋 `.txt(` 與 `.font(.system(size:` 後不在 8 階的數字。
- 圖示（`Image(systemName:)`）與固定高度的元件（日曆格、Mac 工具列 28pt 控制項與頂列標題、圖示欄）可以用 `.font(.system(size:))` 不跟文字大小縮放，數字同樣要在 8 階內或是具名常數。同一排圖示用同一個尺寸。
- 改成 `.txt` 的文字若放在固定寬度的框裡（例如時間欄），框寬也要乘 `textScale`。
- 月格、週議程這類固定格子要對 `textScale` 設上限，130% 時版面不能爆。
- Widget（`ios/DayDoWidgets`）不在這份規矩的範圍。
  - Widget 的 tinted／accented 呈現（`widgetRenderingMode == .accented`）會丟掉色相：清單色條與事件塊改用不透明度三階（`WidgetPalette.widgetAccentedSteps` 0.45／0.7／1.0，依清單色 hex 穩定對應；事件塊底色再乘 `widgetAccentedChipScale` 0.3；已完成再減半）。標題、勾選框、新增鈕、關鍵圖示要 `.widgetAccentable()`。`.fullColor` 不變。

## 圓角

只用 6 種：28 sheet、16 卡片、12 內層卡與輸入框、8 控制項、6 Mac 工具列按鈕（桌面慣例）、4 日曆長條與檔案徽章；圓的用 `Capsule`／`Circle`。`cornerRadius:` 與 `.card(` 後的數字由 `ArchitectureTests` 擋。

訂閱頁額外視覺常數收在 `SubscriptionMetrics`（`Theme.swift`）：桌曆紙卡圓角 `padCornerRadius`（20）；服務圖示連續圓角比例 `iconCornerRatio`（邊長的 0.24）；尺寸依場域分別為桌曆格手機 `34pt`／大螢幕 `46pt`、列表列 `38pt`、挑選器 `44pt`、編輯頁主圖示 `76pt`、主日曆長條 `14pt`、搜尋列 `22pt`；頁首大金額字級手機 `42pt`／大螢幕 `38pt`（多幣別 `32pt`），角標日期字級手機 `10pt`／大螢幕 `11pt`。

## 間距

以 4 為單位：頁面左右 16、卡片內距 14、卡片之間 12、列內元件 8 或 12。可點區域至少 44×44（Mac 至少 28 高）。

## 設定與表單

同一組的列放同一張卡，列之間用分隔線（`Palette.separatorSoft`，從內距處開始），組名是卡片上方的小標。不要一項一張卡：設定頁曾經這樣做，和日期面板、外觀頁的寫法不一致。
