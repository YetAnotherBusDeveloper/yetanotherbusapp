# YABus Pack 1 — 作者契約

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
* `modes` 可省略；若提供，必須為 `["bus","metro","thsr","tra","youbike"]` 的完整排列。指定的是入口順序，不會自動開啟運具或權限。
* 可選 `theme`：`seed` 為 `#RRGGBB`（省略跟隨 App）；`shape` = `square` / `soft`（預設）/ `round`；`spacing` = `compact` / `regular`（預設）/ `airy`；`motion` = `fade`（預設）/ `none`。宿主無障礙設定優先。

## 區塊

| `type` | 參數（除另標可省者外都必填） |
| --- | --- |
| `text` | `text`（最多 140）或 `bind` **擇一**。`bind`：`clock`（裝置本地時間）、`favorites.count`（全部收藏項目數）、`regions.count`（已選地區數）。可選 `style`：`eyebrow` / `headline` / `title` / `body`（預設）。 |
| `panel` | `blocks`：非空子區塊；只允許一層 panel，不含 `departures`。`tone`：`card`（預設）/ `soft` / `ink`。 |
| `actions` | `items`：1–8 個不重複的目的地。`layout`：`rows`（預設）/ `grid` / `pills`。名稱和圖示由 YABus 決定。 |
| `toggle` | 全包唯一 `key`、`label`（最多 64），選填 `initial`（布林，預設 false）。只變更這個包這次使用的狀態。 |
| `departures` | 原生收藏到站；一頁最多一個。可選 `limit`（1–8，預設 4），`layout`：`cards`（預設）/ `board`。`limit` 控制可見列數，不分裂核心批次請求。 |
| `divider` | 無其他參數。 |

所有區塊可加 `when`，值為 `dark`、`wide`（可用寬度 ≥ 680dp）、`hasFavorites` 或 `flag.<key>`，可加單一 `!` 表示相反。載入中不推論「沒有收藏」。所有引用（含隱藏分支）都必須存在。目的地只有 `search`、`favorites`、`nearby`、`map`、`metro`、`thsr`、`tra`、`youbike`、`page:<id>`。沒有自訂 URI、資料插值或隱式動作。

上限：每份 16 KiB UTF-8，原始 JSON 深度 12，總計 48 個區塊（含 panel 及子項）及 48 個目的地、每個 `blocks` 最多 16 個。拒絕重複 JSON key、未知欄位、錯誤型別與 null。每台裝置最多 8 個安裝，每個保留一版可回退。不將自填作者當作可信憑證。

## 原生頁面插槽

選填根欄位 `surfaces` 目前只接受 `search`。例如：`"surfaces":{"search":{"input":"bottom","layout":"lines","badge":"trailing","fields":["route","stop","details"]}}`。

* `input`：`top`（預設）或 `bottom`（靠近拇指，在自訂鍵盤上方）。
* `layout`：`cards`（預設）或 `lines`。`badge`：`leading`（預設）、`trailing` 或 `above`。
* `fields`：`["stop","route","details"]` 的完整排列。第一個有資料的欄位最醒目。沒有符合站名時跳過 `stop`；其他資料不得隱藏或被作者替換。點擊仍由核心開啟同一筆搜尋結果。
* 省略整個 `surfaces.search` 就維持原來的搜尋頁。鍵盤、歷史、搜尋字串、空狀態、重試與權限始終在原生側。

## 給人與 AI 的創作配方

先用一行話寫下「第一眼要知道什麼、第一個動作是什麼、如何回來」。以本頁規格和範例為唯一 API，讓工具**只輸出 JSON**，不提供真實收藏、行程、帳號或座標。建議先做單頁，檢查無收藏、窄螢幕、大字與深色，再加第二頁。不要冒充系統提示、廣告、官方服務、其他作者或其他公司的設計。驗證通過只是結構正確，仍需人工檢查文字、版權、操作與可讀性。
