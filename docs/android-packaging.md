# Android 通用打包

[`Android Package`](../.github/workflows/android-package.yml) 是所有已包含 Android 平台的 Flutter 马甲包共用的手动 GitHub Actions 工作流。它不使用 GitHub Environment，也不会上传 Google Play；运行结束后将 APK 或 AAB 作为 Actions Artifact 保留 30 天。

本地和云端使用仓库根目录 [`.fvmrc`](../.fvmrc) 指定的 Flutter 3.47.7（Dart 3.13.5）。本地从应用目录运行 `fvm flutter pub get` 和 `fvm flutter build apk --debug`。Android 构建使用 JDK 17 或 21 以及各工程自带的 Gradle Wrapper。

## 签名 AAB 自动化

从仓库根目录运行 [`./android-release`](../android-release)。省略版本时读取应用的 `pubspec.yaml`。用 `--version 1.0.0+1` 指定本次构建的版本和构建号，源码版本不变。所有命令都不会上传 Google Play。

| 场景 | 命令 | 行为 |
|---|---|---|
| 查看接入计划和缺项 | `./android-release apps/newapp` | 只读核对本地配置、签名、main 和远端凭据名称 |
| 新应用首次接入并打包 | `./android-release apps/newapp --bootstrap` | 自动登记、按需提交和推送、生成或复用独立密钥、补齐四项 Secrets、构建及验收 |
| 已接入应用直接打包 | `./android-release langpack --build --version 1.0.0+1` | 使用已有签名，构建远端 main |
| 同时发布已审阅的代码 | `./android-release langpack --build --push` | 提交指定应用已暂存的改动，按需推送，核对远端提交后构建 |
| 继续已有运行 | `./android-release langpack --resume 49242092234 --version 1.0.0+1` | 按运行 URL 末尾的 ID 等待和下载，不再次触发 |
| 复验本地包 | `./android-release langpack --verify /path/to/app-release.aab --version 1.0.0+1` | 离线检查，不访问 GitHub |

也可在 Codex 中使用仓库技能 [`$majia-android-release`](../.codex/skills/majia-android-release/SKILL.md)，例如“给 apps/newapp 首次接入 Android，创建独立签名、配置 Secrets、提交并推送到 main，云构建签名 AAB 1.0.0（1）并验收。”

### 接入前准备

1. 使用 Python 3.9+、Git、已登录的 GitHub CLI、本机 JDK 和 bundletool。支持 Android Studio 内置 JBR，bundletool 可用命令行、`BUNDLETOOL_JAR` 指向的完整 JAR，或本机已缓存的兼容 Gradle 依赖。脚本只对 `use032026/majia` 的 `origin` 执行远端操作。需要能读取 Actions Secrets 名称和运行工作流，首次接入还需相应写权限。
2. 项目应具备 Flutter Android 工程、独立正式包名、可识别的显示名、`x.y.z+正整数` 版本。支持仓库的 Kotlin Gradle 签名约定及默认 Flutter 模板。自定义变体、动态包名、占位包名或身份冲突会停止。显示名无法自动识别时用 `--name`，新应用默认以目录名生成前缀，也可传 `--prefix`。
3. 项目已在 main 时无需手动暂存。新源码先审阅并按文件暂存。自动提交仅覆盖目标应用已暂存的文件和脚本生成的接入改动，跳过 iOS、其他桌面和站点目录。未暂存的相关文件、已改动的共享配置或跨应用待推送提交会阻止发布。仅自动补充登记表、工作流下拉选项、标准 Gradle 签名和 Git 忽略规则。无变更时不创建空提交。
4. 默认签名目录为 `~/Documents/AppSigning/<应用显示名>/`。新建文件为 `upload-keystore.jks` 和 `key.properties`，仅当前用户可读写。已有签名目录不同，或未登记项目遇到同名签名时，确认归属后用 `--signing-dir` 指定原签名目录。新密钥请另做受控备份。**已发布应用必须找回原签名。** 远端已有凭据而本地签名缺失、签名文件不全或密钥不可用时，脚本停止。GitHub 不提供 Secret 明文回读，脚本只补缺项，最终通过产物验签确认。

### 验收与恢复

- 仅接受目标工作流、应用及 main 分支的成功签名 AAB 任务。新触发的任务额外核对提交 SHA。按 GitHub 提供的归档 SHA-256 校验分段下载，使用 bundletool、jarsigner、本地证书和逐文件摘要检查包名、版本、正式签名与文件完整性。
- 下载 AAB 的 ZIP 归档前，脚本用 `gh api --help` 检测本机是否支持 `--allow-escape-sequences`。支持时只对归档分段启用该选项，避免 GitHub CLI 将二进制内容误判为终端控制字符。脚本直接接收这些字节，不输出到终端。旧版 CLI 沿用原参数。若此前因此中断，使用原运行编号和版本执行 `--resume` 即可重新下载验收。
- 通过后在 `apps/<项目>/artifacts/android-release-<版本>-<构建号>-run<运行ID>-<尝试号>/` 保存 AAB、`verification.json` 和 `SHA256SUMS.txt`。报告记录签名工具警告。验证不包含真机安装或商店处理。
- 退出码 0 表示检查就绪或任务成功，2 表示检查存在待办或参数无效，1 表示执行失败。遇到网络中断或未收到运行链接时先核对 GitHub Actions，再用同一运行 ID 和预期版本继续。脚本不会自行重试触发、强推或覆盖交付物。写入凭据中断可在核实本地签名后重跑首次接入，补齐尚缺的项。
- 离线测试命令为 `python3 -B -m unittest discover -s .github/scripts/android_release -t .github/scripts`。测试使用临时 Git 仓库和合成凭据，模拟所有远端写操作。

## 使用方法

在 GitHub 的 **Actions → Android Package → Run workflow** 中选择应用、产物类型和可选版本号/构建号。

- `apk`：生成可安装的 Release APK。
- `appbundle`：生成供 Google Play 上传的 Release AAB。
- `sign_release=true`（默认）：使用所选应用的独立签名凭据；缺少任何一项凭据时直接失败，绝不静默改为 debug 签名。
- `sign_release=false`：仅供内部验证。应用现有 Gradle 配置会使用 debug key 构建 Release 变体，不能上传商店。

## 每个应用的凭据

不需要创建 GitHub Environment。只需在仓库 **Settings → Secrets and variables → Actions → Secrets** 创建该应用对应的四个 Repository secrets：

| 应用 | 凭据前缀 |
| --- | --- |
| Almanac | `ALMANAC` |
| DIAFX | `DIARY` |
| DDJFX | `DDJFX` |
| ISDFX | `ISDFX` |
| ReaderEdit | `READEREDIT` |
| Somniloquy | `SOMNILOQUY` |
| CleanTrail | `CLEANTRAIL` |
| CoCFX | `COCFX` |
| Fylto (apps/filepeek) | `FILEPEEK` |
| LAURUS / Hearthio | `HEARTHIO` |
| TRAFX | `LANGPACK` |
| looters | `LOOTERS` |
| Jufu | `PHOTO` |
| PlotProof Lab | `PLOTPROOF_LAB` |
| KIFXPRO | `SDPACKET` |
| Steady21 | `STEADY21` |
| RhinoSmart | `TRIPCOST` |
| Trip Delta | `TRIPDELTA` |
| XJDFX | `XJDFX` |

以 Jufu 为例，需要创建：

```text
PHOTO_ANDROID_KEYSTORE_BASE64
PHOTO_ANDROID_KEYSTORE_PASSWORD
PHOTO_ANDROID_KEY_ALIAS
PHOTO_ANDROID_KEY_PASSWORD
```

`*_ANDROID_KEYSTORE_BASE64` 是 JKS 或 PKCS#12 文件的单行 Base64 内容。macOS 可用 `base64 -i release.jks | tr -d '\n'` 生成；不要提交 `key.properties`、`.jks`、`.keystore`、`.p12` 或任何密码到仓库。

应用清单和凭据前缀维护在 [`.github/android-packages.json`](../.github/android-packages.json)。新增 Android 马甲包时，先确保它有 `android/` 平台，再登记路径、显示名称、包名和新的凭据前缀。已有马甲的验签、新马甲的签名创建、接入工作流和常见故障处理见 [Android 马甲包配置指南](android-majia-configuration.md)。

## 当前范围

已登记项目以 [Android 应用清单](../.github/android-packages.json) 为准。`PhotoReport` 当前没有 Android 工程，因此不能由此工作流打包。TripCost 已使用 `com.tripcost.lite` 接入；未配置 `TRIPCOST_ANDROID_*` Secrets 前，只能用 `sign_release=false` 生成内部验证包。

TRAFX 选择 `app=langpack`，包名为 `com.trafx.lite`，仅从 `LANGPACK_ANDROID_*` 四项 Repository Secrets 生成本应用的签名配置。正式打包保持 `sign_release=true`，缺少任一凭据即失败。配置步骤见 [TRAFX 正式打包接入](../apps/langpack/README.md#正式打包接入)。

许多现有工程仍使用 `com.example.*` 占位 Application ID。工作流可以构建，但这类应用在注册正式包名、配置 Play Console 和验证签名身份之前，不应视作可发布的商店构建。
