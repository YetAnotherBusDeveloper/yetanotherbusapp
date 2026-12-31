# 介面工坊驗收紀錄

**2026-12-30**：請先看[組合元件、即時路線與工作台驗收](composition-verification.md)。該輪以 #182 加 `main` `7abda19` 為基線；下列數字、APK 和平台狀態是首次交付時的歷史記錄，不能代替本輪驗收。

## 第一輪：首頁、工坊與市集

驗收日期：2026-12-28（臺灣）。應用與建置工具版本 `48a8381`，包含主線 `6924e77`。這是 feature branch 的本機結果，**不是已部署或通過商店審查的聲明**。

## 已交付範圍

* [路線圖](design.md) A–D：原版預設、可攜文件與編譯器、安裝／確認／回退／隔離、實際交通資料與原生動作、作者工具、審查及發行流程。預覽不掛真實資料服務。
* E 的第一批：手機／桌面運具導航、公車首頁、搜尋、整站。重用原生收藏到站與 ETA。桌面分欄、狀態、時段、主題及搜尋欄位皆由同一份文件決定。
* F 的唯讀出口：雙語 Web 目錄、公開版本索引、下載、指定版本預覽。投稿走 Git PR 和人工審查。尚無遠端自動更新、作者驗證、伺服器評分與評論；請勿把靜態索引當成簽章或授權。

## 測試與觀察

| 檢查 | 此次結果 |
| --- | --- |
| Flutter 3.44.0 / Dart 3.12.0 | 改動前的啟動／設定／首頁／導航基線 68 項；完成後 `flutter analyze --no-pub` 無問題，完整 `flutter test --no-pub --concurrency=3` **1,180 項通過**。 |
| 目標測試與覆蓋 | 工坊、搜尋、整站、運具共 145 項通過。LCOV 中 `lib/ui_packs/` 22 個檔案覆蓋 3,015/3,305 行（91.23%）；含 `lib/widgets/transit_navigation.dart` 為 3,148/3,438（91.56%）。僅為這些模組的行覆蓋，不是整個 App。 |
| App Store 編譯旗標 | `APP_BUILD_APP_STORE=true` 下，商店行為、收藏同步、首次啟動、設定、工坊與安裝庫共 94 項通過，3 項依既有旗標條件略過。`python -m unittest discover -s ios/scripts` 12 項通過。不是 iOS 原生建置。 |
| Android | 產出 ARM64 profile APK，API 24 起，識別碼 `tw.avianjay.taiwanbus.flutter.studio`、標籤 `YABus Studio`。用 `apksigner` 確認與初版測試 APK 同一簽署者，檢查 manifest、App Link、AOT 程式、選檔 plugin、6 個包、作者規格與壓縮檔完整性。未宣告廣泛外部儲存或安裝套件權限。沒有安裝到使用者的裝置。 |
| Web | 原版 SDK `flutter build web --release` 成功。以實際發行檔在隔離的 Chrome 開啟中英文市集、切換亮暗、篩選、下載、核對摘要、點入指定預覽、檢查時段與兩側站牌、只安裝、重載、選擇剛下載的 `.json` 並確認本機來源警語。測試阻擋外部服務並替換字型請求，並非線上交通或登入測試。 |
| Web Worker | `node --test test/node_version_test.mjs workers/web/*.test.mjs` 11 項通過。Node 24.22.1、專案鎖定的 Wrangler 4.99.0 在 WSL 本機通過 `scripts/verify-web-routing.mjs`，含兩個市集入口及全部 6 份下載摘要。Web app-shell manifest 含 6 份文件與作者規格。隔離 Chrome 完成 precache 後切離線，確認 `/marketplace/` 回到工坊，指定摘要的連結仍顯示正確預覽，兩次導航皆由 Service Worker 回應。這項測試提供本機字型並停用推播 worker。 |
| Chrome 測試 | 幾何、定位、編碼、檔案上限、啟用、事件、重啟與還原共 7 項通過。Windows 的 Flutter 測試伺服器處理 URL 分隔符有差異，使用暫存的 flutter_tools 副本修正兩處測試路徑。沒有修改專案的 Flutter SDK 或測試內容。上述實際 Web 發行版及 Chrome 操作不使用這個副本。 |
| 編譯與相容性 | 6 份隨附文件、2 份文件範例通過 JSON Schema 2020-12 檢查。#178 的 7 份主題均轉換、重新解碼及雙亮度渲染；CLI 拒絕覆寫既有輸出。6 份隨附加 7 份轉換稿都以正式 decoder 重新讀取。 |
| 版本沿用 | 與初版 `ff22d27` 比對：月台時計、慢遊城市、夜市散場升至 v2；只看這班、紙本時刻表維持 v1；通勤三幕新加入。以初版實際文件測試手動更新、前一版預覽與回退。不同來源的相同 id 不會互相覆蓋。 |

### 成本與停止線

單獨執行 `flutter test test/performance/ui_pack_benchmark_test.dart`，12 次暖機後取 80 次解碼樣本。1,290 bytes 的文件中位數 543 µs、p95 1,234 µs；15,370 bytes／48 個區塊的文件中位數 1,609 µs、p95 2,863 µs。這是 Windows 測試 VM 上的**解析成本**，不是手機幀率、冷啟動改善或效能承諾。

回歸測試另外檢查：未選包啟動只讀選用指標，不讀整座書架；改變寬度穿越雙欄與側欄斷點仍保留同一個到站元件、同一組批次查詢；隱藏或跳到原生頁時停止輪詢；切換模式不重建無關運具；搜尋結果及整站點擊保留原路線、站牌、方向與目的站。儲存滿載、中斷啟動、舊回呼、錯置的選用指標、資料損壞和子樹錯誤都要退回可用狀態。

## 重跑與實機清單

從 project root 執行。版本須與 CI 一致，首次取得專案或增刪 plugin 後請先 `flutter pub get` 並使用乾淨的原生及 Web 建置輸出。

```sh
flutter analyze
flutter test --concurrency=3
flutter test --coverage test/ui_packs test/search_stop_search_test.dart test/station_passby_test.dart test/transit_navigation_test.dart
flutter test --dart-define=APP_BUILD_APP_STORE=true test/app_store_build_test.dart test/favorite_groups_sync_test.dart test/onboarding_screen_test.dart test/settings_navigation_test.dart test/ui_packs/studio_test.dart test/ui_packs/pack_library_test.dart
flutter test --platform chrome test/ui_packs/pack_portability_test.dart test/route_path_points_test.dart test/web/user_location_browser.dart
```

Android 隔離測試的一般命令（在單獨的 PowerShell 工作階段）：

```powershell
$env:APP_ID_SUFFIX = '.studio'
$env:APP_BUILD_AAB = 'true'
flutter build apk --profile --split-per-abi --target-platform android-arm64 --dart-define=APP_BUILD_AAB=true
```

這次在 Windows 上專案固定的 Gradle 9.3.1 連獨立最小 Kotlin DSL 設定也無法編譯，改在隔離的建置目錄用已安裝的 Gradle 9.6.0、JDK 21、`:app:assembleProfile` 和相同的參數產生 APK；未變更 repository wrapper 或使用正式版簽章。Windows 的 workerd 啟動異常，改以 WSL 跑相同鎖檔及驗證腳本，沒有改用線上 Worker。Web 選檔曾因舊增量 registrant 未包含 plugin 而失敗，重新產生後以真正的檔案選擇事件驗證。

**正式發行前仍需：**

1. Android 實機檢查系統文件提供者、手勢安全區、點擊到站、返回、切換模式、還原及殺掉程序後重啟。另確認獨立識別碼的地圖及登入服務；`.studio` 不使用正式 App 的本機資料。
2. macOS runner 依原有工作流產生 iOS 設定、執行 CocoaPods 整合並核對 `Podfile.lock`，編譯 YABus、執行 `YABusTests` 與 iPad 分享面板／Universal Link／VoiceOver 檢查。Windows 無法替代 Xcode；未手寫 pod checksum 或宣稱已通過 Apple build。
3. 發布對應 Web 版本與網域關聯檔後，實機從通訊軟體點連結檢查接管及降級。手機實測低記憶體、60/120 Hz、斷網與恢復、連續查車以及最大合法文件；未符合原生基線前不擴大預設啟用範圍。
