# RhinoSmart

RhinoSmart 是旅行真实消费成本助手（项目目录为 `apps/tripcost`，开发代号为 TripCost）。Flutter 主应用支持 iOS 15+ 与 Android 24+；已具备精确金额、Drift、Frankfurter v2 与离线汇率链路、快速换算、支付成本与 DCC，以及行程 CRUD、预算仪表盘、消费账本、实际入账和本地费用校准。历史汇率与支付规则均以快照随消费保存。iCloud 与 Widget 仅在 Apple 平台启用；Android OCR 使用随包分发的本机模型。

## 本地启动

TripCost 使用 Flutter 3.41.9 / Dart 3.11.5。FVM 读取本目录的 `.fvmrc`。

```bash
fvm install
fvm flutter pub get
fvm flutter gen-l10n
fvm flutter test
fvm flutter run -d <ios-simulator-id>
```

Android 使用正式包名 `com.tripcost.lite`。云端 APK/AAB 由仓库根目录的 `Android Package` 工作流生成；没有 `TRIPCOST_ANDROID_*` 正式签名 Secrets 时，只能以 `sign_release=false` 生成内部验证包。

iOS 本地 Xcode 16.2 构建将 `connectivity_plus` 固定在 6.1.x；7.3.x 的 iOS 源码引用了该 SDK 尚未提供的 `NWPath.isUltraConstrained`，升级依赖前需先核对 Xcode SDK。

环境参数通过 `--dart-define` 注入：

```bash
fvm flutter run \
  --dart-define=APP_FLAVOR=development \
  --dart-define=API_BASE_URL=https://api.frankfurter.dev
```

## S86 A 面

iOS 和 Android 冷启动先按实际安装版本查询 `tripcost.fit/_zt/check-update`。A 面挂载 `packages/s86_app` 的 S86 客户端。B 面启动旅程数据库、首次引导和现有导航。分流查询失败时进入旅程。

S86 部署参数随构建注入。使用本机受保护的配置文件传给 `--dart-define-from-file`，运行配置只使用获准的同一部署环境。

| 参数 | 用途 |
| --- | --- |
| `S86_API_BASE_URL`、`S86_H5_BASE_URL`、`S86_STATIC_BASE_URL` | HTTPS API、业务页及静态资源地址 |
| `S86_WS_URL` | WSS 行情和交易会话地址 |
| `S86_PACKAGE_NAME`、`S86_PASSWORD_SECRET` | S86 服务侧包名和密码签名参数 |
| `S86_CLIENT_VARIANT`、`S86_CLIENT_TIMEZONE`、`S86_CLIENT_VERSION` | 可选的页面版本、时区及 S86 客户端版本 |
| `S86_ACCESS_LINE_LIST_KEY`、`S86_ACCESS_LINE_SIGNING_KEY` | 可选的线路列表解析和签名校验参数。未配置时使用指定 API 地址 |

API、包名和密码签名参数也可使用原来的 `S86_ACCOUNT_API_BASE_URL`、`S86_ACCOUNT_PACKAGE_NAME` 和 `S86_ACCOUNT_PASSWORD_SECRET`。缺少必要配置时，A 面显示 S86 暂不可用。B 面只需要旅程配置。

Firebase 手机验证及 Google 登录依赖 TripCost 自己的原生应用注册。接入时设置 `S86_FIREBASE_PROJECT_ID`、`S86_FIREBASE_MESSAGING_SENDER_ID`、`S86_FIREBASE_API_KEY` 与对应平台的 `S86_FIREBASE_ANDROID_APP_ID` 或 `S86_FIREBASE_IOS_APP_ID`。iOS 还要提供 `S86_FIREBASE_IOS_BUNDLE_ID`。Google OAuth 使用 `S86_GOOGLE_WEB_CLIENT_ID` 和适用的 `S86_GOOGLE_IOS_CLIENT_ID`。iOS 的 Firebase 编码 App ID 和 Google 反向客户端 ID 需要注册为 Runner 的实际 URL scheme。独立版 `flutter_s86` 仅作为代码和资源来源，现有 V2–V6 联调示例仍位于 `packages/s86_market/example`。

## 生成 Pigeon 契约

```bash
./tool/generate_pigeon.sh
```

提交 schema 与 Dart/Swift 生成产物。中英文显示名统一为 RhinoSmart，Apple 标识保持现有值；能力、签名材料和人工验收边界见 `docs/IOS_CAPABILITIES.md`。

## iOS 云构建

仓库通过手动触发的 `RhinoSmart iOS Release` GitHub Actions 工作流归档 Runner 和 AppWidget。工作流默认不上传 App Store Connect；生产签名材料只存放在受保护的 `tripcost-production` Environment 中。

- 构建配置：`.github/ios-build.yml`
- 工作流：[`../../.github/workflows/tripcost-ios-release.yml`](../../.github/workflows/tripcost-ios-release.yml)
- 首次验证：使用 `upload_to_asc=false`，并核对远端 SHA、IPA 中的两个 Bundle ID、签名 Team 和 embedded profiles。
- 正式上传：确认使用未占用的 build number 后，再使用 `upload_to_asc=true`。

## 生成数据库代码与 schema

```bash
dart run build_runner build --delete-conflicting-outputs
dart run drift_dev schema dump \
  lib/core/storage/database/app_database.dart \
  drift_schemas/
dart run drift_dev schema generate \
  drift_schemas/ \
  test/generated_migrations/
```

每次提升 `AppDatabase.schemaVersion` 时同时提交新 schema 导出、显式升级步骤和旧版本迁移测试。

## 汇率网络冒烟

默认测试不会访问公网。需要单独验证 Frankfurter v2 的币种、批量和历史接口时运行：

```bash
RUN_FRANKFURTER_SMOKE=1 \
  flutter test test/core/rates/data/frankfurter_live_smoke_test.dart
```

连接类型只用于执行“仅 Wi-Fi”策略，不能证明互联网一定可用；实际请求仍通过超时、错误映射、缓存回退和指数退避处理失败。

## Online privacy policy

In Settings → Privacy and about, tap Privacy policy to open
`https://tripcost.fit/privacy.html?lang=zh|en` in the device's default browser.
The URL follows the selected app language, or the system language when the app
follows the system.
