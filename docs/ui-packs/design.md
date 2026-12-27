# YABus 介面工坊：產品設計與架構決策

設計基線：`a82c0f4`（含新的收藏首頁、經典卡片選擇、冬季主題、獨立 watchOS）。
第一個發行單位是 **公車首頁 + 運具入口 + 搜尋結果**，不是全域換膚，也不是遠端 Flutter 程式。
以下區分「第一版設計」與「後續階段」；實際可用項目及驗證結果見本目錄 README。

## 先問乘客在趕什麼

* 每天搭同一班車的人，要打開就看到收藏的車還有幾分鐘，不想每次讀一整張功能表。
* 偶爾搭車的人，先決定「從附近找」還是「看地圖」，再決定要不要轉捷運或租車。
* 不熟 JSON 的人，應該可以從喜歡的介面另存一份，重排、刪掉不常用的區塊、選色、預覽，再分享。接收者不需要信任傳檔者。
* 介面壞了，使用者需要的是下一班車，不是堆疊追蹤。永遠留著 App 管理的設定、返回與復原入口。

成功的判準：同一個 build、同一份真實收藏，兩個介面可以有不同的資訊階層、第一個動作、第二頁與抵達方式；預設使用者不需經過任何選擇。作者不能偽造原生動作的名稱、控制即時查詢頻率、讀帳號或讓分享檔帶出乘車資料。

## 走讀結果與邊界

| 路徑 | 現行責任 / 不宜破壞的契約 | 接法 |
| --- | --- | --- |
| `lib/main.dart`, `app/bus_app.dart` | 啟動先讀外觀，第一幀後才載入其他 domain；`_AppHome` 處理 onboarding、公告、更新、登入回呼、外部啟動、Widget 同步。`rootRevision` 刻意不是所有狀態。 | 不換 `MaterialApp`、不接管 route parser 或深連結，不等待目錄或網路。只復原已選的單一文件。 |
| `core/app_controller.dart`, `storage_service.dart`, `models.dart` | SQLite/網路查詢由 repositories 處理；收藏、歷史、帳號、推薦分開載入。偏好與收藏有自己的同步時間與 native 副作用。`homeLayout == null` 代表舊用戶尚未看過提示。 | 安裝狀態在獨立的裝置端命名空間；不改 `AppSettings`、同步 schema、群組或原本的版面選擇。 |
| `screens/main_transit_shell.dart`, `widgets/transit_drawer.dart` | 五種運具 lazy mount；`Offstage`、`TickerMode`、焦點與語意、64dp 底列、1100px 導覽列、1280px 擴展、冬季效果、桌面狀態。鐵道與 YouBike 另依 `isActive` 管理更新。 | 只允許五個目的地的完整排列。跳轉使用同一個 `_setMode`；不能移除公車、複製模式、在背景建立第二個地圖。 |
| `screens/home_screen.dart` | 手機收藏 / 經典卡片與大螢幕雙欄；原生 AppBar 的設定、天氣、資料庫、PWA、公告。 | 只有選用時換掉 body；AppBar、背景、廣告策略、正常設定與緊急復原由 host 管理。 |
| `screens/home_favorites_view.dart`, `core/favorite_live_times.dart`, `widgets/eta_badge.dart` | 群組、整站/站牌/路線、批次 ETA、上次結果、Retry-After、可見性、倒數與過期、目的站導航。推薦與無收藏時的附近搜尋可能用到定位。 | 用原生到站區塊而非 JSON 每秒重建或複製輪詢。包內不掛載推薦/附近自動定位/版面提示；一次至多一個顯示中的到站區塊。 |
| `app_routes.dart`, `route_detail_navigation.dart`, `screens/*` | 搜尋有自訂鍵盤、線上/離線與站名合併；地圖有平台 view；行程與到站提醒有自己的生命週期。 | 只從使用者點擊開啟白名單原生頁；不把包內字串送進 `pushNamed`、intent、WebView 或平台 channel。 |
| `screens/settings_screen.dart`, `adaptive_settings_presenter.dart`, `lib/l10n` | 桌面設定可為 Dialog，手機按類別返回；中英 ARB、深色/AMOLED、字級、減少動態。 | 原生「外觀」加入工坊，編輯/預覽走獨立 route。只在 pack subtree 套色與間距，保留文字縮放。 |
| `android/app`, `android/wearos` | AppFunctions、收藏桌面 Widget、前景旅程服務、Hyper Island、Wear OS Compose、Tile、同步與獨立刷新。 | 仍使用既有資料契約。手機包不能改通知、借權限、改變手錶或背景服務。 |
| `ios/YABus`, `YABusWidgets`, `YABusWatch*` | WidgetDataBridge/App Group、Live Activities、WatchSync、SwiftUI 獨立站牌與 complication。 | 不傳送包或執行 DSL。日後需獨立、低功耗 layout profile，不能把手機頁縮小當作手錶。 |
| `web/`, `workers/web/`, `scripts/stamp-web-build.mjs` | Flutter 路徑 URL、Cloudflare 靜態站與 universal links、按版 precache 的 PWA。這個 repository 沒有可寫入投稿、驗證作者或評分的服務。 | 隨附已審目錄放 Flutter assets，離線可用；外部資料不是啟動依賴。桌面 runners 和 Web 共用 Dart/Flutter，不在 renderer 引入 `dart:io`。 |

## ADR 01 — 只把「產品語意」序列化

比過三條路：

1. 任意 `Widget` ↔ JSON：容易做截圖，難以阻止無限 constraints、巢狀 scroll、昂貴 layout、任意 callback、敏感資料路徑。API 也會跟 Flutter 版本耦合。否決。
2. [Flutter RFW](https://pub.dev/packages/rfw) 的 local/remote libraries、DynamicContent 和事件是很好的參照；引入通用 widget 語言及編譯格式之後仍要再限縮行為、資料和複雜度。[A2UI](https://a2ui.org/) 的 client catalog / data binding 適合借鑑，但串流 patch、雙向資料模型和代理協定不適合作為可離線回滾的安裝格式。
3. **採用小型、完整快照、封閉能力集的語意 DSL。** 解析一次為不可變 typed IR；普通 Flutter widgets 負責測量、焦點、翻譯、捲動、語意和動畫。資料只能以列舉 selector 讀取。新增元件 = 新增 Dart 型別、decoder、renderer、能力/預算與測試，再發 App。作者只能組合已發行能力，不能下載新實作。

```text
審核目錄 ─┐
貼上 JSON ├─→ 限量/解碼/驗證 ─→ UiPack ─→ 範例資料預覽 ─→ 明確安裝
視覺編輯 ─┘                          │                       │
                                    └─→ 匯出原始文件         ├─ 裝置端版本 + 前一版
                         不序列化真實狀態、ID、座標或 callback  └─ 選用 → 原生 Home host
                                                                         │
              UI ← 語系/外觀 + 有限快照 + trusted arrivals island          │
              tap → 切頁/切狀態 | host 目的地 → 原生查詢或切換運具 ←───────┘
```

### 互動及資料流

* 文件指定命名頁、第一頁、頁籤或深入式導覽；歷史以頁數為上限，重訪既有頁不無限 push。系統返回只在公車頁且包內有上一頁時攔截，設定/預覽獨立。資料刷新不改變頁面。
* 區塊為文字/綁定、視覺群組、目的地集合、布林開關、分隔與即時收藏。可依寬度、亮暗、是否有收藏或本包狀態顯示；每個布林只有一次宣告，不提供字串插值、腳本、任意運算式、遍歷任意集合或非同步事件鏈。切包即清空瞬時狀態。
* 公車收藏的數量與有無是投影；到站時間與點擊對應哪一站由原生元件自己處理。作者無法取得原始收藏列表、經緯度、歷史、帳號、裝置識別或任意 Controller 路徑。無 `onLoad`、定時 action、HTTP、檔案、輸入欄、剪貼簿、自訂連結、圖檔或遠端字型。開啟「附近」等是真正的手勢並有固定在地化標籤，交給原生頁自行處理權限。
* 單頁一個捲動容器、寬版限制閱讀寬度；大字級自動折行或少欄、按鍵保留觸控面積。主題使用 seed 派生對比色對，不開放任意前景/背景疊加。淡入或關閉，由系統減少動態優先。高成本區塊不可被重複展開。

## ADR 02 — 失效時回到原來的 YABus

1. **沒有選用就是原版**，不造一份近似原版 JSON。切回、解除安裝、舊版升級都不寫入 `homeLayout` 或同步時間。不清除任何使用者資料。
2. **有限文件**：大小、巢狀、節點、欄位、文字、id、版本、引用和動作均需驗證；不認得就拒絕整份，連目前隱藏的區塊也一樣。版本是正整數，schema 是獨立的相容性契約；新 schema 不猜測、不半套繪製。錯誤給欄位路徑與原因，不回顯原文或記錄資料。
3. **來源分區**：目錄與手動匯入的同名包不是同一安裝；`author` 是自填資料，不是身分證明。更新需要較大版號、重新預覽與使用者同意。相同版號不靜默覆寫，保留一版可撤回；使用中移除先退回原版。只透過 App chrome 進行這些操作。
4. **裝置端容錯**：每個安裝獨立記錄、選用指標獨立。只解碼啟用的包，其他記錄延到開工坊才讀。寫入失敗不宣告成功；防止並發修改。首次掛載前標記尚未確認，健康幀後才確認，同一版的舊 callback 不得確認另一版。上次未完成、內容毀損、無法讀取或不相容，啟動就選原版，不重複掛壞包。保留其他可讀安裝與手動復原。`shared_preferences` 不是交易資料庫，不承諾斷電耐久性；匯出是可攜備份。
5. **執行期**：不把 Dart `try/catch` 當整棵 Flutter 子樹的 error boundary。同步建構失敗與初次掛載錯誤需走本地復原，不改全域錯誤處理器。網路逾時是原生內容狀態，不誤判成壞包。保留 AppBar 和包外的一鍵還原，即使內容空白也能用。

## ADR 03 — 先做真正可發行的目錄，不模擬社群

**第一版**：隨版發行的 Git 審核目錄 + 可攜 JSON。未登入亦能離線探索、看作者/版號/所用能力、用明示為示例的資料互動預覽、安裝、查看已安裝、選用、複製、分享、另存、更新、回退與刪除。透過 PR 提交，CI 用同一個 decoder 和矩陣測試，維護者審查內容、授權、仿冒與可讀性後才納入。下一版目錄可提出更新，**不自動套用**。這不是公開投稿服務；不捏造評分、下載數、作者身分或上線狀態。

**後續公開 Marketplace 的產品與服務契約**：

* 作者：同意條款 → 取得已驗證作者 namespace → 上傳規格、授權、來源與變更紀錄 → 自動 lint、能力差異、可及性/版面/資源測試 → 由平台產出有範例浮水印的圖，而非任意圖片 → 人工雙語審查 → 不可變發行版。狀態為 draft / submitted / changes requested / published / suspended / retired，有審查紀錄與申訴。
* 乘客：依用途、支援語言、字級、裝置與資料需求篩選；先本機預覽再安裝。分享使用版本固定的 listing link，任何深連結只開詳細頁、不直接套用。更新顯示版本、差異與新增能力，安裝後仍可切回。清楚標出離線、審核來源、來源不明及已撤回。
* 分發：獨立、固定來源的版本化索引；發布者與版號綁定不可覆寫內容。公開上線前加簽名索引、金鑰輪換與撤回清單，使用維護中的驗證庫，下載採位元上限/逾時/無任意重導，失敗用已安裝或隨附版，不讓伺服器或作者決定執行程式。一般下架禁止新安裝，緊急撤回則保留設定並停用該版。需要可觀測的審核 SLA 才開遠端發現。
* 評價：帳號選擇加入，每帳號每包一則、標注所用版本，可更改或刪除；未達最小樣本不做排名。限流、濫用檢舉、封鎖作者、人工覆核、申訴與刪帳清理先於開放文字評論。不要由查車歷史推估使用者興趣。回報只附包 id/版號與結構化錯誤，診斷需另行同意。
* 不是所有平台都要同時開放下載；依 App Review 及 Play 內容、隱私、UGC 審核結果分階段打開。宣告式不等於自動符合商店政策。公開投稿、文字評價、付費、市集分潤是不同的開關。

## ADR 04 — 第二種 surface：只在原生資料列上套用模板

第一輪 1,091 項測試全數通過之後，再決定要不要擴到搜尋。`SearchScreen` 已有路線與站名 fallback、搜尋序號、延遲定位、離線/線上合併、部分失敗、轉乘與目的站選擇。外層的 `ListView.builder` 是自然的虛擬化邊界；比重新實作整個搜尋頁更有價值的是讓同一份結果有不同閱讀順序、單手操作距離與資訊密度。

新增選填 `surfaces.search`。它只能重排宿主的搜尋欄及**完整**的結果欄位、選擇徽章位置與列樣式。原始查詢、歷史、距離計算、位置、排序與實際點擊目標不會成為 DSL 資料；搜尋結果不能插入作者字串或自訂動作。每筆仍由原本 `itemBuilder` 按需建立。搜尋頁從外部深連結開啟時也遵守同一版面，不更換路由。預覽用相同的結果元件與合成車站，輸入欄不接鍵盤或服務。

驗收：偵測原生搜尋框上下位置、相同查詢次數、相同站點 id/方向及目的站決策、主/次站名、大字不溢出、支援的手機仍能使用原生路線鍵盤；撤銷後還原原版。其他 surface 仍維持原生。

## ADR 05 — 檔案是傳輸媒介，不是新的權限

複製 JSON 適合作者，卻不適合用手機接收長文件。因此加上獨立的 `.json` 檔案交換。只有工坊的使用者操作可以叫出系統文件選擇器或分享面板，沒有自動掃描資料夾、檔案關聯、自動安裝、讀取剪貼簿或任意檔案路徑。macOS 使用 sandbox 的「使用者選擇的檔案，唯讀」；Android 使用系統文件挑選，不申請儲存空間權限。部分平台的文件提供者會先把使用者選取的檔案複製到暫存區，這不是 DSL 能發起的動作。Dart 在讀取和解碼前各檢查上限，只接受嚴格 UTF-8，預覽之前同樣要驗證 schema。

分享只輸出已驗證的 `source`，檔名從受限 id 與整數版本產生。文字分享、檔案、原始碼編輯與 PR 使用同一份文件。其他人收到的文件永遠歸在本機來源，即使作者自稱是 YABus。

## 創作路線

視覺編輯器與進階 JSON 共用文件，不維護另一種模板格式。先做區塊重排、組合、樣式、另存與即時預覽。之後加 undo/redo、跨頁與選取器編輯、色彩與大字檢查、版本差異。AI 的輸出也是不可信稿件：給模型公開規格與合成資料，不給收藏/座標/存取權，不授予安裝或發行；先 lint，再沙盒預覽，最後人確認。先提供可複製的作者配方與本地驗證器，不在客戶端放模型金鑰。

## 分階段交付與停止線

| 階段 | 交付 | 進入下一步的證據 |
| --- | --- | --- |
| A 基線 | 設計、啟動/首頁/設定/導航回歸 | 修改前 Flutter 3.44.0 五個測試檔共 68 項通過 |
| B 契約 | 純 Dart IR、驗證器、目錄/版本、隔離儲存與復原 | 任意輸入不執行；壞檔、未知能力、資源超限、寫入失敗、中斷啟用、並發、更新與復原測試 |
| C 乘客閉環 | 原生工坊 → 預覽 → 安裝 → 真實首頁 → 可還原；至少兩個不同操作模型 | 跨語系/尺寸、深色/減少動態、真實導航和 ETA、無定位預覽、原版零遷移 |
| D 作者閉環 | 可攜分享/匯入、視覺重組、CLI、投稿規約 | 作者不改 Dart 就能創作、驗證、匯入新版本與撤回；目錄自動測試 |
| E 擴充 surfaces | 先抽搜尋結果/收藏清單的受限 item template，再做車站、鐵道資訊卡與 route detail 分區 | 與現行鍵盤、地圖、深連結、通知、失效 ETA、錯誤重試做同資料 parity 測試；不通過就維持原生 |
| F 公開服務 | 獨立發布、審核後台、簽名/撤回、檢舉與評價 | 先跑封閉社群、撤回演練與商店檢核。手錶另評估低功耗子集 |

量測重點：原版零新增交通請求、不強制下載；所有包都不在 `build` 解析 JSON；一次最多一組可見 ETA 輪詢；統計最壞文件的解析耗時，實機 profile 另測 60/120Hz 幀、首屏、低記憶體與離線。不能把 debug widget test 時間當實機幀率。每個新增的資料 selector 必須寫出目的、上限、生命週期、空值/失敗行為與隱私邊界。

### 設計參考（上架前需重查）

* Flutter：[效能](https://docs.flutter.dev/perf/best-practices)、[錯誤處理](https://docs.flutter.dev/testing/errors)、[可及性](https://docs.flutter.dev/ui/accessibility-and-localization/accessibility)、[shared_preferences 限制](https://pub.dev/packages/shared_preferences)。
* [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 1.2、2.5.2、4.7；Google Play [UGC](https://support.google.com/googleplay/android-developer/answer/9876937) 與 [Device and Network Abuse](https://support.google.com/googleplay/android-developer/answer/9888379)。
