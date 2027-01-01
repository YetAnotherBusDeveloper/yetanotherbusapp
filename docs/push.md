# YABus 推播與 Discord：設定及驗收

需配合新版 [BusAPI 推播後端](https://github.com/YetAnotherBusDeveloper/busapiserver/blob/main/PUSH.md)。以下是**操作與驗收步驟**，不是已完成的 Apple 簽署或實機測試紀錄。

## 支援範圍

| 功能 | Android | iOS | Web |
| --- | --- | --- | --- |
| 公告、App 到站提醒 | FCM；前景本機顯示 | FCM → APNs；前景由系統顯示 | FCM；前景瀏覽器通知、背景由 SDK 顯示 |
| Discord 授權與撤銷 | 同一套帳戶核准頁，App 可查裝置及解除 Bot 連結 | 同左 | 同左 |
| `/track` | 由使用者點通知，檢查權限後開始 | 點本體或解鎖後「檢視乘車要求」，確認或拒絕 | 不提供追蹤目標 |
| 無通知時開啟 App 詢問 | 獨立本機選項，預設關 | 同左 | 不支援 |
| 提醒點擊 | 該站路線頁，不取代已追蹤行程 | 同左 | 同源路線頁 |
| 路線推送（`route_share`） | 僅檢視的路線頁，回報已開啟 | 同左 | 前景點擊同左；背景由 SDK 開同源路線頁，不回報 |
| 已開始的乘車追蹤 | 原生前景服務 | 原本的背景定位、Live Activity 和本機提醒 | 無原生背景追蹤 |

AI 用戶端（ChatGPT、Claude 等，經 BusAPI `/mcp` 授權）與 Discord Bot 共用同一套要求、提醒與推播：AI 傳來的乘車要求一樣要在手機上確認，提醒一樣出現在 App 與 Discord。AI 可另外把一條路線（可含方向與站牌）推送到指定裝置；通知文字由 BusAPI 依靜態資料產生，點開只檢視路線，不啟動追蹤。只有宣告 `route_share` 能力的新版 App 會被列為推送目標；舊版 App 收不到也不受影響。

Bot 整合與 Android Discord Rich Presence 是兩種不同功能。`/yabus link` → 帳戶網頁登入、連結同一個 Discord OAuth 身分並核准 → 手機登入**相同 YABus 帳號**。在「設定 → 使用與更新」開啟帳號推播與背景乘車提醒，再到「帳號 → Discord Bot 與裝置」展開確認。`/track` 在 Discord 從符合能力的裝置中選一台；`/remind add` 選 App 通道會通知所有啟用的登入裝置，Discord 通道另送私訊。`/yabus unlink` 或帳號頁解除連結會取消待處理要求，不會停止已開始的本機行程。

## Firebase、Apple 與 CI

1. **伺服器先行**：先讓 primary/replica 支援 `message.fid` 和 `message.token`，舊 APNs 保持開啟。不要先發新版 Android 或 Web。先在隔離環境驗收，再於正式後端設定 `FCM_IOS_ENROLLMENT_ENABLED=true`。新安裝未開放時 503 不會刪除舊 APNs 訂閱。
2. **Firebase Console**：確認現有專案 `yabus-111c1` 的 Android、Web 及 BusAPI service account 一致，啟用 Cloud Messaging HTTP v1，保留 Web Push VAPID 公鑰。新增或確認 Apple 主程式 Bundle ID `tw.avianjay.taiwanbus.flutter`（區分大小寫），不要誤選 Widget、Watch 或並存版。下載該 App 的 `GoogleService-Info.plist`。在 Project settings → Cloud Messaging → Apple app configuration 設定 APNs authentication key、Key ID、Team ID；確認授權涵蓋 Sandbox 和 Production，若採環境限定金鑰則分別設定。不要啟用 Analytics、廣告或送達資料匯出來測推播。
3. **Apple Developer**：確認主 App ID 啟用 Push Notifications，建立或確認具適當 topic 與環境的 APNs 驗證金鑰，建議與 Apple 登入分開管理。只把 APNs 私鑰交給 Firebase（舊 provider 另保留原設定）。更新開發與 App Store Connect provisioning profile；主程式 `aps-environment` 要與簽章一致。保留原本 App Group、Sign in with Apple、Associated Domains、定位、Live Activities 和 Watch 配對。主程式 Background Modes 保留 location 並包含 fetch、remote-notification，但不依賴背景推播啟動行程。
4. **本機 macOS**：使用專案 Flutter 3.44.0、Dart 3.12、CocoaPods；放 `ios/Firebase/GoogleService-Info.plist`（gitignored）後執行 `flutter pub get`、`flutter run --flavor YABus`。Xcode 只在主程式打包經驗證的 client 欄位。未提供設定時，開發與未簽名建置可用，但沒有 FCM，不改以直接上傳 APNs 當備援。`YABUS_APNS_ENVIRONMENT` 是 **Xcode build setting**，Debug／Profile 為 `development`，Release 為 `production`；本機以開發描述檔簽 Release 須覆寫成 `development`，不再傳同名 Dart define。FlutterFire 以簽署描述檔判斷 APNs 類型，App 以同一 build setting 標示遷移用環境。
5. **GitHub Actions**：新增 `IOS_FIREBASE_PLIST_BASE64` Secret（上述完整 plist 的 Base64，直接貼至 Secret，不要寫進指令、日誌、PR 或 artifact）。無新增 Variables。PR 不取用它；受信任的 unsigned build 可選用；簽署 TestFlight／App Store 的工作強制要求，匯出後再檢查主程式設定、環境、簽署和各 extension 未夾帶 Firebase 設定。沿用 README 中憑證、四份 profile、App Store Connect 與 Google 登入 Secrets；只有主程式 profile 在權限改動時需要換。不要把 APNs `.p8`、服務帳號或登入金鑰加入此 Secret。client API key 會在 App 內，可在 Google Cloud 依平台與必要 API 限制，不是伺服器憑證。

## 實作與資料

- **Apple 相依版本**：只在本專案以 `flutter.config.enable-swift-package-manager: false` 使用 CocoaPods。Flutter 3.44 可用的 Google Sign-In 9 需要 GTMSessionFetcher 3，與 Firebase Apple 13 的 SwiftPM 條件（4 以上）無交集。FlutterFire 的 CocoaPods 版固定在支援 FID 的 Firebase Apple 12.19.3。不要直接 `pod update` 或手改 Firebase 版本。待可共同升級 Flutter、Google Sign-In 10 及 macOS 部署下限，再重測 SwiftPM、登入與通知。參考 [Flutter 套件管理](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers)。
- `FirebaseBootstrap` 保留 Android／Web 初始化，iOS 使用包內設定。新三平台使用 FlutterFire 17 `register()`、`onRegistered`、`unregister()`、`onUnregistered`，**不與舊 token API 混用**。Apple 要等 `getAPNSToken()` 可用。上傳的 APNs 比對資料只有小寫十六進位值的 SHA-256 及環境。新安裝在 BusAPI 成功註冊後，才把 FID、平台、語言及能力綁定目前登入；輪替和偏好依序寫入。裝置金鑰不是帳號權杖，不依裝置名稱推測身分。
- `UNUserNotificationCenter` 保留 FlutterAppDelegate 與 swizzling，啟動時呼叫 FlutterFire 的 UIScene 設定。舊 APNs 公告不帶 `gcm.message_id`，只走原生相容分支。Scene 冷啟動、`getInitialMessage()` 及 `onMessageOpenedApp` 合併去重。`flutter_local_notifications` 一次登記乘車要求與本機上車確認類別；通知點擊不會假造「我已上車」。Watch／Wear OS 不直接收 FCM。
- 到站提醒與路線推送只導向路線，使用同一個僅檢視的路線頁（不預先設定或啟動追蹤，除非使用者在頁面上自行選站）。路線推送註冊時宣告 `capabilities.route_share=true`；舊版 BusAPI 以 422 `invalid_capabilities` 拒絕時，App 改以不含該鍵的能力重新註冊。點開後向 `POST /api/v1/account/route-shares/{id}/opened` 回報，失敗不影響開啟。遠端乘車要求以裝置登入查證伺服器的要求、路線與上下車站，啟動前再確認。只在前景且使用者選擇後執行；已有另一行程時另外詢問。FCM 接受、點擊、實際開始是三個不同狀態。離線時可重試，不以通知內容自行啟動。系統清除程序可能遺失記憶體內尚未送出的回報；不可據此推定行程狀態。
- App Store Connect 的 App Privacy 請核對 **Identifiers → Device ID、User ID** 和 **Usage Data → Product Interaction**（乘車要求回報；App Functionality、帳號通知會連結使用者、不用於追蹤），並依整個 App 既有行為複核使用者選擇的路線／站點、其他內容和 Location。App 的 `PrivacyInfo.xcprivacy` 不能取代商店問卷；同時核對 Play Data safety 的裝置識別、帳號功能和服務供應商處理。iOS 使用 `FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED` 並跳過 Dart analytics。推播文字可能含站名，請依需要隱藏鎖定畫面預覽。App 和網頁的隱私權政策由 BusAPI `PRIVACY.md` 提供。

## 驗收清單（測試帳號、測試後端及實機）

1. **環境與遷移**：先在舊 TestFlight 註冊、送 iOS 限定公告。原機升級，不重裝，測試 gate 關閉／網路斷線再恢復。gate 開啟後重新開啟 App；檢查彙總由舊 APNs 減一、新 FID 增一，單一公告只出現一次。另測 Debug、Profile、TestFlight、Store 簽署，核對 development、production 實際簽章。不要在測試紀錄貼出權杖。
2. **生命週期**：iPhone 前景、背景、鎖定、從程序已終止點通知各測公告、`/track`、`/remind add`。點擊開正確頁或確認框，一則不出兩個畫面。未點擊、僅滑掉、強制結束或專注模式下不得自動開始定位；系統不保證通知送達。另開前景詢問測 `pending`，關閉後不應有後備詢問。
3. **遠端操作**：同帳號登入 iPhone、Android、Web。只選 iPhone，驗證其他機器不開始。拒絕→`declined`；核准並取得權限，確認實際 Live Activity 後才有 `started`；定位拒絕、背景提醒關閉、路線消失分別不應回報成功。重點、逾期、替換要求、Discord 取消或取消連結、換帳號、離線都不能啟動舊要求。已有另一行程時拒絕替換，保留原行程。檢查 Bot 狀態更新，不只看 FCM 受理數。
4. **偏好與復原**：拒絕通知、從系統設定重新允許、關閉公告或帳號其中之一、關閉兩者、登出／離線登出再連線、重裝、FID 輪替，逐次核對裝置列表及實際通知。Web 另測已開分頁／背景和同源連結。驗證舊版 Android／Web 仍可用 token。
5. **本機回歸**：先關遠端推播或不提供 Firebase 設定，實際上車時分別測「我已上車」、「還沒上車」，確認本機到站、背景定位、結束、Live Activity、Apple Watch、Android 前景通知、Wear OS 仍正常。再開 FCM 同時送公告和到站提醒；不得取消或重設既有行程。
6. **回退**：暫停新版發佈、關閉新 iOS 遷移入口，不回退到不懂 FID 的後端。舊 TestFlight 重新開啟並送回同一 APNs token＋環境才會切回舊公告。不相符或重裝無法可靠配對時，不以同帳號刪除其他裝置。舊版到期、觀察及回退窗口結束後，依 BusAPI 手冊停用並移除 legacy。

依據：[FlutterFire](https://pub.dev/packages/firebase_messaging) · [Firebase Flutter 設定](https://firebase.google.com/docs/cloud-messaging/flutter/client) · [接收與點擊](https://firebase.google.com/docs/cloud-messaging/flutter/receive) · [FID 遷移](https://firebase.google.com/docs/cloud-messaging/migrate/tokens-to-fids) · [Apple 互動通知](https://developer.apple.com/documentation/usernotifications/declaring-your-actionable-notification-types) · [背景限制](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app) · [Apple 簽署環境](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment) · [Firebase 資料揭露](https://firebase.google.com/docs/ios/app-store-data-collection)
