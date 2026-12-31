# 介面市集：從投稿到乘客手機

目前的發行單位是一份**經審查的 Git 快照**。它有三個出口：App 的離線精選、輕量 Web 目錄和可攜的 JSON。沒有第二份範例內容，也沒有隨機評星、下載量或假作者帳戶。

## 乘客

* 在 `/marketplace/` 或英文版 `/marketplace/en` 瀏覽、篩選、下載。頁面不執行 JavaScript，也沒有遠端字型、追蹤或第三方圖片。配色由發行工具從已驗證的 seed 取出不透明 RGB；不接受 CSS 字串。
* 「互動預覽」開同站 `/ui-packs?release=<摘要>`。在同版 App 或 Web，這會比對本機隨附的文件，**不會下載新版、開啟原生交通功能或自動安裝**。不支援的版本可下載 `.json` 後在工坊主動匯入，再次通過嚴格驗證、預覽與確認。檔案匯入和隨附目錄使用不同的安裝命名空間。
* 預覽的資訊按鈕可查看來源與能力。更新時需留意作者改變、新增的原生捷徑及收藏資料需求。即使功能藏在某頁、開關、螢幕尺寸或時段後面，也會納入摘要。安裝後的回退、還原與回報見[乘客指南](README.md)。
* 「路線詳情」可篩出包含 `surfaces.route` 的作品。試用時先確認顯示的是範例資料，再切換行駛方向、候車／已選下車站、無車回報和所有圖層。預覽中的提醒只改變合成狀態，不能更改真實行程。
* 公開網址以對應版本**實際部署**為準。產生目錄或跑測試並不會發布到網站。PWA 第一次載入需要網路；已成功更新快取時，離線進入市集可由 App shell 接手顯示工坊的隨附目錄。

## 審查

作者按[投稿清單](../../.github/PULL_REQUEST_TEMPLATE/ui_pack.md)提交純資料 PR。維護者審查來源與授權，從 Git 歷史核對 id、作者及遞增版號。看文案和條件分支，不要只看截圖；確認不會模仿系統或商業 App、不誤導乘客、不宣稱虛構的服務或 ETA。使用「現在」旁的時間按鈕可覆核所有日內時段。編號或自填的 `author` 並不能證明身分。

`test/ui_packs/catalog_review_test.dart` 自動掃描每一份投稿，逐頁測繁中及英文、窄版 200% 字級、無收藏、寬螢幕、每個切換時間與搜尋／整站預覽。`marketplace_test.dart` 逐一解碼發布檔並驗證連結，涵蓋文案編碼、隱藏能力及重複 id。結構檢查不取代人工審核。目前限制 32 份隨版作品，超過之前需加分頁與延遲載入。

檔名使用小寫字母開頭，後續可含小寫字母、數字、點和連字號，副檔名 `.json` 前最多 48 字元。PR 會取出 base commit 的精選目錄，以 **id** 比對而不是檔名；同 id 內容有變就必須提高整數版號，改檔名不能繞過。只調整縮排不必改版號。可用 `dart run tool/build_ui_pack_marketplace.dart --check-versions <舊版資料夾>` 在本機重跑。核對已下架作品與多年前使用的 id 仍需檢查 Git 歷史。

## 建置

使用專案 Flutter 與 Node 版本，從 repository 根目錄開始。增刪原生或 Web plugin 後請使用乾淨的建置環境；舊的 Flutter 增量快取可能保留過去的 plugin registrant，造成選擇檔案時無反應。

```sh
flutter pub get
flutter test test/ui_packs
flutter build web --release
dart run tool/build_ui_pack_marketplace.dart
node scripts/stamp-web-build.mjs
npm ci
npm run verify:web
```

* 建置及發行 workflow 在 Flutter 編譯後、Web 版本蓋章之前執行相同的 Dart 發行工具。只寫入 `build/web/marketplace/`。若來源與 Flutter 成品不同步、包重複、超出預算、輸出有未知檔案或殘留已下架的下載，工具會失敗而非自動清除檔案。請以乾淨的 `build/web` 重建。
* `npm run verify:web` 用專案鎖定的 Wrangler 在 loopback 啟動本機 Worker，驗證靜態頁、索引、每一份下載的 SHA-256、事件關聯檔及既有深層連結。這一步不部署。一般瀏覽可在建好後使用原本的 `npm run serve:web`。
* 上架前在新的瀏覽器設定檔依序測試下載、預覽、只安裝、重新載入、匯入剛下載的檔案、檢查「未經驗證」說明。缺少某個版本時應停留在工坊，不得自動替換。

## 讀取契約

`/marketplace/index.json` 為 UTF-8，`format`（索引版本）與 `schema`（文件版本）獨立。目前均為 `1`。每個 `releases` 項目有：

| 欄位 | 契約 |
| --- | --- |
| `id`, `version`, `name`, `author`, `description?` | 由文件衍生。顯示文字按純文字處理，雙語欄位有 `zh` / `en`。 |
| `sha256`, `bytes`, `file`, `preview` | `file` 是相對於索引的 `<sha256>.json`，恰為 `UiPack.source` UTF-8 位元組，不加行尾。`preview` 是只含同一摘要的站內工坊路徑。SHA-256 避免內容混淆，**不能驗證發布者**。 |
| `pages`, `navigation`, `modes`, `split`, `surfaces` | 頁數、導航、完整運具順序、是否分欄、所用的原生視圖（含 `route`、`arrival`）。 |
| `transitActions` | 組合樹中明確宣告的按鈕與方向列入口；含共用元件及 `choose` 的兩側，不含綁定參數、點擊紀錄或啟用開關值。 |
| `usesFavorites`, `liveDepartures`, `bindings`, `shortcuts`, `timeChanges` | 靜態宣告的需求；沒有實際收藏、使用者、站位、搜尋、行程或目前時間。時間以本地 `HH:mm` 逐一列出。 |

索引只代表目前上架的一版。撤下文件並重建，下一次發布就停止列出與提供該下載；這不會抹掉使用者已存的副本。公開服務的緊急撤回、獨立簽章、作者驗證、評價治理等是[後續階段](design.md)，不能用此索引直接替代。
