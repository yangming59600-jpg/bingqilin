# 冰淇淋授权管理（bingqilin_license）

冰淇淋纯离线进销存的授权管理工具，**仅授权方本人使用**。离线按机器码生成
Ed25519 签名的激活码，支持 iOS + 安卓。无账号、无服务器、无联网。

## 功能

- 输入/粘贴机器码（`ZH-XXXX-XXXX-XXXX`，可带平台段如 `ZH-IOS-…`），
  自动识别平台，识别不了手动选 iOS/安卓
- 7 / 15 / 30 / 60 / 90 / 180 / 365 天、自定义天数、永久、续期
  （在原到期日基础上加天数；原到期已过期时可从今天起算）
- 一键生成、一键复制、分享激活码
- 客户姓名、备注
- 授权历史记录（机器码/客户/天数/到期/生成时间/激活码），
  客户搜索、到期查询（未到期/30 天内到期/已过期/永久）、
  从记录一键续期、删除记录
- 记录备份恢复：JSON 导出/导入（合并、按激活码去重、带 SHA-256 校验），
  iOS/安卓双端互通，备份不含私钥
- 私钥管理：首次使用粘贴导入（校验派生公钥须与主 App 内置公钥一致），
  导出备份私钥（文件分享）、从备份文件恢复、清除本机私钥

## 激活码格式（与主 App 约定）

```
激活码 = base64url(payloadJson) + '.' + base64url(ed25519签名(payloadJson字节))
payload = {"v":2,"mid":"机器码","exp":到期unix秒(0=永久),
           "iat":签发unix秒,"days":天数(0=永久),"jti":"唯一编号"}
```

- base64url 为标准输出，含 `=` 填充；主 App 解码时应兼容带/不带填充。
- payload 字段顺序固定 `v, mid, exp, iat, days, jti`，`jti` 每次
  签发随机生成，主 App 记录已用编号/指纹，同一码每台只能用一次，
  续期必须重新生成；签名对象是 payload
  JSON 的 UTF-8 字节原文（不是 base64 文本）。
- `mid` 为规范化（去空白、转大写）后的机器码原文，含平台段则原样保留，
  平台选择只记入本工具的记录，不进入 payload。
- 主 App 内置公钥 hex：
  `86e382315126ea56856199447bb8bce1036c89bc34e702c630481db9f6aa11b7`

详细说明见上级目录 `授权机制说明.md`。

## 私钥安全

- **私钥绝不写进源码**，本工程任何文件都不含私钥。
- 私钥由使用者在工具内粘贴导入（32 字节种子，64 位 hex），
  明文存放在本机应用沙盒的 SQLite 数据库（`settings` 表），
  靠系统沙盒与手机锁屏保护，不是硬件级保管。
- 工具只装在授权方本人手机上；手机设锁屏密码；
  私钥备份文件含私钥原文，只存自己可控的安全位置，不要发给客户。
- 记录备份 JSON 不含私钥，可以在双端之间放心互通。

## 工程结构

本目录只含 `pubspec.yaml`、`analysis_options.yaml`、`lib/` 与本 README，
平台目录（`android/`、`ios/` 等）由 CI 用 `flutter create` 补齐：

```bash
# 在空目录生成平台骨架（org 与 project-name 必须一致）
flutter create --org com.zhihe --project-name bingqilin_license bingqilin_license_scaffold

# 把本工程的 pubspec.yaml、analysis_options.yaml、lib/ 覆盖进骨架后：
cd bingqilin_license_scaffold
flutter pub get
flutter analyze
flutter build apk --release        # 安卓
flutter build ios --release --no-codesign   # iOS（再走自签流程）
```

注意：

- 应用显示名「冰淇淋授权管理」需在平台骨架里设置：
  Android `android/app/src/main/AndroidManifest.xml` 的 `android:label`，
  iOS `ios/Runner/Info.plist` 的 `CFBundleDisplayName`。
- iOS 分享文件到部分 App 时如需锚点矩形（iPad），再给
  `ShareParams` 补 `sharePositionOrigin`；iPhone/安卓不需要。

## 依赖

`sqflite`、`path_provider`、`path`、`share_plus`、`file_picker`、
`crypto`（记录备份 SHA-256）、`cryptography`（Ed25519 签名）。
版本已在 `pubspec.yaml` 锁定到 API 已核对的大版本范围，
升级大版本前先核对 `SharePlus.instance.share(ShareParams(...))` 与
`FilePicker.platform.pickFiles(...)` 的 API 是否变化。

## 本地静态检查

开发环境无 Flutter/Dart，未做编译验证；已做文件清单、括号配平、
导入引用、敏感串（私钥）扫描与 payload/签名格式的等价脚本模拟，
结果见交付报告。正式出包前必须在 CI 跑 `flutter analyze` 与真机冒烟：
导入私钥 → 生成 → 主 App 激活 → 记录备份导出/导入 → 私钥备份/恢复。
