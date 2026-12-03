# 手机号码校验数据

`lib/core/phone_metadata.g.dart` 取自 H5 锁定的 `libphonenumber-js@1.12.43` mobile 元数据。生成文件仅保留号码校验用到的字段与字符规则。原包采用 MIT 许可，数据来自 Apache-2.0 许可的 Google libphonenumber，许可证原文随本目录保留。

从 Flutter 项目根目录执行以下命令。输入为 H5 锁定版本解包后的目录，生成器会核对版本和元数据摘要。

```sh
node tool/generate_phone_metadata.cjs /path/to/libphonenumber-js
```

[libphonenumber-js 源码](https://gitlab.com/catamphetamine/libphonenumber-js) · [Google libphonenumber](https://github.com/google/libphonenumber)
