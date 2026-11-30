# S86 离线行情

这是 TripCost 集成 V2 的只读 Flutter 功能包。`MarketScreen` 接收宿主提供的 `MarketDataSource`。示例宿主使用 `OfflineMarketDataSource`，本地生成固定的模拟报价及 5 分钟、1 小时、日线 OHLC 样例。行情列表、详情和 K 线使用同一品种及报价口径。

行情行和详情结构取自 S86 的 `lib/features/market_pages.dart`，蜡烛图布局与绘制取自 `lib/features/chart/advanced_market_chart.dart`。V2 只装配只读页面与同步数据接口，页面进入和退出由宿主导航负责。

在 [example](example/) 中运行独立内测宿主。TripCost 生产构建使用原有依赖和入口。
