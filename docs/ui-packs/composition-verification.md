# 組合元件、即時路線與工作台驗收

本機 `feat/declarative-ui-packs`。基線為 #182 `043b90e` 合入 `main` `7abda19` 後的 `9473b66`。這不是遠端 CI、商店核准、部署、實機效能或真實班次的聲明。

## 2026-12-31（臺灣）補驗：首頁工具列與工坊書籤

應用與測試 `45b7a79`。操作圖見[收起與叫回工具列](README.md#把工具列的空間留給公車資訊)。

* **狀態與空間**：在「月台時計」收起整排，首頁內容上移的高度等於原工具列高度。來回切換仍是同一個分頁和收藏元件，測試資料源只有一次到站請求。另驗 320 dp／200% 英文、寬螢幕、重開、換包、舊手勢與偏好讀寫失敗。
* **書籤回歸**：用「車窗筆記」→ 從網址直接開工坊 → 關閉「顯示首頁介面包工具列」→ 重新整理工坊 → 打開「拇指車票」的預覽連結 → 返回。修正前，首頁從未出現卻寫入未確認標記，重新整理就退回原版。修正後仍是「車窗筆記」，工具列保持收起。另驗真正中斷首頁啟動、無法寫入標記仍會復原。自動化案例在 `test/ui_packs/{studio_test,pack_library_test}.dart`。
* **本機檢查**：`flutter analyze --no-pub` 無問題。全套 Flutter VM 1,330 項通過（本次不含覆蓋率）；下方相同八個 App Store 旗標測試檔 212 項通過、3 項略過。Web Worker 與版本檢查 11 項通過。
* **實際發行物**：以同樣的隔離工具建置 Android ARM64 profile APK，核對 41 份建置輸入、簽署者、AOT 版本戳、九份作品與 16 KiB ZIP 對齊。Web release ZIP 解壓後，用附帶的本機伺服器與獨立 Chrome 設定檔走過上述書籤流程、首頁重載、工坊開關兩個方向與隱藏時直接還原。430 × 915 視窗實測收回 40 CSS px。測試使用合成的已完成導覽偏好、封鎖外部服務（含 Firebase 模組）並供應本機測試字型，未測登入與真實裝置。

以下為 2026-12-30（臺灣）`ace4c7e` 的原始驗收紀錄。

## 乘客與創作者都能重現的檢查

1. 在「介面工坊」篩選「路線詳情」。沿線雷達、拇指車票、車窗筆記是三份不同 JSON，沒有套件專屬的 Dart 類別。預覽皆為同一條合成的 307。其他六份文件不變，不啟用任何包則仍用原版。
2. 「沿線雷達」從車流跳往有回報的站，換方向。改成「無車輛回報」時，不得有舊車輛入口；這不代表路線停駛。窄版的原生地圖從動作開啟，不要在範例預覽要求定位。
3. 「拇指車票」展開任一站，試設下車站。時間框與站名應換位，跳到下車站後可再次清除。試用時不寫入實際行程。選「未啟用乘車提醒」，提醒操作不再出現。
4. 「車窗筆記」的速讀與常用操作可分別開啟，切換方向仍保留設定，換包再啟用則回到初始值。實際路線保留原生還原入口、原生導航與地圖，不重新建立行程。
5. 另存並改編「拇指車票」。在元件工作台選擇全六站，點任一站的 `⋯`，修改共用定義。檢查兩個路線分支、切到共用的到站列，確認所有引用都有變化。復原、重做、回到主編輯器、檢查 JSON、預覽並匯出。範例站名、點選或開關狀態不得寫進匯出檔。

## 自動化與重現方式

使用 Flutter 3.44.0 / Dart 3.12.0。各項目有重疊，請勿將通過數量相加。

| 檢查 | 本輪結果 |
| --- | --- |
| 合入主線後、開始擴充前 | 工坊與相關交通基線 205 項通過。 |
| 後續主線相容性 | 在獨立目錄測試 `ace4c7e` 與後續 `main` `b533862`（#134）的 `git merge-tree` 結果，無衝突，重新產生的本地化檔案一致。工坊、路線詳情及兩個 Discord presence 測試檔合計 **283 項通過**。這是試合併，並未修改遠端分支或將後續主線納入已產出的 APK / Web。 |
| 全套 Flutter VM | `flutter analyze --no-pub` 無問題。`flutter test --no-pub --concurrency=1 --coverage --timeout=120s` **1,321 項通過**，含原生路線測試檔的 87 項，其中 21 項是 Studio 路線案例。 |
| 覆蓋範圍 | 全套 LCOV 不重複的 `DA` 行。`lib/ui_packs/` 共 34 檔，5,275/5,779 行（91.28%）。本輪核心 13 檔共 2,447/2,653 行（92.24%）：`ui_packs/{transit_*,pack_arrival,pack_health,pack_route,route_layers,route_sample}.dart` 與 `screens/route_detail_pack.dart`。這不是整個 App 的比例或分支覆蓋率。 |
| 目錄與相容 | 每份作品 × 2 語系 × 3 視窗，共 54 組；包含 320 dp／200% 字級、390 dp、1280 dp，掃描頁面與時段。路線預覽驗證六種乘車狀態，等車時遍歷所有圖層組合。另有 #178 七份舊稿轉換及顯示測試。 |
| 契約與發行 | 九份目錄文件及 `spec.md`、`composition.md`、`author-brief.md` 的三份完整範例通過 JSON Schema Draft 2020-12。Dart CLI 驗證九份作品，與 `043b90e` 的目錄執行 `--check-versions` 通過；原六份 Git 內容均未改動。結構、作用域、引用與預算仍以正式 decoder 為準。 |
| Android | ARM64 profile APK，API 24 起，獨立 `tw.avianjay.taiwanbus.flutter.studio`，名稱 `YABus Studio`。比對隔離建置的 39 份相關程式、翻譯、作品與作者規格，核對 APK 完整性、AOT、選檔 plugin、九份包、作者規格和測試簽署者（同先前的 Studio APK）。未宣告廣泛外部儲存／安裝其他 APK 權限，沒有安裝到使用者裝置。 |
| Android 原生測試 | `:app:testDebugUnitTest` 的 22 份 XML 報告共 **498 項通過、0 失敗、0 略過**。包括跨平台行程檔案契約、前景行程、桌面小工具、通知與 SQLite。這是 JVM / Robolectric，不是安裝 APK 後在手機上跑。 |
| Apple 相關 | 同一套測試工具以 `APP_BUILD_APP_STORE=true` 執行下方八個檔案，203 項通過、3 項按旗標略過。`python -m unittest discover -s ios/scripts` 12 項通過。**不是** Xcode 編譯、簽署或裝置驗證。 |
| Chrome 測試 | 跨執行環境解碼、互動、復原、定位與幾何共 8 項通過。Windows 下 Flutter Web **測試伺服器**的 URL 分隔符與資產路徑不符，在同版本的暫存工具副本中只調整兩處路徑正規化；測後還原。沒有變更專案、共用 SDK 或正式 Web 建置流程來配合測試。 |
| Web release | `flutter build web --release --no-pub --no-web-resources-cdn --no-wasm-dry-run` 成功，依[發行流程](marketplace.md)生成 9 項市集與版本戳記。64 個 app-shell 資源包含 9 份包和作者規格。壓縮後重新解壓，以 loopback 啟動，核對兩個語系頁面、9 個指定版本路徑與 9 個實際下載摘要。 |
| Web 瀏覽器操作 | 隔離 Chrome 在編譯成品上從 9 項篩至 3 項、下載三份新作並核對 SHA-256、開指定版本、展開車票、切換兩個圖層及方向。確認「只安裝」重載後仍是原版；另把下載的 JSON 經 Web 選檔流程重新匯入，確認有本機作者警語。 |
| Web 創作閉環 | 從指定版本的「拇指車票」另存並改編，直接點範例時間框，把 `time` 由 52 dp 純文字改為 63 dp 外框，切到到站列確認連動。以不提供 Web Share 的瀏覽器環境觸發實際檔案下載，重開工坊、匯入該 2,899 bytes 文件並在路線預覽檢查。再用 Dart CLI 驗證匯出檔；扣除作品資訊與這兩項樣式後，版面、綁定和操作結構與原稿一致。未呼叫作業系統分享對象。 |
| 離線與路由 | `node --test test/node_version_test.mjs workers/web/index.test.mjs workers/web/service-worker.test.mjs` 11 項通過。隔離 Chrome 預快取完成後切斷網路，確認 `/marketplace/` 和車窗筆記的 `/ui-packs?release=…` 均由 Service Worker 回應，可進入離線路線預覽並切成速讀。測試阻擋外部服務並由本機供應測試字型，離線測試停用推播 worker；未驗證實際登入、後端或線上推播。 |

```sh
flutter pub get
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 --coverage --timeout=120s
flutter test --no-pub --dart-define=APP_BUILD_APP_STORE=true test/app_store_build_test.dart test/favorite_groups_sync_test.dart test/onboarding_screen_test.dart test/settings_navigation_test.dart test/ui_packs/studio_test.dart test/ui_packs/pack_library_test.dart test/route_detail_screen_loading_test.dart test/ui_packs/transit_editor_test.dart
flutter test --no-pub --platform chrome test/ui_packs/pack_portability_test.dart test/route_path_points_test.dart test/web/user_location_browser.dart
flutter test --no-pub test/performance/ui_pack_benchmark_test.dart
```

Android 的一般 [profile 建置參數](verification.md#重跑與實機清單)不變。本機 Windows 在專案指定的 Gradle 9.3.1 編譯 `settings.gradle.kts` 時無法解析 `run` 等內建符號，因此在隔離的原始碼副本使用已安裝的 Gradle 9.6.0 / JDK 21 執行 `:app:assembleProfile`，沒有改 wrapper、套件鎖檔、正式簽章或主要工作目錄。這不是以原 wrapper 在所有平台成功建置的聲明。

若只取 Android 建置所需的子目錄，原生測試另需版本庫根目錄的 `test/fixtures/smart_route_plan_v1.json` 與 `test/fixtures/smart_route_reminder_log_v1.json`。第一次測試有 3 項讀不到共用檔、11 項 `SQLITE_CANTOPEN`。補回兩份原始測試檔，並只對 JVM `Test` 工作指定較短、有足夠可用空間的 `java.io.tmpdir`，離線重跑全部通過。未替換 SQLite 實作、修改斷言或排除測試。

另取 Flutter 測試子集時，務必保留 `test/flutter_test_config.dart`。第一次試合併驗證漏帶這份檔案，原生冬季降雪持續排程，12 個前景測試的 `pumpAndSettle` 無法結束。使用倉庫原有的季節測試時鐘後，以上 283 項全數通過，未修改實際時鐘或應用程式。

## 這一輪先重現、再修正的問題

* 家族資料將去返程對調、分頁數不變時，舊控制器的同步回呼曾清除下車站。現在依 `pathId` 重新定位，不製造一次「使用者換方向」。原版與套用包均測。
* 原版與介面包共用的車輛詳情在矮螢幕出現 13 dp 溢位。改用可捲動的安全區底板，並在 640 × 320、1.5 倍字級實際檢查釘選按鈕能被點擊。
* 車況過期後，舊版元件仍能留下單站車輛圖示。現在測「進畫面時已過期」及「停留途中到期」；車流、車輛選擇與 `hasVehicles` 分支同步退場，ETA 保持宿主語意。
* 同一幀還原後再重啟相同的安裝，舊確認框原能把下車站從 8 改成 4。以每次啟用身分阻擋舊手勢、儲存確認及延後復原；保留明確確認後正確設定提醒的正向案例。

## 資源與後續門檻

Windows 測試 VM，暖機 12 次後記錄 80 次解碼，全套含覆蓋率測試中的一次觀察：

| 文件 | 中位數 | p95 |
| --- | ---: | ---: |
| 1,290 bytes | 486 µs | 1,008 µs |
| 15,370 bytes，48 個首頁區塊 | 1,650 µs | 2,867 µs |
| 2,564 bytes，三棵各 36 節點的展開樹 | 1,241 µs | 1,931 µs |

這些數字僅是解析成本。160 站混合高度測試在首次畫面建立少於 20 列，跳到第 129 站後少於 24 列；驗證目標可點擊，沒有額外的拓樸與即時請求。其他測試涵蓋圖層切換後的可見站、單一地圖實例、已選目的站、提醒通知僅查看、原生群組選擇、時刻表與路線資訊對應的實際 repository 方法。使用假資料源，不是車機或真實車流壓測。

上線前仍須在手機實機比較原版與套用包的首屏、長列表快速滑動、60/120 Hz 幀時間、低記憶體回收及讀屏順序。另測 Android / iOS 實際地圖、定位權限、前背景乘車提醒、分享檔案與通用連結，並用正式發行工具核對目標平台。這些通過前，不擴大預設啟用或個人資料能力。
