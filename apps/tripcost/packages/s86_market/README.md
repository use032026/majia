# S86 行情

这是 TripCost 的 S86 功能包。V3 的 `GuestMarketScreen` 使用 S86 GTS2 游客会话加载品种目录、参考报价、5 分钟／1 小时／日线 K 线和资讯。实时报价通过按当前品种订阅的 WebSocket 推送，自选由宿主提供的 `GuestWatchlistStore` 保存。

V4 的 `S86AccountScreen` 支持密码登录、切换交易账户和退出，以及分页查看持仓和历史订单。会话和账户与服务器核对通过后才会读取订单。切户、退出和会话过期会清除当前订单视图，晚到响应不会写入新的账户。宿主通过 `S86CredentialStore` 和 `S86AccountPreferences` 分别提供凭据和偏好存储。

V5 的 `S86SimScreen` 使用两个独立的本地模拟账户，按 GTS2 和 MT5 的请求及回执形状验证下单、改单、撤单和平仓。提交前持久化操作记录，结果不明时使用记录里的回执查单，账号切换或重启后仍能继续查询。示例宿主的模拟运输层只操作本地夹具数据，和 V4 客户会话独立。

`MarketScreen` 继续提供 V2 的离线样例入口，由 `OfflineMarketDataSource` 提供固定报价和 OHLC。行情行和详情结构取自 S86 的 `lib/features/market_pages.dart`，蜡烛图布局与绘制取自 `lib/features/chart/advanced_market_chart.dart`。

TripCost 在 iOS 和 Android 冷启动时将实际安装版本发送到 `https://tripcost.fit/_zt/check-update`。返回 A 时进入 S86，返回 B 时进入旅程首页或首次使用引导。接口失败、响应无效或超过 8 秒时进入旅程。TripCost 和 [独立示例](example/) 共用 S86 的页面和会话装配。

主应用的 S86 模式可直接打开离线行情。游客行情需配置 `S86_GUEST_API_BASE_URL` 与 `S86_GUEST_PACKAGE_NAME`。账户入口需配置 `S86_ACCOUNT_API_BASE_URL`、`S86_ACCOUNT_PACKAGE_NAME` 与 `S86_ACCOUNT_PASSWORD_SECRET`。行情服务不可用时，游客页显示错误和重试，已收到的报价标记为最近报价。调试包显示本地模拟交易和资金演练，其他构建可通过 `S86_INTERNAL_TOOLS` 显式启用。资金沙箱使用独立示例。

主应用已登录的 S86 账户可以打开「实名认证」提交首次护照资料。系统选图器只提供所选照片，确认提交时才会把照片和表单发送到当前账户对应的 S86 服务。旅程扫描仍沿用已有的 iOS 相册用途说明。

V6 在独立示例宿主接入首次护照实名、入金报价和收银台回跳、银行卡出金及资金流水回查。回跳只触发同一账户的只读查询，明确的流水终态才会结束待核对操作。默认演练使用合成资料和本地流水。独立测试服务的配置条件见 [示例宿主](example/README.md)。
