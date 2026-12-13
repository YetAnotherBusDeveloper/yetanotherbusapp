# 背景乘車追蹤：實機驗證

## 測什麼

用同一支手機、相同路線與上下車站、相同定位與通知權限，比對基底版和修正版。保留同一測試位置來源及更新頻率；搭車實測時不儲存或公開乘客的精確位置。兩版本交錯跑，每支裝置至少各三次，均由候車開始，鎖螢幕後再確認上車。記錄機型、OS、build SHA、時間長度、是否充電、前後台切換、網路種類，及背景定位／通知權限。

| 情境 | 通過條件 |
| --- | --- |
| 候車、車輛尚未綁定 | 上車偵測與 App 內手動確認可用；不因省電過早延後 |
| 已上車、距目的地遠 | 相同時間內的網路請求／更新較少；狀態仍更新 |
| 接近目的地（尤其連續短站、大幅加速） | 回到正常更新頻率；二站／一站／到站提醒不延後或重複 |
| Android 從 30 秒切回 12 秒時，定位服務拒絕註冊 | 維持 15 秒輪詢；首次失敗後等 2 秒再試，仍失敗再等 5 秒做最後一次重試。重整畫面不額外重試，取消或更換行程後不再替舊行程註冊。分開記錄註冊結果與實際收到定位的時間。 |
| 靠站或抵達時暫時斷網／GPS 不可靠 | 有可靠本機位置時提醒不等 API；不以過期位置推定已下車 |
| 改目的地、切回前景、暫停、取消 | 正確重算頻率；暫停／結束後不繼續背景更新 |

## 如何量

- Android：實機優先使用 [Android Studio 的電力工具](https://developer.android.com/topic/performance/power/setup-battery-historian)，也可對單一套件比較測試前後的 [`adb shell dumpsys batterystats`](https://developer.android.com/tools/dumpsys)。分開記錄定位活動、喚醒、網路請求及通知時間。
- iOS：在可用時使用實機 [Instruments Power Profiler](https://developer.apple.com/documentation/Xcode/measuring-your-app-s-power-use-with-power-profiler)，以及對應的 CPU、網路／定位紀錄；支援範圍見 [Apple 的電池分析說明](https://developer.apple.com/documentation/xcode/analyzing-your-app-s-battery-use)。量鎖屏休眠不要只使用 Xcode 常連的測試環境。
- 測試用的模擬路線、單元與 Widget 測試可驗證請求頻率和提醒條件，不能換算成耗電降幅。只有同一實機、同一方式重複取得的數字才寫成耗電結論。
