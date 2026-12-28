# majia App 可使用和可上架状态

核对日期为 2026 年 12 月 28 日（北京时间）。

| App | 可使用状态 | 可上架状态 |
| --- | --- | --- |
| Fylto | 可使用 | 可上架 |
| Deynu | — | — |
| Jufu | 不可使用 | 不可上架 |
| Hearthio | 可使用 | 可上架 |
| RhinoSmart | 可使用 | 不可上架 |
| Trip Delta | 可使用 | 可上架 |
| Steady21 | 可使用 | 不可上架 |
| KIFXPRO | 待核实 | 不可上架 |
| PlotProof Lab | 待核实 | 不可上架 |
| ASTFX | 可使用 | 不可上架 |
| LangPack | 不可使用 | 不可上架 |
| JOVFX | 可使用 | 不可上架 |
| PJRFX | 不可使用 | 不可上架 |
| DIAFX | 不可使用 | 不可上架 |
| ReaderEdit | 待核实 | 不可上架 |
| Somniloquy | 待核实 | 不可上架 |
| Refqo | 待核实 | 不可上架 |
| ISDFX（ID Fixture） | 不可使用 | 不可上架 |
| DDJFX | 不可使用 | 不可上架 |
| XJDFX | 不可使用 | 不可上架 |
| VTRFX | 待核实 | 不可上架 |
| CoCFX | 待核实 | 不可上架 |

## 状态定义

| 状态 | 判定口径 |
| --- | --- |
| 可使用（可接入） | 已更新超过 5 个版本。 |
| 不可使用（不可接入） | 更新不超过 5 个版本。 |
| 待核实 | 从未上架，或上架申请被拒。 |
| 可上架（接入完成） | 已完整接入 H5 或其他 Flutter 项目。 |
| 不可上架（部分接入） | 仅接入部分 H5 或其他 Flutter 项目。 |
| — | 此栏未填写。 |

Deynu 特殊处理，两栏留空。

## 商店版本与项目提交

Fylto 对应 PTDFX，RhinoSmart 对应 TripCost，LangPack 对应 TRAFX。商店版本和更新次数取最近一次成功核实的发布记录。项目提交取各应用的业务代码、平台入口或版本配置的最新提交。

<!-- app-evidence:start -->
| App | iOS 商店版本 | 首发后更新次数 | 最近项目提交 |
| --- | --- | --- | --- |
| Fylto | 1.1.0 | 10 | 39c809c9 修复 PTDFX iOS 子页在 WebKit 回收消息对象后通信和返回失效的问题 |
| Jufu | 1.0.3 | 3 | d9c46ba7 修复 Jufu 相册选图失败并同步 1.0.4 版本 |
| Hearthio | 1.0.12 | 12 | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| RhinoSmart | 1.0.8 | 7 | f89409b9 将富腾 H5 接入 TripCost iOS 主工程并默认启动原生首页 |
| Trip Delta | 1.0.13 | 13 | b81a4cbf 移除 Trip Delta 已替换的旧启动图 @3x |
| Steady21 | 1.0.9 | 9 | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| KIFXPRO | 待核实 | — | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| PlotProof Lab | 待核实 | — | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| ASTFX | 1.0.9 | 8 | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| LangPack | 1.0 | 0 | ab8bb84e 为 TRAFX 添加 iOS 出口合规声明 |
| JOVFX | 1.0.8 | 8 | 76b9fab3 修复 JOVFX 大项目照片加载并同步 1.0.8 版本 |
| PJRFX | 1.0 | 0 | dff879bb 更新 PJRFX 品牌、隐私入口与上架资料 |
| DIAFX | 1.0 | 0 | 47618fae 为 DIAFX 首次引导和设置接入中英文隐私政策并同步审核说明 |
| ReaderEdit | 待核实 | — | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| Somniloquy | 待核实 | — | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| Refqo | 待核实 | — | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| ISDFX（ID Fixture） | 1.0 | 0 | d8e74b04 适配全部 iOS 应用至 SDK 27 |
| DDJFX | 1.0 | 0 | 7bd3c5cc 接入 DDJFX iOS 云构建和 ASC 上传 |
| XJDFX | 1.0 | 0 | d0989efd 修复 XJDFX iOS 授权弹窗白屏并补充后台遮罩和应用锁回归测试 |
| VTRFX | 待核实 | — | a4b5db39 移除 VTRFX 双端外部分享导入及 iOS ShareExtension |
| CoCFX | 待核实 | — | 51dcfc9c 在 apps/cocfx 下新增 CoCFX 离线温度巡检 iOS 应用 |
<!-- app-evidence:end -->

## 自动核对

在仓库根目录运行 `ruby .github/scripts/update-available-apps.rb`。加 `--dry-run` 可预览核对结果。

- 版本按 iOS App Store 已发布的不同版本统计，首发和重复构建号不计入更新次数。配置 `ASC_KEY_ID`、`ASC_ISSUER_ID` 和 `ASC_API_KEY_P8` 时，脚本也会读取 App Store Connect 的最新审核状态。证据不足时沿用已有登记。
- 从 Git 跟踪的应用目录发现新项目。未核实商店身份时先登记为「待核实」，接入尚未确认时暂列「不可上架」。
- 接入依据当前 Git 提交中的生产代码和明确的接入提交。Trip Delta 为业务 H5 接入的参考。证据不足时沿用已有登记，控制台会说明原因。
