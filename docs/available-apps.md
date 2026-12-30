# majia App 可使用和可上架状态

核对日期为 2026 年 12 月 30 日（北京时间）。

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

Fylto 对应 PTDFX，RhinoSmart 对应 TripCost，LangPack 对应 TRAFX。App Store 确认新版本已发布后即记录商店版本。首发后更新次数和可使用状态以最近一次核实的完整版本历史为准，可能晚于商店版本更新。项目提交取各应用的业务代码、平台入口或版本配置的最新提交。

<!-- app-evidence:start -->
| App | iOS 商店版本 | 首发后更新次数 | 最近项目提交 |
| --- | --- | --- | --- |
| Fylto | 1.1.0 | 10 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| Jufu | 1.0.5 | 5 | 96cff1bb 优化 Jufu 双端裁剪缩放焦点，支持原图比例下缩放和复位 |
| Hearthio | 1.0.12 | 12 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| RhinoSmart | 1.0.8 | 7 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| Trip Delta | 1.0.15 | 15 | e008c7d6 将 Trip Delta 的 iOS 桌面名称改为 Rhino Fx，版本升至 1.0.16 |
| Steady21 | 1.0.9 | 9 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| KIFXPRO | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| PlotProof Lab | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| ASTFX | 1.0.9 | 8 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| LangPack | 1.0.2 | 2 | d6f2797b 支持 LangPack 从导出校验定位问题文案，区分草稿阻断项 |
| JOVFX | 1.0.8 | 8 | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| PJRFX | 1.0.2 | 2 | f0f4e9f2 预览 PJRFX 存取后的余额，校验金额并防止重复保存 |
| DIAFX | 1.0.2 | 2 | c9a90a24 保护 DIAFX 日记和回声保存中的草稿，失败后支持重试 |
| ReaderEdit | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| Somniloquy | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| Refqo | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| ISDFX（ID Fixture） | 1.0.2 | 2 | 0d99342a 支持 ISDFX 忽略越南语变音符号检索并保留分组搜索条件 |
| DDJFX | 1.0.2 | 2 | 1f9cf9bf 优化 DDJFX 历史快照对比选择和小屏键盘下的操作栏 |
| XJDFX | 1.0.2 | 2 | 6c674689 支持 XJDFX 一键填入待收金额并预览保存后的余额 |
| VTRFX | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
| CoCFX | 待核实 | — | 232c363b build: 将本地和云端打包统一升级到 Flutter 3.47.7 |
<!-- app-evidence:end -->

## 自动核对

在仓库根目录运行 `ruby .github/scripts/update-available-apps.rb`。加 `--dry-run` 可预览核对结果。

- 版本按 iOS App Store 已发布的不同版本统计，首发和重复构建号不计入更新次数。配置 `ASC_KEY_ID`、`ASC_ISSUER_ID` 和 `ASC_API_KEY_P8` 时，脚本也会读取 App Store Connect 的最新审核状态。证据不足时沿用已有登记。
- 从 Git 跟踪的应用目录发现新项目。未核实商店身份时先登记为「待核实」，接入尚未确认时暂列「不可上架」。
- 接入依据当前 Git 提交中的生产代码和明确的接入提交。Trip Delta 为业务 H5 接入的参考。证据不足时沿用已有登记，控制台会说明原因。
