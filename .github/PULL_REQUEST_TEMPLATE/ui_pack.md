## UI Pack 投稿 / Submission

* 使用情境與第一個動作 / Who is it for? What do they see and do first?
* 文件路徑、id、版號 / File, stable id and version:
* 新增或更新 / New or update (link previous release, explain changed capabilities):
* 作者、原作或改編來源、授權 / Author, provenance, credits and distribution rights:
* 使用哪些資料與原生頁面 / Data needs and surfaces:

### 驗收 / Review checklist

- [ ] 只提交原創或有權分發的素材，不仿冒系統、服務、作者或商業 App。No imitation, misleading claims, ads or personal data.
- [ ] 已通過 `dart run tool/ui_pack.dart <file.json>` 及 `flutter test test/ui_packs`。New content has a new version.
- [ ] 檢查了繁中、英文、亮暗、窄螢幕、大字與無收藏。Tested all pages, conditional branches, navigation and return.
- [ ] 若自訂路線或到站列，已檢查兩個方向、時刻載入、無車回報、選定目的站、收合、圖層與還原；兩側條件均保留真實站名和 ETA。Reviewed both branches, shared components, real action labels and the native fallback.
- [ ] 若附圖片，僅使用範例資料。Previews contain no real journeys or locations.
- [ ] 維護者：核對作者與 id、修改權、授權、資料差異和操作可讀性。Reject unexpected code or workflow changes in data-only submissions.
