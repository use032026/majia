# S86 行情

这是 TripCost 的 S86 功能包。V3 的 `GuestMarketScreen` 使用 S86 GTS2 游客会话加载品种目录、参考报价、5 分钟／1 小时／日线 K 线和资讯。实时报价通过按当前品种订阅的 WebSocket 推送，自选由宿主提供的 `GuestWatchlistStore` 保存。

V4 的 `S86AccountScreen` 支持密码登录、切换交易账户和退出，以及分页查看持仓和历史订单。会话和账户与服务器核对通过后才会读取订单。切户、退出和会话过期会清除当前订单视图，晚到响应不会写入新的账户。宿主通过 `S86CredentialStore` 和 `S86AccountPreferences` 分别提供凭据和偏好存储。

`MarketScreen` 继续提供 V2 的离线样例入口，由 `OfflineMarketDataSource` 提供固定报价和 OHLC。行情行和详情结构取自 S86 的 `lib/features/market_pages.dart`，蜡烛图布局与绘制取自 `lib/features/chart/advanced_market_chart.dart`。

在 [example](example/) 中运行独立内测宿主。行情服务不可用时，游客页显示错误和重试，已收到的报价标记为最近报价。TripCost 生产依赖和启动入口与内测宿主独立。
