# 好友會合（預設關閉）

這是手動約定會合路線或站牌的功能，不是即時定位。它不會讀取 GPS、傳送經緯度、產生公開連結，也不會變更舊有的系統分享功能。

## 在測試環境開啟

需要支援 `/api/v1/account/meetups` 的 BusAPIServer，設定 `MEETUPS_ENABLED=true`，並備妥測試帳號與路線站牌資料。App 預設不顯示入口；請使用自有測試伺服器的 HTTPS 網址編譯：

```sh
flutter run --dart-define=YABUS_MEETUPS_ENABLED=true --dart-define=YABUS_API_BASE_URL=https://your-test-server.example
```

## 兩人實測

1. 兩個帳號分別登入，進入「帳號 → 社交與位置分享 → 好友會合」。各產生一次性配對碼，透過可信任管道交換，5 分鐘內互相輸入。只有單方同意時不能分享，也看不到對方的狀態。
2. 核對雙方顯示的核對碼。不一致就解除配對。配對成功不會自動開始分享。
3. 其中一方按「選擇站牌或路線」，搜尋站名並選擇結果。預設只分享路線；要附站名才勾選站牌。選擇 5、15 或 30 分鐘，確認核對碼後按下分享。
4. 在對方畫面驗證顯示內容與到期時間。試用「停止分享」、「停止全部」及「解除配對」。前兩者只停止自己的分享，解除配對會刪除雙方的分享和配對關係。

分享屬於帳號而非單一裝置。離開畫面或登出只清除此裝置的顯示，不會撤回仍在有效期內的分享。需要提前結束時，請等伺服器確認已停止。伺服器確認後不再提供該筆資料；好友端在畫面開啟期間約每 10 秒重新讀取，可能有延遲，已看過或截圖的內容無法收回。

## 離線驗證

```sh
flutter test test/meetup_screen_test.dart
flutter test --dart-define=YABUS_MEETUPS_ENABLED=true test/meetup_screen_test.dart
```

以上測試使用模擬帳號及網路回應，不要求裝置定位權限。
