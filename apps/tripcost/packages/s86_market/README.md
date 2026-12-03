# S86 行情

这是 TripCost 的 S86 功能包。V3 的 `GuestMarketScreen` 使用 S86 GTS2 游客会话加载品种目录、参考报价、5 分钟／1 小时／日线 K 线和资讯。实时报价通过按当前品种订阅的 WebSocket 推送，自选由宿主提供的 `GuestWatchlistStore` 保存。

V4 的 `S86AccountScreen` 支持密码登录、切换交易账户和退出，以及分页查看持仓和历史订单。会话和账户与服务器核对通过后才会读取订单。切户、退出和会话过期会清除当前订单视图，晚到响应不会写入新的账户。宿主通过 `S86CredentialStore` 和 `S86AccountPreferences` 分别提供凭据和偏好存储。

V5 的 `S86SimScreen` 使用两个独立的本地模拟账户，按 GTS2 和 MT5 的请求及回执形状验证下单、改单、撤单和平仓。提交前持久化操作记录，结果不明时使用记录里的回执查单，账号切换或重启后仍能继续查询。示例宿主的模拟运输层只操作本地夹具数据，和 V4 客户会话独立。

`MarketScreen` 继续提供 V2 的离线样例入口，由 `OfflineMarketDataSource` 提供固定报价和 OHLC。行情行和详情结构取自 S86 的 `lib/features/market_pages.dart`，蜡烛图布局与绘制取自 `lib/features/chart/advanced_market_chart.dart`。

该包保留 V2–V6 的联调页面和 [独立示例](example/)。TripCost 主应用的 A 面使用 `packages/s86_app` 的完整客户端，部署参数见 [TripCost 启动说明](../../README.md#s86-a-面)。

联调宿主可直接打开离线行情。游客行情需配置 `S86_GUEST_API_BASE_URL` 与 `S86_GUEST_PACKAGE_NAME`。账户入口需配置 `S86_ACCOUNT_API_BASE_URL`、`S86_ACCOUNT_PACKAGE_NAME` 与 `S86_ACCOUNT_PASSWORD_SECRET`。行情服务不可用时，游客页显示错误和重试，已收到的报价标记为最近报价。独立示例提供本地模拟交易、资金演练及受配置约束的资金沙箱。

`identityOnly` 提供首次护照实名表单。系统选图器只提供所选照片，确认提交时才会把照片和表单发送到当前账户对应的 S86 服务。

V6 在独立示例宿主接入首次护照实名、入金报价和收银台回跳、银行卡出金及资金流水回查。回跳只触发同一账户的只读查询，明确的流水终态才会结束待核对操作。默认演练使用合成资料和本地流水。独立测试服务的配置条件见 [示例宿主](example/README.md)。
