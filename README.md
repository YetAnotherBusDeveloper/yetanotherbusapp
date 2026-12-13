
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
只更新 npm 套件無法修補 Node 內建的解碼器。
App 的 `brotli` 套件為純 Dart 實作，未連結此次受影響的原生 C 解碼器。
本機 Worker 則使用 Wrangler 隨附的 `workerd`，不是 Node.js 的解碼器。
請以目前的鎖定檔重新執行 `npm ci`；Wrangler 4.173.1 使用 workerd 1.20261208.1，
該版本已包含 [上游修正](https://github.com/cloudflare/workerd/pull/8006)。

- `npm ci`／`npm install`：透過 `engines.node`、`engine-strict` 與 `preinstall` 檢查；npm 可能在執行 `preinstall` 前就以 `EBADENGINE` 中止安裝。
- `npm run serve:web`：透過 `preserve:web` 檢查。
- `npm run deploy:web`：透過 `predeploy:web` 執行版本標記腳本；直接執行 `npm run predeploy:web` 或 `node scripts/stamp-web-build.mjs` 時也會檢查。
- `npm run test:node`、`npm run test:web` 與 `npm run verify:web` 不會另外執行版本檢查。

### Run

```bash
flutter run
```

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

本機預覽 Flutter Web、PWA 入口與深層連結時，`npm run serve:web` 會執行
`wrangler dev`，透過本機 Worker 提供 `build/web`。請先執行上方的 Web 建置，再執行：

```bash
npm ci
npm run test:web
npm run predeploy:web
npm run verify:web
npm run serve:web
```

`npm run test:web` 會用模擬的 `ASSETS` 直接測試 Worker；`npm run verify:web` 則透過 Wrangler 測試實際建置。
目前 `wrangler.toml` 優先回傳靜態檔案，因此本機預覽的 Service Worker 腳本和字型都要重新驗證（`max-age=0, must-revalidate`），不會套用 Worker 程式碼中的禁止快取或一週快取。

若只需要 Flutter App 的開發預覽，可直接執行 `flutter run -d chrome`，不會啟動 Wrangler 或 Worker。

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
