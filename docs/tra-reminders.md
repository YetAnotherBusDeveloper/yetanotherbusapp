# 臺鐵表定提醒（iOS 實驗，預設關閉）

這是單次時刻表提醒，不是即時到站偵測。只使用使用者已查出的臺鐵起訖班次，不新增 TDX 查詢、定位、常駐服務、背景輪詢或遠端推播。沒有改動公車乘車提醒。高鐵、捷運及其他平台尚未啟用。

## 在測試裝置驗收

1. 以 `flutter run --flavor YABus --dart-define=YABUS_TRA_REMINDERS=true` 在 iOS 15 以上的開發裝置啟動。一般建置與其他平台不顯示鈴鐺。
2. 在「臺鐵」選擇起訖站和營運日期，等時刻表載入。點右上角鈴鐺，核對車次、目的站、表定到站日期和提醒時間。關閉確認視窗不新增提醒。此功能只在按下「設定提醒」以後才檢查或要求通知權限。
3. 系統依臺灣時間在表定到站前 10 分鐘排程。請用有充足時間的班次測試，切到背景並鎖機確認通知。時刻表變更、誤點或停駛不會更新這筆提醒；iOS 專注模式、通知設定與通知摘要也可能影響送達。通知內容含車次、站名和表定時間，請留意鎖定畫面預覽設定。
4. 一次只允許一筆。換站、換日期、重開 App 或查詢失敗後，仍可點鈴鐺查看並明確取消。確認原提醒取消後才能另設。取消只針對原本那筆尚未送出的臺鐵提醒。切回未啟用的建置前，請先在測試版取消提醒。

只接受有效的 `HH:mm` 或 `HH:mm:ss` 時刻。若時刻表明確提供 `24:15`，按次日 00:15 處理。僅有 `23:40 → 00:15` 而沒有跨日標記時，不猜測到站日。提醒時刻已過或早於表定上車時間的班次也不列入。

## 測試範圍

```sh
flutter test test/tra_timetable_screen_test.dart test/tra_reminder_test.dart test/tra_reminder_screen_test.dart
flutter test --dart-define=YABUS_TRA_REMINDERS=true test/tra_reminder_test.dart test/tra_reminder_screen_test.dart
```

Flutter 測試使用模擬的權限與原生通道。以 Xcode 執行 `YABusTests` 的 `testTraReminder…` 項目可檢驗日期與單次觸發條件；排程實際送達仍需在裝置上驗收。
