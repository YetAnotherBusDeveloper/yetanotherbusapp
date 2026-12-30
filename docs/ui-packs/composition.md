# ADR 12 · 把版面交給作者，旅程仍交給 YABus

2026-12-30，設計基線為 #182 `043b90e` 加上 `main` `7abda19`（含 #136）。這裡先記錄設計、拒絕的做法和驗收線；實際驗證另記在[組合元件與路線驗收](composition-verification.md)。

## 為何不再加一個 `layout` 列舉？

有人從地圖找車，希望第一眼看到行進中的車在哪幾站；有人在擠滿人的車上單手操作，想先看站名，點一下才展開常用動作。把這兩件事做成模板 A/B，下一位作者要「A 的車流、B 的站列、另一個人做的到站小卡」又要改 Dart。這一版要讓**同一棵子樹**能插在收藏到站、整站與路線停靠站，並讓作者用相同的積木設計完全不同的資訊階層。

比較過的機制：

* [Flutter RFW](https://github.com/flutter/packages/tree/main/packages/rfw) 的本機元件庫與動態內容分離很適合本案。但路線頁若拿到一組任意 Flutter constraints、事件和動作參數，必須另寫一層語言去證明列表仍能捲、換方向後操作仍落在正確的站，收益很小。
* [A2UI 的集合綁定](https://a2ui.org/concepts/data-binding/) 提醒我們把資料範圍縮到當前項目。這裡採用**詞彙表與單向投影**，不提供任意資料路徑、雙向寫入、執行期函式、伺服器串流更新或事件回傳。
* Flutter [lazy list](https://api.flutter.dev/flutter/widgets/ListView/ListView.builder.html) 的建構與識別由 host 負責。拒絕把 `RouteDetailData` 序列化、每秒重解模板、包內任意 `repeat`、巢狀直向捲動和全路線預先量測。改為原生列表每次給 renderer 一筆已配對的顯示資料，以及只適用該筆的動作。

## 路線生命週期地圖

| 現有責任 | 接合點和不能跨越的邊界 |
| --- | --- |
| `route_detail_navigation.dart` 接收搜尋、收藏、通知、遠端乘車與深連結 | 不改 URL、建構參數或 `RouteDetailScreen` 身分。到站通知是查看，不是開始追蹤。 |
| `route_detail_screen.dart` 的 `_refresh` 先取最近資料／拓樸，平行等主要即時資料，再補家族路線；request id、可見性、backoff、前景／背景決定能否套用 | 保留 `_mergeDetailWithPreviousLiveData`、`_hasCompletedInitialRealtime`、狀態列、`EtaBadge` 過期與急迫顏色。編譯結果不持有 repository、timer、stop id 或 `StopInfo`；不加入請求。 |
| `_syncTabController`、`_currentPathId`、`_selectedMapPathId` 以 path 而非分頁索引對齊手勢、重新排序、地圖與行程 | 仍是一個 TabController 和一份 `TabBarView`；方向按鈕走既有選擇器。動作在使用時檢查仍在前景、當前方向和目前的站，不能讓舊閉包對別站生效。 |
| `_buildStopsPane`、每方向 ScrollController、全域站點錨點、`_scrollToStop` | 在原生 lazy list 第 0 項插入可滾動 header，保留提醒、固定車輛、準確度與廣告。`item` 只負責單站內容，不能省略、過濾或重排站序。不同高度的遠站要能由深連結、車流和最近站跳轉，先粗估再用已掛載的實際項目修正。 |
| `_openBusMapSheet`、`_buildInlineMapPane`、`_liveMapStopsByPath` | 不把 map 序列化，不在小尺寸啟動第二個 platform view。作者可安排地圖入口和寬版方位；圖層、車輛詳情、釘選及 UID 配對保持原生。 |
| `_openStopActionsWithShortcut`、收藏群組、時刻表、目的站、行程抽屜、`_mayDriveTripMonitor`、`_tripSessionsSent` | 所有敏感動作仍是當下的使用者手勢。選擇收藏群組、提醒確認及權限都由原生介面處理。沒有 `onLoad`、自動重播、清除行程、替換 session、讀定位或任意導航。遠端啟動和提醒的 ownership 邏輯保持不變。 |
| `HomeFavoritesView.departures`、`PackStationTile` | 只為確有路線＋站牌的列提供 `arrival`，保留原批次與過期機制、目的站文字及導航。收藏整站與純路線沒有相同資料契約，仍用原生列，不補假值。 |
| `PackLibrary` / `PackView`、`PackComposer`、`PackCatalog` | 單一嚴格 decoder 是 CLI、安裝、匯入及編輯預覽的入口。編輯只動分離草稿；預覽只有合成班次，不查車、存收藏或請求權限。原生復原鍵在作者子樹外，失敗只隔離仍在使用的那一版。 |

## 作者契約

沿用 `schema: 1` 的選填能力，**不改舊文件的位元、摘要、版號或預設行為**。不支援新欄位的舊版會拒絕，而不是默默略過。這是擴大已可表達的集合，不是對舊欄位賦予新含義。`pages` 仍是必要的公車入口。

以下是一份完整文件。兩種資料列都引用 `ticker`；時間由宿主解析，作者只能決定位置、框與大小。

```json
{
  "schema": 1, "id": "my.connection", "version": 1,
  "name": "轉車", "author": "Lin",
  "pages": [{"id":"go","title":"出發","blocks":[{"type":"departures"}]}],
  "components": [
    {"id":"ticker","body":{"type":"eta","times":"ring","size":54}}
  ],
  "surfaces": {
    "route": {
      "directions":"bottom",
      "header":{"type":"fleet"},
      "item":{"type":"row","children":[
        {"type":"field","bind":"stop","style":"title"},
        {"type":"use","id":"ticker"}
      ]}
    },
    "arrival": {
      "item":{"type":"row","children":[
        {"type":"use","id":"ticker"},
        {"type":"column","children":[
          {"type":"field","bind":"route"},
          {"type":"field","bind":"stop"},
          {"type":"field","bind":"direction"}
        ]}
      ]}
    }
  }
}
```

* `components` 為選填陣列，每個 `{id,body}` 宣告一個元件；id 規則同頁面。允許前向引用和跨表面重用。每次引用按**使用處**重新驗證作用域，拒絕循環、遺失、重複及未使用元件。沒有執行期文字替換。
* 編輯器從已展開、已限量的 IR 追溯 `use`，統計所有直接與間接使用（含互斥分支），不解析乘客資料或反查畫面上的站名。共用定義可選欄位、動作與條件取各使用處的交集；自身和引用自己的祖先不出現在連結選單。最終仍需整包驗證。選取框是合成預覽的繪圖裝飾，不改變尺寸、文字、實際使用者介面或分享內容。
* `surfaces.route.item` 必填。`header` 選填，跟當前方向捲動。`directions` 為 `top`（預設）、`bottom` 或 `picker`；`map` 為大螢幕 `start` 或 `end`（預設）；`gap` 0–20。`dock` 可放最多三個不同的路線動作，宿主與方向列一起保留，空間不足時收入選單。
* `surfaces.arrival.item` 適用於 `departures` 的收藏站牌與 `surfaces.station` 的路線到站列；至少需有其中一個來源。兩種 `item` 都接受同層 `tap: open | expand`，預設開原生功能。展開只切換當前項目的一個布林，不寫入安裝檔。
* `item` 中站名與 ETA 在每條可見路徑上必須各有且僅有一個，且**連同所有祖先皆不可加 `when`**。`arrival` 同樣要求路線、方向。兩個分支皆完整的 `choose` 可以重新排列必要欄位。`tap: expand` 必須有始終可用的 `open` 按鈕；用到 `expanded` 條件時，須有可抵達的展開操作。原生站牌選單、目前位置標記、提醒、警示、車輛選擇不可被剝奪。

### 節點

| `type` | 欄位與語意 |
| --- | --- |
| `row` / `column` / `wrap` | `children` 1–8 項。`gap`、`inset` 0–20，`radius` 0–32，`tone`: `plain` / `card` / `tint` / `ink` / `outline`；`align`: `start` / `center` / `end`。`row` 另可設 `fold` 0–900，低於指定可用寬度改為直排。即使不設，欄寬或字級不足也會自動折行，不能強制裁掉內容。 |
| `field` | `bind`: 共用 `route`、`direction`，項目 `stop`，路線 `stops`（站數），路線單站 `number`（當前列表的 1 起序號）。`style`: `caption` / `body` / `title` / `headline`。`ink`: `normal` / `muted` / `accent`。可指定 `size` 12–34（再套用包倍率及系統字級）、`bold` 布林、`align` start/center/end（佔滿可用寬度）。值來自目前上下文，沒有原始資料物件、任意路徑或自填的「還有幾分鐘」。 |
| `eta` | 僅項目。原生 badge，`times: filled / ring / plain`，`size` 48–76。 |
| `vehicles` | 僅路線單站，不可加條件、不可重複。使用宿主即時車輛及多車選擇器。若省略由宿主補在提示列。 |
| `fleet` | 僅路線 header，一次。依原站序提供有車的站，點擊跳到那一站。不以沒有資料推斷停駛。 |
| `button` | `action` 是下列列舉，`look`: `icon` / `label` / `filled`。名稱、提示、圖示、參數與可用性均由宿主提供。 |
| `icon` / `rule` | `icon.name` 為 `bus`、`stop`、`clock`、`arrow`、`transfer`、`flag`、`walk`、`rail`；`size` 16–40，可設 `ink`。`rule` 為水平細線。 |
| `use` | `id` 指向宣告的 `body`，無外部檔案或參數。 |
| `choose` | `test` 是與 `when` 相同的條件；`children` **恰兩個**，條件成立取第一個，否則第二個。兩邊可以交換順序、改尺寸、引用不同群組或提供不同操作。 |

所有節點可設 `weight`（在 row 中所佔的彈性份數，1–6）與 `when`（下列條件，可加單一 `!`；巢狀代表 AND）。視覺風格取自現有 `theme` 的具對比色對，沒有任意定位、負間距、遮罩、遠端字型或動態載入的圖片。

| 範圍 | `when` | `button.action` |
| --- | --- | --- |
| 全部 | `wide`（模板可用寬 ≥ 540dp）、`dark`、`expanded` | `expand` |
| 所有列 | — | `open`（原生站牌選單或實際到站目的地） |
| 路線 header 及單站 | `loading`、`hasVehicles`、`hasDestination`、`tripEnabled`、`paused` | `map`、`info`、`saveRoute`、`trip`、`nextDirection`、`jumpDestination`；這六個亦可放在 `dock` |
| 路線單站 | `first`、`last`、`odd`、`boarding`、`destination`、`hasAlert` | `favorite`、`schedule`、`remind` |

狀態是當次畫面的投影，不提供座標、個人資料、歷史、通知識別或手機感測器。`boarding` 只指明確選擇，不用定位推算；沒有「距離我 N 公尺」綁定。`paused` 是畫面暫停追蹤，不推論使用者實際是否上車。無法使用的敏感動作不執行，預覽不持有真實 callback。

`hasVehicles` 在頁首表示本方向仍有回報，在站列只看該站。取用核心的資料時間與 `maxRealtimeStopAge`，而非「這列何時捲進畫面」。有來源時間的車輛過期時，原生投影會同時撤下列內的車輛選擇器、車流位置與對應條件；使用單次到期通知，不依賴下一次網路回應或車流元件是否可見。缺少來源時間時沿用核心規則，不自造時間。過期的 ETA 由原生 `EtaBadge` 保留最後可信估計與更新提示，不由介面包替換成「停駛」。

### 先證明完整，再讓版面分岔

`when` 解決「有車才顯示圖示」，但不能安全地解決「平時先看 ETA，到了我的目的站這列要改成站名在上方」。若允許用 `when: destination` 與 `when: !destination` 各放一份必要欄位，編輯其中一個條件就可能讓整站消失。`choose` 將兩條互斥路徑放在一起，透過有限的集合合併驗證，而非暴力枚舉所有感測狀態。

* 編譯時在同一個已知狀態分叉。兩邊的必要欄位集合、ETA 與車輛插槽必須相同。**保證可用的按鈕取交集，能力申報與成本取所有分支**。條件不成立時也不能藏入無效操作、昂貴引用或循環。執行時只掛載命中的一側，不讓關閉的分支持有倒數或焦點。
* 例如，`item` 可寫成 `{"type":"choose","test":"destination","children":[{"type":"use","id":"alight"},{"type":"use","id":"normal"}]}`，兩個子元件都顯示真正的 `stop` 與 `eta`。也能把 `test` 改為 `wide`、`dark` 或 `expanded`。工作台的「依條件分岔」先複製一份完整節點，再分別編輯成立與否的版面；不需暫時關閉安全檢查。

### 乘客自己切換整條路線的閱讀方式

`expanded` 是一列的狀態，不能用它來同時改變整條路線。選用的 `surfaces.route.layers` 可宣告 1–3 個**路線內的顯示開關**，例如 `[{"key":"detail","label":{"zh":"顯示轉乘工具","en":"Show connections"},"initial":true}]`。`key` 同頁面 id 規則；`label` 為最長 24 字的本地化名稱，在同一語言內不得重複；`initial` 預設 false。開關必須有使用處。

`when:"layer.detail"`、`test:"!layer.detail"` 僅在此路線的 header 與 item 合法，可跨共用元件、跨兩個方向。宿主在方向列提供獨立選單；作者的標籤只出現在標明是顯示選項的選單，不在即時列中冒充文字或更改按鈕名稱。原生導覽和復原不能藏在開關下。開關不共享首頁 `flag.*`、不寫入旅程、歷史、偏好或分享檔，不送回作者；重新開頁或換包一律重設。預覽擁有自己的開關狀態。這是一次使用者手勢重新排列所有可見項目，不是要求新的車況、定位或地圖實例。

### 風險、實作順序與驗收

1. **編譯器先行**：沿用 16 KiB、JSON 深度 12、嚴格 key/數字檢查。最多 12 個共用元件，每棵樹展開後最多 36 個節點（含 `use`）、8 個按鈕、深度 8。先扣預算再遞迴，連隱藏分支也算。刪掉失效欄位、結構或引用不得產生可安裝的舊畫面。
2. **共用 renderer + 合成預覽**：同一棵樹在真實畫面和工坊使用。限制為固定來源列表、單層滾動軸、封閉動作，窄螢幕／大字自動降為垂直排列。錯誤監測只跟著模板子樹，不能把 API 暫時失效當作壞包。
3. **接進原生頁面**：以路線生命週期測試覆蓋多方向、刷新、選站、離開、錯誤、查看型提醒、還原及延後掛載。對比未啟用包時的請求數與到站有效性，榜單不新增輪詢。用長路線驗證只建構可見站，量測合法最大文件。
4. **讓人能創作**：視覺樹提供新增／移動／刪除、容器、欄位、動作、條件和共用元件。可以不寫 JSON 改變站牌資訊順序和第一個動作。在工作台選單站、全六站或跟隨行程，測試首末站、警示、提醒功能關閉等條件。視覺／JSON／CLI／市集共用驗證。至少交付兩份不修改 Dart 就能互換的作品，檢查繁中與英文、亮暗色、尺寸、語意和復原。
5. **下一步**：先在實機驗證低階裝置幀率、讀屏、極長路線、車輛與地圖前背景，再考慮把同一組組合語言帶到搜尋和鐵道。只有存在獨立隱私和有效性契約，才開放更多乘車狀態；不把 raw GPS、任意 callback、通知樣板或遠端 patch 當成後續通用解法。
