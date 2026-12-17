# iOS 签名云构建与验收

在 majia 仓库根目录执行 [`./ios-release`](../ios-release)。新应用提供 Flutter 工程和独立的 Apple 签名资料。脚本从工程识别 Bundle ID、共享 Runner Scheme、工作流和生产环境。版本默认用 `pubspec.yaml`，也可以单次传 `--version 1.0.0+1`，不改源码版本。

## 一个新项目怎么接入

例如工程在 `apps/newapp`，资料在桌面的 `NewApp_com.company.newapp`。先看缺项，核对待提交内容，再执行首次接入。

```sh
./ios-release apps/newapp --version 1.0.0+1 --upload
./ios-release apps/newapp --version 1.0.0+1 --bootstrap --upload
```

第一条只读。第二条会按需提交和推送到 main、配置该应用的 GitHub Environment、启动云构建并上传 ASC。只打签名包时两条都去掉 `--upload`。资料不在桌面或有多个同名包的目录时，追加 `--signing-dir "/实际签名资料目录"`。

在 Codex 中也可以用 [`$majia-ios-release`](../.codex/skills/majia-ios-release/SKILL.md)，例如“给 apps/newapp 按 TRAFX 流程首次接入 iOS，资料在桌面 NewApp_com.company.newapp。提交并推送 main，云构建签名 1.0.0（1），验收并上传 ASC，不提审。”

| 任务 | 参数，放在 `./ios-release APP` 后 |
| --- | --- |
| 只检查签名打包条件 | 不加参数 |
| 只检查签名、ASC 权限和版本占用 | `--upload`，仅用本机资料进行 ASC 只读查询 |
| 仅配置签名和 ASC 环境 | `--configure --upload`，不推送、不触发构建 |
| 已接入，打签名包 | `--build` |
| 已接入，打包、上传并核验构建 | `--build --upload --version 1.0.1+2` |
| 同时提交已审阅的本应用改动并推送 | 在 `--build` 后加 `--push` |
| 恢复已有任务 | `--resume RUN_ID --version 1.0.0+1`，可加 `--upload --signing-dir DIR` 比对实时 ASC 记录 |
| 离线验证 | `--verify /path/to/App.ipa --dsym /path/to/dSYMs.zip --version 1.0.0+1`，可加 `--signing-dir DIR` 比对签名原件 |

## 准备资料

在 macOS 安装 Xcode 命令行工具、Python 3.9+、Ruby 3、OpenSSL 3 和能返回运行链接的 GitHub CLI。登录有对应权限的 GitHub 账号，确保 origin 的读写地址均为 `use032026/majia`。首次创建环境需要仓库管理权限。脚本不创建 Apple 开发者账号、证书、描述文件或 ASC 应用记录。

签名资料放在仓库外。桌面自动发现只匹配唯一的 `名称_BundleID` 目录，适用于预检、首次接入、配置和已接入应用的上传。资料目录结构如下。

```text
ci/variables.env
ci/IOS_DISTRIBUTION_P12_PASSWORD.txt
signing/distribution.p12
profiles/appstore.mobileprovision
keys/asc/AuthKey_<ASC_KEY_ID>.p8
```

- `variables.env` 为每行一个 `KEY=VALUE`，填写 `APPLE_TEAM_ID`、`IOS_BUNDLE_ID` 和 `IOS_SCHEME`。Scheme 留空时使用经工程核实的 Runner。上传还需 `ASC_KEY_ID`、`ASC_ISSUER_ID` 和对应 P8。可选 `ASC_APP_ID` 仅用于本地交叉核验。脚本不执行该文件，不使用 APNs 私钥。
- 脚本核对 P12 口令、证书私钥配对、团队、有效期、描述文件的 CMS 内容签名、App Store 用途和证书绑定，并从原件生成 Base64。如果同时有 `signing/distribution.cer`、`ci/IOS_DISTRIBUTION_P12_BASE64.txt` 或 `ci/IOS_APPSTORE_PROFILE_BASE64.txt`，会逐一核对。离线检查无法确认吊销状态或 Apple 写权限。
- 首次接入、配置模式将没有分支约束的新环境或空白环境限制到 main，保留已有的自定义保护规则并在不兼容时停止。只补齐缺项。完整上传共 5 个变量和 4 个密钥，仅签名为 3 个变量和 3 个密钥。变量能回读比对，GitHub 密钥只能核对名称。旧值错配或过期需单独处理，脚本不会轮换密钥。
- 已配置环境的 `--build --upload` 优先使用本地资料查询 ASC。缺少资料时，仅对 [ASC 只读工作流](../.github/workflows/asc-review-status.yml) 已支持的环境运行云端构建号查询。首次自动生成的工作流不修改共享查询白名单，后续可继续使用本机签名资料。

## 发布边界

- 支持 `apps/名称` 和嵌套 Flutter 工程。首次自动生成针对 CocoaPods、共享 Runner、Release 归档、真实包名及单一签名 Target。复用现有专属工作流，缺少时按仓库固定版本的构建引擎生成一份。Widget 等多 Target 需独立配置全套描述文件。占位包名或动态身份无法确认时停止。
- 在 main 上先审阅并精确暂存本次应用的源文件。自动提交限已暂存的相关文件及新生成的专属工作流和元数据模板。未暂存应用改动、其他项目的待推送提交、签名材料或未审阅的工作流变更会阻止自动发布。保留其他任务的暂存文件。已同步时不创建空提交。
- 触发前重新检查环境和 main，触发后比对运行 SHA。新生成工作流还在云端校验预期 SHA。已有工作流没有此输入时，GitHub 按分支触发，请避免在触发瞬间并行更新 main。
- 只读预检中，`file_picker` 媒体模块与缺失相册用途说明的组合会产生 90683 风险提示。根据应用真实用途处理。如果只做文档读写，可在支持的插件版本关闭 `Pod::PICKER_MEDIA` 与 `Pod::PICKER_AUDIO`，重新运行 `pod install` 并核对锁文件。
- 云端先检查导出包、签名和上传条件，上传后等待 Apple 处理。不会创建商店版本、关联审核构建、填写出口合规问卷、修改文案媒体或提审。新建的元数据模板是空映射，共用准备脚本有加密字段默认值，但商店操作始终关闭。TestFlight 的 `MISSING_EXPORT_COMPLIANCE` 仍需单独确认。

## 续查和验收

下载 Actions 产物和运行日志的 ZIP 时，脚本会检查本机 `gh api --help`。支持 `--allow-escape-sequences` 的版本仅在这两类下载中启用该选项，避免把 ZIP 字节误判为终端控制字符。二进制内容由脚本直接接收，不输出到终端。旧版 CLI 沿用原参数。若此前因该问题中断，用原运行编号执行 `--resume` 即可重新下载验收，无需重新构建或上传。

触发请求结果不确定时先查看 Actions 已有运行，按 URL 末尾的数字执行 `--resume`。请求只发送一次。已接收、处理中或已存在构建时不重复上传。修复后只有原号全部为 `FAILED` 且没有预发布构建时才可用 `--retry-failed` 配合上传。核对新旧上传 ID，避免将上一次的状态当作当前结果。

成功后在应用的 `artifacts/ios-release-版本-构建号-run运行ID-尝试号/` 保存 IPA、可用的 dSYMs.zip、云端检查记录、`SHA256SUMS.txt` 和 `verification.json`。上传模式还保留 `asc-status.json`。验收比对 GitHub 归档摘要、云端 IPA 哈希、严格代码签名、描述文件、架构、包名、版本和符号 UUID。上传需明确看到 `COMPLETE` 与 `VALID`，不代表 TestFlight 已分发、真机运行或 App Review 已通过。

退出码 0 表示当前操作成功，2 表示预检有待办或输入不合规，1 表示执行失败。临时解包自动清理，凭据、交付物和诊断证据不纳入 Git。

本地回归不接触真实服务，执行 `PYTHONPATH=.github/scripts python3 -B -m unittest discover -s .github/scripts/ios_release`。
