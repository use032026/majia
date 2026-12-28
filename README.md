# majia

多应用 Flutter 仓库。每个应用独立放在 `apps/<应用名>/`，仓库级 GitHub Actions 工作流和共用发布脚本分别放在 `.github/workflows/`、`.github/scripts/`。

## 应用目录

| 应用 | Flutter 工程 | 来源 |
| --- | --- | --- |
| Jufu（`photo`） | [`apps/photo/`](apps/photo/) | [`CherryIce/photo`](https://github.com/CherryIce/photo)，迁移基点 `295a625059f8f4102d194029ba9bc58c68e87eb6` |
| RhinoSmart（`tripcost`） | [`apps/tripcost/`](apps/tripcost/) | [`CherryIce/TripCost`](https://github.com/CherryIce/TripCost)，迁移基点 `5e8e2975d0967a31691529ef603e22e0f1cb63cb` |
| Trip Delta（旅程差额） | [`apps/trip_delta/`](apps/trip_delta/) | 独立 Flutter MVP，离线优先、中英文、无账号 |
| LAURUS（源项目 `donesome` / `Hearthio`） | [`apps/donesome/Hearthio/`](apps/donesome/Hearthio/) | [`CherryIce/Donesome`](https://github.com/CherryIce/Donesome)，迁移基点 `ccc86d05c66935005d0db25a4c50224a07633119` |
| CleanTrail（清迹） | [`apps/cleantrail/cleantrail/`](apps/cleantrail/cleantrail/) | [`CherryIce/Cleantrail`](https://github.com/CherryIce/Cleantrail)，迁移基点 `487c079c9f9b336dcedb586b80f9cca862c7a896` |
| PlotProof Lab（图证实验室） | [`apps/plotproof_lab/plotproof_lab/`](apps/plotproof_lab/plotproof_lab/) | [`CherryIce/plotproof_lab`](https://github.com/CherryIce/plotproof_lab)，迁移基点 `7abd805f1ca6448e09dafbef6db3a153f20c6b0c` |
| KIFXPRO（源项目 `sdpacket`） | [`apps/sdpacket/`](apps/sdpacket/) | [`CherryIce/SDPacket`](https://github.com/CherryIce/SDPacket)，迁移基点 `f5c16af424977b76da8a5b205f05c4b96768d52c` |
| JOVFX（现场照片记录） | [`apps/photoreport/`](apps/photoreport/) | [`CherryIce/PhotoReport`](https://github.com/CherryIce/PhotoReport)，迁移基点 `ad5cf6b8006ae4a569ea2bae1445dae3fa28c95f` |
| Steady21（微成） | [`apps/steady21/`](apps/steady21/) | [`CherryIce/steady21`](https://github.com/CherryIce/steady21)，迁移基点 `0e273393c3cea00440c30d2b108beb813be7dcf5` |
| PJRFX（源项目 `Looters`） | [`apps/looters/`](apps/looters/) | [`CherryIce/Looters`](https://github.com/CherryIce/Looters)，迁移基点 `822d7d343e9c80de4f912d03cb9b1d5517abf8ac` |
| DIAFX（源项目 `Diary`） | [`apps/Diary/`](apps/Diary/) | [`CherryIce/Diary`](https://github.com/CherryIce/Diary)，迁移基点 `17679f8904bdd74d49ecf911fc332a8f1b05cf2d` |
| ReaderEdit | [`apps/ReaderEdit/`](apps/ReaderEdit/) | [`CherryIce/ReaderEdit`](https://github.com/CherryIce/ReaderEdit)，迁移基点 `9863eac49e4e76c3e7dd5fac986204e0c727f7a8` |
| Somniloquy（夜间声音笔记） | [`apps/Somniloquy/`](apps/Somniloquy/) | 独立 Flutter MVP，迁移基点 `e443a5cb66e591212e5bd6a74d82cda79038840a` |
| Almanac（每日反思笺） | [`apps/almanac/`](apps/almanac/) | [`CherryIce/Almanac`](https://github.com/CherryIce/Almanac)，迁移基点 `4021e797b080f81a9c5ac3ecb82eeb06d542ea76` |
| FilePeek（本地文件检查） | [`apps/filepeek/`](apps/filepeek/) | [`CherryIce/FilePeek`](https://github.com/CherryIce/FilePeek)，迁移基点 `371747c02780c016a8258e9425f7ed6e1ed185ae` |
| Refqo（家庭耗材补货计划） | [`apps/refqo/`](apps/refqo/) | 独立 Flutter 应用，离线优先、中英文、无账号；共享库存、补货计划和可撤销流水 |
| TRAFX | [`apps/langpack/`](apps/langpack/) | [`CherryIce/langpack-prototype`](https://github.com/CherryIce/langpack-prototype) 的 iOS / Android 独立快照，迁移基点 `dfb401cbeabcc5c8233f991d3410472ad28a6011`；源仓库完整保留 |
| ISDFX（证号实验室） | [`apps/isdfx/`](apps/isdfx/) | [`CherryIce/ID-Fixture`](https://github.com/CherryIce/ID-Fixture/commit/3033487c62a7f74de666485dd26fffbe8de6c78e) 的 iOS / Android 独立版本 `1.1.0+2` |
| DDJFX（网站端点诊断） | [`apps/ddjfx/`](apps/ddjfx/) | 独立 Flutter 应用，支持端点检测、本机快照对比和报告导出 |
| XJDFX（维修工单） | [`apps/xjdfx/`](apps/xjdfx/) | 独立 Flutter 应用，支持 iOS 与 Android，提供离线接机、维修跟进、单据导出和本地备份 |
| VTRFX（视频转 MP4） | [`apps/vtrfx/`](apps/vtrfx/) | [`CherryIce/VTR`](https://github.com/CherryIce/VTR/commit/4281ed6f1f33b86e5810f09014d413157447c9a2) 的 iOS / Android 独立版本 `1.1.0+2`，支持重封装、目标大小压缩和点播合并 |
| CoCFX（温巡簿） | [`apps/cocfx/`](apps/cocfx/) | 独立 Flutter 应用，支持 iPhone 和 iPad，提供离线温度巡检、异常跟进、报告导出和本地备份 |

具体功能、平台限制、本地命令和发布缺口以各 Flutter 工程内的 `README.md` 与 `docs/` 为准。

## iOS 云构建与发布

在仓库根目录运行 `./ios-release apps/应用目录 --upload` 只读检查签名、GitHub 环境和 ASC 构建号。首次接入并上传使用 `--bootstrap --upload`，已接入应用使用 `--build --upload`。不传 `--upload` 时仅打签名包。详见 [iOS 签名云构建与验收](docs/ios-packaging.md) 和 [Codex 技能](.codex/skills/majia-ios-release/SKILL.md)。

以下工作流均从 GitHub Actions 手动触发，仅允许 `main` 分支作为发布来源。它们使用受保护的 GitHub Environment 完成签名构建并保留 IPA；是否上传 App Store Connect、创建商店版本、提交审核或修改元数据由各工作流提供的运行时开关决定。

Apple 自 2027 年 4 月起要求新上传的 iOS / iPadOS 应用使用 27 或更高版本的 SDK 构建，最低部署版本为 iOS 15。仓库里的 iOS 云构建使用 ARM64 `xcode-27` runner、Xcode 27.2 和 Flutter 3.47.7，打包前会检查实际选中的 iOS SDK 版本。[Apple 提交要求](https://developer.apple.com/app-store/submitting/)

| 应用 | 工作流 | GitHub Environment | 签名 Targets | ASC 状态查询 |
| --- | --- | --- | --- | --- |
| Jufu | [`Photo iOS Release`](.github/workflows/photo-ios-ci.yml) | `photo-production` | `Runner` | 支持 |
| RhinoSmart | [`RhinoSmart iOS Release`](.github/workflows/tripcost-ios-release.yml) | `tripcost-production` | `Runner`、`AppWidget` | 支持 |
| LAURUS | [`Hearthio iOS Release`](.github/workflows/donesome-ios-release.yml) | `hearthio-production` | `Runner` | 支持 |
| KIFXPRO | [`KIFXPRO iOS Release`](.github/workflows/sdpacket-ios-release.yml) | `sdpacket-production` | `Runner` | 支持 |
| PlotProof Lab | [`PlotProof Lab iOS Release`](.github/workflows/plotproof-lab-ios-release.yml) | `plotproof_lab-production` | `Runner` | 支持 |
| Steady21 | [`Steady21 iOS Release`](.github/workflows/steady21-ios-release.yml) | `steady-production` | `Runner` | 构建上传时回查 |
| Trip Delta | [`TripDelta iOS Release`](.github/workflows/tripdelta-ios-release.yml) | `tripdelta-production` | `Runner` | 构建上传时回查 |
| TRAFX | [`LangPack iOS Release`](.github/workflows/langpack-ios-release.yml) | `langpack-production` | `Runner` | 构建上传时回查 |
| ASTFX（CleanTrail） | [`ASTFX iOS Release`](.github/workflows/cleantrail-ios-release.yml) | `cleantrail-production` | `Runner` | 构建上传时回查 |
| JOVFX（PhotoReport） | [`JOVFX iOS Release`](.github/workflows/photoreport-ios-release.yml) | `photoreport-production` | `Runner` | 构建上传时回查 |
| Deynu（Almanac） | [`Deynu iOS Release`](.github/workflows/almanac-ios-release.yml) | `almanac-production` | `Runner` | 构建上传时回查 |
| Fylto（FilePeek） | [`Fylto iOS Release`](.github/workflows/filepeek-ios-release.yml) | `filepeek-production` | `Runner` | 构建上传时回查 |
| ISDFX | [`ISDFX iOS Release`](.github/workflows/isdfx-ios-release.yml) | `isdfx-production` | `Runner` | 构建上传时回查 |
| PJRFX（Looters） | [`PJRFX iOS Release`](.github/workflows/looters-ios-release.yml) | `looters-production` | `Runner` | 构建上传时回查 |
| DDJFX | [`DDJFX iOS Release`](.github/workflows/ddjfx-ios-release.yml) | `ddjfx-production` | `Runner` | 使用指定构建号，上传后回查 |

`DIAFX`、`ReaderEdit`、`Somniloquy` 和 `Refqo` 使用本地 iOS 构建入口。

### 发布开关

- `upload_to_asc=false` 是默认值：执行签名构建并保留产物，但不上传 App Store Connect。
- `auto_create_store_version=true` 要求同时设置 `upload_to_asc=true`；它只创建或复用商店版本，不会提交审核。
- 在提供 `submit` 开关的构建发布工作流中，`submit=true` 要求同时设置 `auto_create_store_version=true`；只有该开关为 `true` 时才会在版本和构建准备完成后提交审核。`submit=false` 不会提交。TripDelta 工作流仅支持打包与 ASC 上传。
- [`ASC Submit Review`](.github/workflows/asc-submit-review.yml) 可从 `main` 独立提交已经存在且已关联有效构建的商店版本；手动运行时只需选择应用 Environment 和版本号，不会重新构建、上传 IPA、创建商店版本或修改元数据。
- `update_asc_text_metadata` 和 `replace_asc_media` 只有在自动创建商店版本时才能启用，并且只处理应用 `app-store/metadata.yml` 中明确声明的字段或媒体集合。
- 非空 `release_notes_json` 要求 `update_asc_text_metadata=true`。`whats_new` 不再交给外部构建 action 直接创建 locale：仓库脚本会优先使用已有版本 locale；仅有一个请求 locale 时，才允许安全映射到应用主 locale 或唯一现有 locale。脚本只 PATCH `whatsNew`，不会创建 App Info locale，并会读取 ASC 结果进行逐项校验。
- 模板中的其他文本字段，例如名称、描述、关键词、版权、IDFA 和审核信息，仍由构建 action 处理；`whats_new` 会从交给 action 的临时 manifest 中移除，避免两条写入路径冲突。
- 大部分元数据模板默认只声明出口合规字段；RhinoSmart 模板另已声明中英文名称 `RhinoSmart`。描述、更新说明和媒体示例仍为注释，启用开关不会修改未声明的内容；元数据上传开关默认关闭。

工作流存在不代表某次运行已经成功。签名构建、IPA 产物、ASC 接收、处理完成、TestFlight 可用和 App Review 状态是不同的证据层级，应以对应运行的 Job Summary、Artifacts 和 App Store Connect 状态为准。

### 使用已上传的 ASC 构建

[`ASC Existing Build Release`](.github/workflows/asc-existing-build-release.yml) 用于 IPA 已上传且不需要重新打包的情况。它支持 `photo-production`、`hearthio-production`、`tripcost-production`、`sdpacket-production` 和 `plotproof_lab-production`，手动运行时需要提供：

- `app_environment`：目标应用的受保护 Environment。
- `marketing_version`、`build_number`：ASC 中已经存在的准确版本号和构建号。
- `release_notes_json`：可选的 locale-to-`whats_new` JSON；默认 `{}`，不会修改更新说明。
- `submit`：是否在版本和构建关联完成后提交审核，默认 `false`。

该工作流只验证指定构建已经达到 `processing_complete`，然后创建或复用 App Store 版本、关联现有构建、可选同步并回读验证 `whats_new`、可选提交审核。它不执行 Flutter/Xcode 构建，不上传新 IPA，也不读取分发证书或描述文件。状态、商店版本、更新说明和审核提交结果会作为 JSON Artifact 保留 30 天。

### Environment 配置名

每个发布工作流只读取自己的受保护 Environment。请配置名称，不要把真实签名材料提交到仓库。

完整签名构建工作流需要：

- Variables：`APPLE_TEAM_ID`、`IOS_BUNDLE_ID`、`IOS_SCHEME`
- Secrets：`IOS_DISTRIBUTION_P12_BASE64`、`IOS_DISTRIBUTION_P12_PASSWORD`、`IOS_APPSTORE_PROFILE_BASE64`

上传 ASC、操作商店版本、查询或提交审核时还需要：

- Variables：`ASC_KEY_ID`、`ASC_ISSUER_ID`
- Secret：`ASC_API_KEY_P8`

`ASC_API_KEY_P8` 可保存为原始 PEM、Base64、转义换行的 PEM、JSON 字符串、`ASC_API_KEY_P8=...` 赋值形式或双层 Base64；构建、查询、更新说明和提交审核共用同一套 P-256 私钥规范化逻辑。不要在日志、README 或仓库文件中保存真实密钥。

只读状态查询只需要相应资源的读取权限；根据 [Apple 官方提交权限说明](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app)，提交审核需要 Account Holder、Admin 或 App Manager 角色，因此用于创建版本、关联构建、更新元数据和提交审核的 API Key 建议至少赋予 App Manager 权限。若只读查询成功但写操作返回 `FORBIDDEN`，应先检查 ASC API Key 角色和应用访问范围。`ASC Existing Build Release` 还会读取 `APPLE_TEAM_ID`、`IOS_BUNDLE_ID` 和 `IOS_SCHEME` 以生成受校验的应用配置，但不需要 P12 或描述文件 Secrets。

### 新应用接入 ASC 审核工具

- Ruby 查询和提交脚本本身不需要针对新应用修改。[`query-asc-review-status.rb`](.github/scripts/query-asc-review-status.rb) 和 [`submit-asc-review.rb`](.github/scripts/submit-asc-review.rb) 都通过 Bundle ID、版本号和 ASC 凭据运行，可供不同应用共用。
- [`ASC Review Status`](.github/workflows/asc-review-status.yml)、[`ASC Submit Review`](.github/workflows/asc-submit-review.yml) 和 [`ASC Existing Build Release`](.github/workflows/asc-existing-build-release.yml) 的 `app_environment` 下拉选项是静态白名单。新增应用时，需要把 Environment 名称加入三个工作流的 `workflow_dispatch.inputs.app_environment.options`。
- 现有构建发布还需要在 [`ios_release_apps.rb`](.github/scripts/lib/ios_release_apps.rb) 中登记应用名、工程目录、workspace、签名 targets 和元数据模板路径；TripCost 的 Widget target 也在这里维护。
- 同时需要在仓库中创建对应的受保护 GitHub Environment，并配置 Variable `IOS_BUNDLE_ID`、`ASC_KEY_ID`、`ASC_ISSUER_ID` 和 Secret `ASC_API_KEY_P8`。

因此，新增应用不需要改动 ASC 查询或提交逻辑，但需要维护三个 workflow 的项目白名单；若要支持现有构建发布，还需要登记应用配置。

`TripCost` 的描述文件归档需同时覆盖主应用和 `<IOS_BUNDLE_ID>.widget`。构建号在仅打包时来自 GitHub run number，上传时按 ASC 中现有构建号递增。ISDFX 打包使用输入的构建号。

## 其他自动化

- [`LangPack Mobile`](.github/workflows/langpack-mobile.yml) 为 `apps/langpack/` 提供静态检查、模拟服务测试、Android Debug APK 和无签名 iOS 模拟器构建。在 TRAFX、根目录 `.fvmrc` 或工作流本身变更时运行，不使用生产签名、不上传 ASC。正式打包使用独立的 [`LangPack iOS Release`](.github/workflows/langpack-ios-release.yml) 和通用 Android 入口；签名配置及运行步骤见 [`apps/langpack/README.md`](apps/langpack/README.md#正式打包接入)。
- 使用 [`./android-release`](docs/android-packaging.md#签名-aab-自动化) 检查应用、首次接入签名、云构建及验收。运行 `./android-release langpack` 只读检查，已接入应用加 `--build` 直接构建签名 AAB。
- [`Android Package`](.github/workflows/android-package.yml) 是多个 Android Flutter 工程共用的手动打包入口，包含 TRAFX（`app=langpack`，独立 `LANGPACK_ANDROID_*` 凭据）。该工作流不使用 GitHub Environment，按应用前缀读取 Repository Secrets 中的独立签名凭据，并保留 APK/AAB Artifact。打包入口见 [`docs/android-packaging.md`](docs/android-packaging.md)，已有/新建马甲的完整接入指南见 [`docs/android-majia-configuration.md`](docs/android-majia-configuration.md)。
- [`ASC Submit Review`](.github/workflows/asc-submit-review.yml) 使用与构建发布流程相同的仓库内提交脚本，可独立提交现有版本；结果会写入 Job Summary 并保留 30 天 JSON 证据。已提交版本会作为幂等 no-op 返回。
- [`ASC Existing Build Release`](.github/workflows/asc-existing-build-release.yml) 为五个生产 Environment 创建或复用商店版本并关联已处理构建，可选更新说明和提交审核，不重新打包或上传 IPA。
- [`ASC Review Status`](.github/workflows/asc-review-status.yml) 是只读查询，可按版本获取五个生产 Environment 对应应用的 ASC 处理、TestFlight 与审核状态，并保留 30 天 JSON 快照。
- [`PlotProof lesson content refresh`](.github/workflows/plotproof-content-refresh.yml) 每周一 `03:17 UTC` 自动运行，也可手动触发；它生成并校验公开数据课程包，只在内容变化时提交 `lesson_pack.json`。
- 发布输入与 ASC 状态解析的 Ruby 测试位于 [`.github/scripts/`](.github/scripts/)，修改工作流或共用脚本时应一并运行。

## 本地开发

本地开发、Android 和 iOS 云构建统一使用 Flutter 3.47.7（Dart 3.13.5）。根目录的 [`.fvmrc`](.fvmrc) 指定默认版本。Android Package 和 LangPack Mobile 直接读取该文件。应用自己的 `.fvmrc` 及 iOS 签名构建配置应与它保持一致，升级 iOS 构建工具时还需核对对应的 ARM64 SDK 校验和。

iOS 构建还需要 Xcode 27 或更新版本和 CocoaPods。归档前可用 `xcrun --sdk iphoneos --show-sdk-version` 核对当前 Xcode 的 SDK 版本。上传前在应用归档的 `Info.plist` 核对 `DTSDKName`（`iphoneos27.0` 或更新版本）和 `MinimumOSVersion`（`15.0` 或更新版本）。

首次使用请在仓库根目录运行 `fvm install`，再进入上表中的 Flutter 工程目录执行以下命令。通过 FVM 调用可避免系统中其他版本的 Flutter 改写依赖锁文件。

```sh
fvm flutter pub get
fvm flutter analyze
fvm flutter test
```

部分应用还需要代码生成、特定 `--dart-define` 或额外平台验证，请先阅读该应用自己的 README。自动化测试、模拟器和无签名构建均不能替代真机权限、系统分享/打印、通知、网络异常或商店审核验证。
