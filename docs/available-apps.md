# majia App 可使用和可上架状态

核对日期为 2026 年 11 月 30 日（北京时间）。

| App | 可使用状态 | 可上架状态 |
| --- | --- | --- |
| Fylto | 可使用 | 不可上架 |
| Deynu | — | — |
| Jufu | 不可使用 | 不可上架 |
| Hearthio | 可使用 | 可上架 |
| RhinoSmart | 不可使用 | 不可上架 |
| Trip Delta | 可使用 | 可上架 |
| Steady21 | 可使用 | 不可上架 |
| KIFXPRO | 待核实 | 不可上架 |
| PlotProof Lab | 待核实 | 不可上架 |
| ASTFX | 可使用 | 不可上架 |
| LangPack | 待核实 | 不可上架 |
| JOVFX | 可使用 | 不可上架 |
| PaceJar | 待核实 | 不可上架 |
| EchoPage | 待核实 | 不可上架 |
| ReaderEdit | 待核实 | 不可上架 |
| Somniloquy | 待核实 | 不可上架 |
| Refqo | 待核实 | 不可上架 |
| ISDFX（ID Fixture） | 不可使用 | 不可上架 |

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

## 自动核对

在仓库根目录运行 `ruby .github/scripts/update-available-apps.rb`。加 `--dry-run` 可预览核对结果。

- 版本按 iOS App Store 已发布的不同版本统计，首发和重复构建号不计入更新次数。配置 `ASC_KEY_ID`、`ASC_ISSUER_ID` 和 `ASC_API_KEY_P8` 时，脚本也会读取 App Store Connect 的最新审核状态。证据不足时沿用已有登记。
- 接入依据当前 Git 提交中的生产代码和明确的接入提交。Trip Delta 为业务 H5 接入的参考。证据不足时沿用已有登记，控制台会说明原因。
