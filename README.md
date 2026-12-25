# 公車轉乘規劃

雙北公車路線規劃 iOS App：輸入起點和目的地，列出現在出發可以搭的公車（直達或轉乘一次），附即時到站時間。

網站與隱私權政策：<https://linzeyan.github.io/bus/>

## 功能

- 直達與轉乘一次的方案，依抵達時間排序
- 即時到站；末班已過、今日未營運的路線不推薦；走過去趕不上的車會標示出來
- 地圖顯示公車實際行駛道路、上下車站、步行路線
- 起點與目的地一鍵互換
- 不用帳號、不收集資料、不需要自己的伺服器

## 安裝

App Store 上架後提供連結。iOS 17 以上。

## 開發

```bash
make setup    # 工具與 git hook
make test     # 規劃核心的單元測試（不需要 simulator）
make run      # 建置並在 simulator 開啟
make pack     # 從 TDX 重建路線資料包（需要 TDX_CLIENT_ID / TDX_CLIENT_SECRET）
make release  # 檢查通過後 archive 並匯出 ipa
```

- `TransitCore/`：資料包讀取、路線規劃、即時資料解析（Swift package）
- `Bus/`：SwiftUI App
- `tools/build_pack.py`：TDX → `Bus/Resources/BusPack.json`

## 資料來源

路線、站牌與道路軌跡：交通部運輸資料流通服務平臺（TDX）。即時到站：臺北市政府公共運輸處、新北市政府。依政府資料開放授權條款第 1 版使用。

## 贊助

贊助完全自願，不會解鎖任何功能。除了 Ko-fi，也可以用 [USDT 或 BTC](https://linzeyan.github.io/zh-tw/support/)。

<a href="https://ko-fi.com/C7A32D2NFU"><img height="36" src="https://storage.ko-fi.com/cdn/kofi6.png?v=6" alt="Buy Me a Coffee at ko-fi.com"></a>
