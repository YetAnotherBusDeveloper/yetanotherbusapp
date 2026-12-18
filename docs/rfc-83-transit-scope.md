# RFC：公車優先，捷運、臺鐵、高鐵暫時維持

狀態：提案，等待維護者定案（[#83](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/issues/83)）。

## 現在有什麼

- App 的主導覽已提供捷運、臺鐵、高鐵頁面。三者已有站點及時刻查詢，部分即時功能依系統與資料供應而異。
- 臺鐵有站別即時看板，高鐵有座位查詢，並不能據此推論所有系統都有即時預測。搭車和下車提醒目前以公車的路線追蹤為主。
- 公車轉乘、YouBike 和多運具路線規劃各有追蹤項目：[站牌轉乘 #70](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/issues/70)、[YouBike #82](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/issues/82)、[多運具 #111](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/issues/111)。這三項可以分開做，不必先重寫所有運具。
- 目前沒有用來決定去留的使用資料或訪談結論。臺中捷運、臺鐵、高鐵的站點 API 在這次檢查都有回應，這只確認各自入口仍有資料。

## 建議

先保留既有入口，優先做會影響每天搭車的公車功能；軌道頁面先修阻斷查詢、錯班次或過期資料標錯等問題，暫不承諾整套改版。收集使用回饋時，先用 GitHub 和現有意見回饋管道，問的是「哪一頁用來做什麼」和「哪一段轉乘做不到」，不新增定位、追蹤或分析事件。

| 方向 | 何時做 |
| --- | --- |
| 保留可用入口，將公車排前 | 目前建議，使用者不用重新找既有功能 |
| 優先改善一個軌道流程 | 能指出一個頻繁遭遇的失敗、資料來源和驗收方式時，單獨開 issue |
| 將某個系統移到實驗功能 | 維護者決定後再做；先保留既有入口的明確回退，驗證深連結和歷史設定，不刪除程式或資料 |

驗收先分三件事：能找到車站、能查下一個可用班次、能分辨時刻表與即時資料。如果要接跨運具提醒（[#34](https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/issues/34)），請先定義第一個支援的運具、提醒觸發方式、背景權限及資料失效時的行為，再做一條可實際測的路徑。
