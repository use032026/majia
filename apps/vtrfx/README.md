# VTRFX 1.1.0 (2)

为手机上接收、压缩和转发视频的人设计。导入后先看编码和音轨，选择保留码流、压缩到目标大小或合并点播清单。成片在本机重新读取，支持对比、播放、存相册、另存和分享，原文件保留。

当前为 **Android 10+ 与 iOS 16+ 本地开发版**。未发布。新安装跟随系统语言与外观，也可在设置里单独选择简体中文、英语和明暗主题。

## 平台与示例

iOS 主应用和 Android 应用标识均为 `com.vtrfx.lite`。Android 新存入相册的成片位于 `Movies/VTRFX`。安装后可导入下列合成样片。

| 样片 | 试用方法 |
| --- | --- |
| [5 秒运动视频](docs/release/v1.1/android-media/motion-720.mp4) | 选择兼容压缩，设置 1 MB 目标，再看成片体积 |
| [双音轨视频](docs/release/v1.1/ios-media/samples/sdr-dual.mp4) | 分别选取两条 AAC 音轨，比较输出 |
| [HLG 视频](docs/release/v1.1/ios-media/samples/hlg-dual.mp4) | 在支持色调映射的设备上试用 HDR 转 SDR |
| [点播清单](docs/release/evidence/hls/) | 将主清单和两个分片目录一起复制到设备 |

## 从导入到成片

1. 从照片、系统文件选择器，或其他应用的分享面板打开视频。iPhone 分享扩展提示接收成功后回到 VTRFX。Android 多件分享会分别出现在最近任务中，并打开第一件的设置。要一次处理多件，请从首页进入「批量转换」。
2. 选「无损重封装」保留原视频和所选音轨的压缩数据。文件的头部、索引、附加元数据和体积可能变化。HEVC 转 H.264 需选「兼容压缩」，会损失一定画质。优先 H.264 High，实际档次和最大分辨率取决于编码器，超出能力时会提示。
3. 需要控制大小时，在兼容压缩下选「目标大小」。1 MB 按 1,000,000 字节计算，支持 0.10 至 50,000 MB，最多两位小数。应用预留音频与封装空间，预算过低会提示修改。若成片超出且仍能降低码率，最多再试一次，保留较小的有效成片。请以成片页实测为准。
4. 多条内嵌 AAC 需选择保留其中一路。HDR 可直接重封装，转 H.264 时要明确同意转 SDR，可能损失高光细节。Android 需 Android 12+ 及支持色调映射的解码器。不同设备的解码器能力可能不同。
5. 批量队列最多 20 个本地 MP4、MOV 或 M4V。可统一设置和逐项修改。按顺序在前台执行，单项失败可单独处理。暂停后当前文件从头转换，已完成的保留。再次启动可恢复队列。点成片查看详细参数，或将全部成功结果存入相册。

## M3U8 与断点续传

- **本地清单**　从[点播样片](docs/release/evidence/hls/)中一起复制 master.m3u8、mpegts 和 fmp4 两个子目录，保留相对路径。导入清单，按提示授权原文件夹。只有清单而缺少分片时无法生成视频。
- **网络清单**　输入自己有权保存的 HTTPS 点播直链，确认站点后选清晰度。支持同源、未加密、有结束标记的点播，常见 H.264 TS 和 H.264 或 HEVC 的 fMP4，可含 AAC。直播、加密内容、外置音轨组、字节范围分片和跨站资源暂不支持。
- **切到后台继续下载**　开启后 Android 使用前台传输服务，iOS 请求可用的系统后台时间。受系统和电量策略限制。若被终止，请重新提供相同链接或导入相同清单，再选同一版本。已完成且校验通过的分片可复用，最多保留 7 天。不会在进程退出后自行重新拉取。普通本地视频转码请保持前台。
- **管理副本**　清除本机任务会删除应用内导入副本、队列、分片缓存及未另存的内部成片。请先保存要留的结果。原片和已导出的副本保留。无需登录，无云端转码。

## 从源码运行

本次使用 Flutter 3.47.7、Dart 3.13.5、Xcode 27.2 和 Android SDK 36。使用 FVM 时按 .fvmrc 选择版本，已固定 Flutter 的环境可去掉 fvm 前缀。构建操作分别需要对应的平台工具链。

```sh
fvm flutter pub get
fvm flutter analyze --no-pub
fvm flutter test --no-pub
fvm flutter build apk --debug --no-pub
fvm flutter build ios --simulator --debug --no-pub
fvm flutter devices
```

在工程目录用 `fvm flutter run -d 设备ID` 启动所选设备。Android 工程位于 [android](android/)，iOS 打开 [Runner.xcworkspace](ios/Runner.xcworkspace)。iOS 分享扩展标识为 `com.vtrfx.lite.ShareExtension`，主程序与扩展共用 `group.com.vtrfx.lite`。iPhone 真机需在开发者账号中为这两个标识配置签名和相同的 App Group。Android 文件分享使用 `com.vtrfx.lite.files`。正式发行还需 Android 生产签名及双方隐私和合规核对。

[队列逻辑](lib/batch.dart) · [转换任务](lib/jobs.dart) · [点播合并](lib/hls.dart) · [断点缓存](lib/hls_cache.dart) · [iOS 媒体引擎](ios/Runner/VideoEngine.swift) · [Android 媒体引擎](android/app/src/main/kotlin/com/vtrfx/lite/VideoEngine.kt)

## 测试与原型

`flutter test` 会读取 `docs/release/evidence/hls/` 下的点播样片。从仓库克隆后，请保留清单和分片的相对路径。原生集成测试会安装测试应用并写入合成媒体，请单独使用空白测试模拟器。运行 `tools/native-ui/drive.sh` 前先执行 `mkdir -p docs/release/evidence/native-ui`。

[VTRFX 网页原型](VTRFX.html)演示首版交互。实际视频处理在 Flutter 应用中运行。
