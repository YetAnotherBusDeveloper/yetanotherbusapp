# YABus Pack 1 — 作者契約

選用擴充：[組合元件、路線頁與到站列](composition.md#作者契約)。沒有 `components`、`surfaces.route` 或 `surfaces.arrival` 的舊文件繼續走原本的 renderer。舊 App 不認得新欄位時會拒絕整份文件，不能只套用一半。

一份 UTF-8 JSON 文件就是一個包；沒有壓縮檔、資產路徑、網址、程式碼或額外權限。最小可用範例：

```json
{
  "schema": 1,
  "id": "my.first-ride",
  "version": 1,
  "name": {"zh": "上車吧", "en": "Hop on"},
  "author": "Lin",
  "pages": [
    {
      "id": "start",
      "title": "Go",
      "blocks": [
        {"type": "text", "bind": "clock", "style": "headline"},
        {"type": "actions", "layout": "grid", "items": ["search", "nearby"]},
        {"type": "toggle", "key": "show", "label": "顯示到站", "initial": true},
        {"type": "departures", "when": "flag.show", "layout": "board", "limit": 3}
      ]
    }
  ]
}
```

## 規則

* `schema` 固定為 1；`version` 是 1–999999 的遞增整數，不是 App 版本。發布後內容改變須加號。`id` 在同一來源唯一：小寫英文字開頭，再接小寫英文、數字、點或連字號，最多 48 字元。頁面 id、旗標 key 則不含點，最多 24 字元。
* `name` 必填（最多 48），`description` 可省（最多 160），`author` 是必填純字串（最多 40）。除 `author` 外所有顯示字串都可寫成單一字串或 `{"zh":"繁中","en":"English"}`。前後空白不構成內容。長度按 UTF-16 單元計算，不接受控制字元、雙向覆寫字元或無配對 surrogate。只顯示純文字。
* `pages` 為 1–5 頁，順序即頁籤順序，第一頁是起點。每頁需要唯一 `id`、`title`（最多 32）與非空 `blocks`。`icon` 可設為 `page`（預設）、`bus`、`rail`、`clock`、`walk` 或 `bike`，用於前往該頁的包內捷徑。`navigation` 預設 `tabs`；`stack` 透過 `page:<id>` 深入，所有頁面都要能從起點經引用抵達。返回由 host 提供。重訪已在路徑上的頁會退回那一層。
* 每頁可指定 `splitAfter`（整數 1 到本頁根區塊數減 1），例如 2 代表從第三個根區塊起排到右欄。條件隱藏的區塊仍計入位置。可用寬度 ≥ 840dp、字級合適且兩欄都有內容時才分欄，否則仍依序顯示。所有欄位共享同一捲動軸及每頁一個到站區塊的限制。
* `modes` 可省略；若提供，必須為 `["bus","metro","thsr","tra","youbike"]` 的完整排列。指定的是入口順序，不會自動開啟運具或權限。
* 可選 `theme`：`seed` 為 `#RRGGBB`（省略跟隨 App）；`shape` = `square` / `soft`（預設）/ `round`；`spacing` = `compact` / `regular`（預設）/ `airy`；`motion` = `fade`（預設）/ `none`。宿主無障礙設定優先。
* 選填外觀欄位：`theme.font` 為 `system` / `mono` / `serif`，`bold` 為布林，`scale` 為文字樣式倍率 100–130（整數百分比，不取代使用者字級）。`cardRadius` / `timeRadius` 為 0–40 整數，前者優先於 `shape`，後者受限於時間框寬度；`borderWidth` 為 0–4 整數，預設 0：卡片靠底色區分，不必加框線。只有 `light` / `dark` 而沒有 `seed` 時，以該配色的 `primary` 推導其餘顏色。
* `theme.light` / `theme.dark` 可個別指定首頁配色：`primary`、`onPrimary`、`background`、`surface`、`card`、`text`、`mutedText`、`border`、`headerText` 均為不透明 `#RRGGBB`；`header` 是 1–6 個這種色彩的陣列，供 `ink` 群組使用。底色不可顛倒系統亮暗，AMOLED 優先；指定的文字/底色組合或漸層不足 4.5:1 時會換色或回退到實色。導航、安全控制與原生警示不開放任意配色。

## 區塊

| `type` | 參數（除另標可省者外都必填） |
| --- | --- |
| `text` | `text`（最多 140）或 `bind` **擇一**。`bind`：`clock`（裝置本地時間）、`favorites.count`（全部收藏項目數）、`regions.count`（已選地區數）。可選 `style`：`eyebrow` / `headline` / `title` / `body`（預設）。 |
| `panel` | `blocks`：非空子區塊；只允許一層 panel，不含 `departures`。`tone`：`card`（預設）/ `soft` / `ink`。 |
| `actions` | `items`：1–8 個不重複的目的地。`layout`：`rows`（預設）/ `grid` / `pills`。名稱和圖示由 YABus 決定。 |
| `toggle` | 全包唯一 `key`、`label`（最多 64），選填 `initial`（布林，預設 false）。只變更這個包這次使用的狀態。 |
| `departures` | 原生收藏到站；一頁最多一個。可選 `limit`（1–8，預設 4），`layout`：`cards`（預設）/ `board` / `lines`；`times`：`filled`（預設）/ `ring` / `plain`。外框下方的短線是距離下次自動更新的比例，不是到站倒數。`limit` 控制可見列數，不分裂核心批次請求。`board` 與 `lines` 共用一個底面；`cards` 搭配 `limit: 1` 會把這班車放大成整頁主角。 |
| `divider` | 無其他參數。 |

所有區塊可加 `when`，值為 `dark`、`wide`（可用寬度 ≥ 680dp）、`hasFavorites`、`flag.<key>` 或 `time:HH:mm-HH:mm`，可加單一 `!` 表示相反。載入中不推論「沒有收藏」。所有引用（含隱藏分支）都必須存在。目的地只有 `search`、`favorites`、`nearby`、`map`、`metro`、`thsr`、`tra`、`youbike`、`page:<id>`。沒有自訂 URI、資料插值或隱式動作。

時段使用裝置本地 24 小時制，含起點、不含終點。`time:17:00-05:30` 從下午五點顯示至隔日清晨五點半之前。可用 `!time:17:00-05:30` 顯示相反時段。開始與結束不得相同；所有頁面合計最多 12 個不同的切換時間。預覽會列出所有切換點，作者應檢查每一段。只能改變可見性，不能要求推播、切頁或背景執行。

上限：每份 16 KiB UTF-8，原始 JSON 深度 12，總計 48 個區塊（含 panel 及子項）及 48 個目的地、每個 `blocks` 最多 16 個。拒絕重複 JSON key、未知欄位、錯誤型別與 null。每台裝置最多 8 個安裝，每個保留一版可回退。不將自填作者當作可信憑證。

## 原生頁面插槽

選填根欄位 `surfaces` 下的插槽互相獨立。例如：`"surfaces":{"search":{"input":"bottom","layout":"lines","badge":"trailing","fields":["route","stop","details"]},"station":{"sides":"overview","layout":"board","times":"ring"},"transit":{"mobile":"express","rail":"end"}}`。

### 運具導航 `transit`

* `mobile`：`bar`（預設）顯示全部五項；`express` 常駐 `modes` 前兩項和一個可開啟全部運具的選單。`rail`：寬版導航列在 `start`（預設）或 `end`。
* 不論順序，一律從公車開始。項目名稱與圖示是宿主的，在工坊預覽時點運具不會真正啟動服務。

### 搜尋 `search`

* `input`：`top`（預設）或 `bottom`（靠近拇指，在自訂鍵盤上方）。
* `layout`：`cards`（預設）或 `lines`。`badge`：`leading`（預設）、`trailing` 或 `above`。
* `fields`：`["stop","route","details"]` 的完整排列。第一個有資料的欄位最醒目。沒有符合站名時跳過 `stop`；其他資料不得隱藏或被作者替換。點擊仍由核心開啟同一筆搜尋結果。
* 省略整個 `surfaces.search` 就維持原來的搜尋頁。鍵盤、歷史、搜尋字串、空狀態、重試與權限始終在原生側。

### 整站 `station`

* `sides`：`tabs`（預設）依站位分頁；`overview` 以方向分區，捲動時保留該側標頭。恰有兩側、寬度足夠且字級合適時自動並排比較。
* `layout`：`cards`（預設）/ `board`（時間靠右）/ `lines`。`times`：`filled`（預設）/ `ring` / `plain`。
* 每一側仍可見，不能指定 `limit`、替換方向、混排班次或變更點擊目標。省略整個 `surfaces.station` 時維持原版。捷徑、更新按鈕、錯誤、即時來源、時間有效性、路線與站牌 ID 都不交給包。

## 貼上與 #178 草稿

工坊接受完整的 Markdown JSON 程式碼框、註解、成對智慧引號及尾逗號，會提示格式已整理。這是**輸入輔助**，非安裝格式。不能混入其他說明文字、重複 key 或未支援的動作。語法錯誤可見行號，未知欄位可見有限拼字建議；即時預覽可保留上次成功的畫面，但每次確認都必須重新驗證目前輸入。

工坊能將 [#178](pr-178.md) 的主題轉為本機包，接受其短/長十六進位色、RGB/HSL 及最多 32 個色彩變數（引用上限 8 層），使用不透明 RGB。`light` 與 `dark` 分開合併色彩；結構、字體與圓角以共用值加 `light` 為準。舊版的 `text.size` 轉為 100–130%，不縮小使用者字級。舊版 `times` 色值、`error`、`home.bar`、輸入框和按鈕半徑不取代安全或原生控制。轉成不同文件會有不同的內容衍生 id，安裝後可直接編輯產生下一版。兩種來源的上限均為 16 KiB；不會覆寫或自動啟用過去的草稿。

## 給人與 AI 的創作配方

先用一行話寫下「第一眼要知道什麼、第一個動作是什麼、如何回來」。以本頁規格和範例為唯一 API，讓工具**只輸出 JSON**，不提供真實收藏、行程、帳號或座標。建議先做單頁，檢查無收藏、窄螢幕、大字與深色，再加第二頁。不要冒充系統提示、廣告、官方服務、其他作者或其他公司的設計。驗證通過只是結構正確，仍需人工檢查文字、版權、操作與可讀性。
