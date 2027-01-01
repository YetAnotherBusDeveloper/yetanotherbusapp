
<img src="assets/branding/icon.png" width="90" height="90">
<h1>YetAnotherBusApp</h1>


現代化跨平台公車動態查詢 App

<p align="left">
  <a href="https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/actions/workflows/build.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/YetAnotherBusDeveloper/yetanotherbusapp/build.yml?branch=main">
  </a>
  <img src="https://img.shields.io/github/license/YetAnotherBusDeveloper/yetanotherbusapp">
  <img src="https://img.shields.io/github/stars/YetAnotherBusDeveloper/yetanotherbusapp">
  <img src="https://img.shields.io/github/downloads/YetAnotherBusDeveloper/yetanotherbusapp/total">
</p>

## 關於專案

YetAnotherBusApp（YABus）是一個以 Flutter 開發的跨平台公車動態查詢應用程式。

目標提供：

- 更直覺的使用體驗
- 更美觀的介面設計
- 支援多平台運行
- 開放原始碼、社群共同維護

目前支援：

- Android
- iOS
- Apple Watch（watchOS 10 以上，可透過 Wi-Fi 或行動網路獨立使用）
- Windows
- macOS
- Linux
- Web

## 功能特色

### 路線與站名搜尋

- 同一個搜尋框同時查路線與站名，不必切換模式；站名也能用英文、含數字的名稱查詢。
- 支援中英文站名及「台／臺」寫法，例如「市政府」、「City Hall」、「台北車站」。
- Web 版與尚未下載資料庫的裝置可直接使用線上站名搜尋；已有的離線資料仍優先使用。
- 結果保留路線方向與符合的站牌，點選後直接開啟對應路線與站牌；不需要先授予定位權限。
- 多地區的線上查詢合併成一次請求；部分地區失敗時保留可用結果並提供重試。

線上站名搜尋需要後端提供 `GET /api/v1/stops/search`。發布此版本時應先更新 API Server。

### 即時公車動態

- 查看公車目前位置
- 預估到站時間
- 發車狀態查詢

### 收藏路線

- 快速查看常用公車
- 個人化首頁

### 捷運最近車站

- 在捷運分頁點選「定位最近的車站」，跨系統尋找最近站點，自動選擇系統、路線與車站並開啟地圖及到站資訊。
- 定位僅在點選後使用，距離在裝置端計算；若部分系統沒有可定位的站點或暫時無法取得資料，仍顯示可用結果並提示查詢範圍不完整。
- 定位失敗時保留目前選擇，仍可手動切換系統與路線。

### Android AI 助理整合

- 透過 AppFunctions 提供本機收藏與分類查詢，以及開啟收藏路線、站點的操作。
- 使用手機現有收藏，包含尚未同步的變更；Android 16+ 與助理支援程度依平台開放狀態而定。
- 建置、工具清單與裝置驗證方式見 [APPFUNCTIONS.md](APPFUNCTIONS.md)。

### 地圖顯示

- 顯示公車即時位置
- 路線視覺化
- Google Maps 與 OpenStreetMap 都能用兩指旋轉；旋轉後會出現指北針，點一下即轉回正北，公車方向箭頭仍指向實際行進方向

### 現代化介面

- Material Design 3
- 深色模式支援
- 響應式設計

### 跨平台支援

一次開發，多平台運行。


## 線上體驗

宣傳首頁：[bus.avianjay.sbs](https://bus.avianjay.sbs/)

Flutter 網頁版：[busapp.avianjay.sbs](https://busapp.avianjay.sbs/)

既有 PWA 可繼續從 `/` 或 `/app/` 啟動，`/app` 也可開啟網頁版。
既有安裝會在連線取得新版 Service Worker 後換用新版離線快取。


## 下載

### Stable Release

前往 Releases 頁面下載最新正式版本：

<p>
  <a href="https://play.google.com/store/apps/details?id=tw.avianjay.taiwanbus.flutter">
    <img alt="Get it on Google Play" src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" width="180">
  </a>
</p>

https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/releases/latest


### Nightly Build

最新測試版本請從 [GitHub Releases](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/releases) 中標示為 Nightly 的預先發布版本下載。Nightly 只會指向 `main` 分支最近一次完整建置並成功發布的版本。

| 平台 | 發布檔案 |
| --- | --- |
| Android | `YABus-nightly-<commit>.apk` |
| Windows | `YABus-nightly-<commit>-windows-x64-setup.exe` |
| Linux | `YABus-nightly-<commit>-linux-amd64.deb` / `.AppImage` |
| macOS | `YABus-nightly-<commit>-macos.dmg` |

## 技術棧

### Framework

- Flutter

### Language

- Dart

### Data Source

- TDX 運輸資料流通服務

### Platforms

- Android
- iOS
- Windows
- macOS
- Linux
- Web


## 開發環境

### Requirements

- Flutter 3.44.0+（Android AppFunctions 的 AGP 9.1 建置需求）
- Dart SDK
- Android Studio / VS Code
- Node.js 24.22.1（Web 工具；版本記錄於 `.node-version`）

### Clone

```bash
git clone https://github.com/YetAnotherBusDeveloper/yetanotherbusapp.git
cd yetanotherbusapp
```

### Install dependencies

```bash
flutter pub get
```

Web 開發／部署工具先切換至 `.node-version` 指定的 Node.js，再執行 `npm ci`。
支援的安全版本為 Node.js `22.23.4+`、`24.22.1+`、`26.12.1+`（各自的主版本），
修補 [CVE-2026-111497 / HTTP2Shell](https://nodejs.org/en/blog/vulnerability/october-2026-security-releases)。
安裝、Web 開發與部署命令會拒絕舊版 Node.js；只更新 npm 套件無法修補 Node 內建的解碼器。
App 的 `brotli` 套件為純 Dart 實作，未連結此次受影響的原生 C 解碼器。
`npm run serve:web` 改用 Flutter Web 開發伺服器（`http://127.0.0.1:8080`）。
Wrangler 依賴的本機 `workerd` 仍內嵌舊版 Brotli，因此暫停以 `wrangler dev`
執行本機 Worker；Wrangler 僅用於部署，由指定的安全版 Node.js 執行。

### 網頁版使用 Apple 登入

先在 Bus API 後端設定 Sign in with Apple 的 Services ID、金鑰與 HTTPS 回呼網址，並在 `CORS_ORIGINS` 明列 `https://busapp.avianjay.sbs`。金鑰只留在伺服器，不需放進 Flutter 或 Web 建置參數。

開啟帳號頁時若 `/api/v1/auth/apple-web-config` 回傳 `{"enabled":true}`，網頁版就會顯示 Apple 登入及連結選項。登入後回到 `YABUS_WEB_AUTH_REDIRECT_URI`（預設 `https://busapp.avianjay.sbs/app/`），與 Google、Discord 共用回呼處理。原生 App Store 版 iOS 仍使用系統登入介面。

### Run

```bash
flutter run
```

### 推播、iOS 與 Discord Bot

Android、iOS 和 Web 使用 Firebase Cloud Messaging。新版使用 FlutterFire 17 的 Firebase Installation ID（FID）；**必須先部署支援 `fid` 和 iOS 遷移的 BusAPI**。舊 TestFlight 仍可使用後端 APNs 相容層。請參閱 [推播部署、隱私與實機驗收](docs/push.md)。

1. 為主程式 `tw.avianjay.taiwanbus.flutter` 啟用 Apple Push Notifications，在相同 Firebase 專案新增 iOS App、上傳涵蓋開發與正式環境的 APNs 驗證金鑰。只將 Firebase **用戶端** `GoogleService-Info.plist` 放入 `ios/Firebase/`（已忽略）。私鑰、服務帳號絕不能放入 App。
2. 在「使用與更新」分開管理公告和帳號推播。要用 Discord 選取手機，請登入、開啟帳號推播及背景乘車提醒，再以 `/yabus link` 核准相同 Discord 身分。到「帳號 → Discord Bot 與裝置」檢查裝置或取消連結。
3. `/track` 選手機，iOS 需開啟通知確認；`/remind add` 可傳到所有已啟用的 App 裝置或 Discord。沒有推播時，Android／iOS 可另行開啟前景詢問。既有上車確認、到站與即時動態不依賴 FCM。

### iOS AdMob 橫幅

「設定 → 使用與更新」可關閉廣告或調整廣告濃度。iOS 只請求非個人化橫幅，不要求 ATT 權限。
已停用發布商第一方 ID 和廣告 SDK 的裝置定位收集，Google 仍可從 IP 推估大致位置。
首次顯示廣告前會檢查 Google UMP 同意狀態。若需要讓使用者修改選擇，
同一頁會顯示「廣告隱私設定」。關閉廣告後入口仍會保留：打開設定頁時只更新 UMP 狀態，不顯示同意表單。

- TestFlight 與 App Store 共用正式橫幅單元。僅當 Release 建置啟用 `APP_BUILD_APP_STORE=true`，且 `package_info_plus` 回報 `com.apple.testflight` 或 `com.apple` 時才使用正式單元。Debug、Profile、未簽署 IPA、模擬器及未知來源使用 Google 測試單元。
- 用 TestFlight 驗收時，先在 AdMob [登錄測試裝置](https://developers.google.com/admob/ios/test-ads)，再確認測試廣告標記、旋轉後尺寸、關閉後版位收合及重新開啟後的濃度。不要點擊正式廣告。
- 發布前核對 AdMob「隱私權與訊息」和 [App Store 隱私揭露](https://developers.google.com/admob/ios/privacy/data-disclosure)。上架後連結 App Store 商店頁並完成 AdMob 審核。更新 SDK 時同步核對 [SKAdNetwork 清單](https://developers.google.com/admob/ios/privacy/strategies)。

### iOS 發布至 App Store Connect / TestFlight

所有 iOS 建置使用 GitHub Actions 的 `xcode-27` runner。上傳前會檢查 IPA 內主程式、Widget 和
Apple Watch 各目標的 `DTSDKName`，確認使用 iOS 或 watchOS 27 以上的 SDK。主程式仍支援 iOS 15 起的裝置。

從受信任的分支手動執行 GitHub Actions 的 **Release**，版本填 `X.Y.Z`（不加 `v`）。
預設會先建立 GitHub Release 草稿，再執行 `upload-testflight`。勾選 pre-release 也會上傳。

- GitHub 草稿仍附上可自行簽署的未簽名 `YABus-X.Y.Z.ipa`。
- 另一台 macOS runner 以 `APP_BUILD_APP_STORE=true` 重新建置並簽署。主程式、Widget 和 Apple Watch App
  使用相同的發布版本與 `github.run_number.github.run_attempt` 建置號（例如 `26.1`，重跑為 `26.2`）。
  驗證匯出的 IPA 後只上傳至 App Store Connect，不附加到 GitHub。上傳不會送審或自動上架。
- 一般 push、PR 和 nightly 不會上傳。若簽署或上傳失敗，草稿仍保留。

**只補傳 TestFlight** 時，在 **Release → Run workflow** 選擇含修正的分支，填入原版本並勾選
`testflight_only`。這次只會建置、簽署、驗證並上傳 App Store 版 IPA，使用新的建置號。
其他平台、GitHub Release 草稿和 Cloudflare 部署都會跳過，即使 `deploy_cloudflare` 仍勾選也一樣。
僅更新 Secrets 時，可直接重跑失敗的工作。若改了程式或工作流程，請開新的一次執行，重跑舊工作會沿用原始 commit。

若封存或匯出失敗，在簽署步驟搜尋 `[Xcode]` 查看篩選後的錯誤摘要。原始建置紀錄和
`.xcresult` 只在暫存目錄中處理，不會上傳為 Actions artifact。

先在 Apple Developer 的 Team `J4ZJ9YAM8U` 設定下表四個明確的 App ID，共用 App Group
`group.tw.avianjay.taiwanbus.flutter.adhoc`。主程式另需 Push Notifications（production）、
Sign in with Apple（Default）和 Associated Domains。啟用後使用**同一張 Apple Distribution 憑證**
分別建立四份 **App Store Connect** 描述檔（不是 Ad Hoc），並在 App Store Connect 建立對應的 App。

在 GitHub **Settings → Secrets and variables → Actions** 設定：

| Secret | 內容 |
| --- | --- |
| `IOS_FIREBASE_PLIST_BASE64` | 主程式 Firebase `GoogleService-Info.plist` 的 Base64。TestFlight／App Store 必填；只有用戶端設定，不能填入服務帳號或 `.p8`。 |
| `IOS_PROVISION_PROFILE_BASE64` | 主程式 `tw.avianjay.taiwanbus.flutter` 的 `.mobileprovision`，Base64 |
| `IOS_WIDGET_PROVISION_PROFILE_BASE64` | Widget `tw.avianjay.taiwanbus.flutter.widgets` 的 `.mobileprovision`，Base64 |
| `IOS_WATCH_PROVISION_PROFILE_BASE64` | Apple Watch App `tw.avianjay.taiwanbus.flutter.watchkitapp` 的 `.mobileprovision`，Base64 |
| `IOS_WATCH_WIDGET_PROVISION_PROFILE_BASE64` | 錶面小工具 `tw.avianjay.taiwanbus.flutter.watchkitapp.widgets` 的 `.mobileprovision`，Base64 |
| `IOS_DISTRIBUTION_CERTIFICATE_BASE64` | 含私鑰、以密碼保護的 Apple Distribution `.p12`，Base64 |
| `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` | 匯出 `.p12` 時設定的密碼原文 |
| `APP_STORE_CONNECT_API_KEY_BASE64` | 有權上傳此 App 的 App Store Connect 團隊 API Key `.p8`，Base64（不是 APNs 金鑰） |
| `APP_STORE_CONNECT_API_KEY_ID` | 上述 API Key 的 Key ID |
| `APP_STORE_CONNECT_ISSUER_ID` | 同一團隊的 Issuer ID（UUID，不是 Team ID） |

Base64 欄位請使用完整原始檔案的單行編碼。不要將金鑰、密碼或描述檔提交到 Git，也不要貼到工作流程或日誌。
更新憑證或權限後請一併更新四份描述檔。開發時可執行 `python3 -m unittest discover -s ios/scripts`
測試簽署檢查，不需憑證，也不會上傳。

發布前請核對網站 `/.well-known/apple-app-site-association` 的 `applinks` 包含簽署後的
`application-identifier`。Web Worker 保留舊版與 App Store 版的 Universal Links；若曾覆寫
`APPLE_TEAM_ID`，請確認 App Clips 和共享憑證仍指向預期的團隊。

### Build

Android

```bash
flutter build apk
```

Android Discord 測試版可與商店版並存：

```bash
APP_ID_SUFFIX=.discordexp DISCORD_SDK_AAR=/path/to/discord.aar \
  flutter build apk --dart-define=DISCORD_APP_ID=YOUR_DISCORD_APP_ID
```

並存版預設停用 Firebase。需要測試 Firebase 時，請為
`tw.avianjay.taiwanbus.flutter.discordexp` 註冊 Android App，將對應的
`google-services.json` 放入 `android/app/src/release/`，再以
`-PfirebaseForSuffixedBuild=true` 執行 Gradle，或在本機 Gradle 使用者設定中
設定 `firebaseForSuffixedBuild=true` 後執行上述 Flutter 指令。

Web

```bash
flutter build web
```

本機預覽 Flutter Web、PWA 入口與深層連結。請先執行上方的 Web 建置，再執行：

```bash
npm ci
npm run test:web
npm run predeploy:web
npm run verify:web
npm run serve:web
```

宣傳首頁由 [BusAPI Server](https://github.com/YetAnotherBusDeveloper/busapiserver) 提供。
上線順序為先更新 BusAPI Server 並確認宣傳首頁與素材可存取，接著發布 Flutter Web。

Windows

```bash
flutter build windows
```

---

## 貢獻

歡迎提交：

- Bug Report
- Feature Request
- Pull Request

如果有任何建議或問題，歡迎開 Issue 討論

## 授權

本專案採用 AGPL-3.0 license

## Acknowledgements

- TDX 運輸資料流通服務
- Flutter Team
