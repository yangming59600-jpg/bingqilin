# 冰淇淋（主 App）

复刻微商进销存 5.7.5 核心功能，方案一清爽白底深绿界面。
已删除：打印 / 广告 / 会员 / 登录 / 云同步 / 商品有效期 / 商品描述 / 扫码 / 保存并新增。

- App 名：冰淇淋；包名：`com.zhihe.app`
- 金额一律整数分存储，SQLite 事务保证订单编辑/删除时库存回滚不重复扣减。
- 历史订单保存成交价与成本快照，改价/删商品/删客户不影响旧账（软删 + 名称快照）。

## 工程结构

```
pubspec.yaml
analysis_options.yaml
lib/
  main.dart            入口、激活门、底部五栏（订单/商品/客户/统计/我的）
  models.dart          金额/数量/日期格式化、订单类型、明细草稿
  db.dart              SQLite 建表与全部业务数据逻辑
  services.dart        激活验签、备份 .bql、Excel(xlsx) 导出/导入、图片
  xlsx.dart            真 .xlsx 编解码（OOXML，复用 archive，无新依赖）
  pages/
    common.dart        橙色顶栏、表单行、缩略图等共用组件
    orders_page.dart   订单列表/详情/开单编辑（选客户绑价、切档、手动改价、退货）
    products_page.dart 商品列表/明细、分类管理、价格档位管理
    partners_page.dart 客户/供应商列表、详情（欠款/收款/退货/历史）
    stats_page.dart    报表、库存管理、财务收支
    mine_page.dart     我的：店铺/档位/分类/备份恢复/导入导出/激活/关于
    activation_page.dart 激活页（机器码复制、激活码输入）
```

本目录只有 `pubspec.yaml + lib + analysis_options.yaml`，`android/` 与 `ios/`
平台目录由 CI 在编译前用 flutter create 补齐（见下）。

## CI 编译（GitHub Actions）

```bash
flutter create --org com.zhihe --project-name bingqilin --platforms=android,ios .
# 上面命令会生成 android/ ios/ 并保留已有 lib/ 与 pubspec.yaml
# （若 pubspec.yaml 被覆盖，需先备份再还原；建议 create 到临时目录后只拷 android/ ios/）
```

更稳妥的做法：

```bash
mkdir /tmp/scaffold && cd /tmp/scaffold
flutter create --org com.zhihe --project-name bingqilin --platforms=android,ios .
cp -r android ios "$GITHUB_WORKSPACE/app/"
cd "$GITHUB_WORKSPACE/app"
```

然后改名与权限：

1. Android：`android/app/src/main/AndroidManifest.xml` 中
   `android:label="冰淇淋"`；包名由 `--org com.zhihe --project-name bingqilin`
   生成为 `com.zhihe.zhihe`，需改为 `com.zhihe.app`
   （改 `android/app/build.gradle` 的 `applicationId` 与 namespace，
   及 `MainActivity` 所在包目录）。
   相册/拍照由 image_picker 处理，现代 Android/iOS 无需额外声明；
   如需相机权限，image_picker 会走系统相机 Intent。
2. iOS：`ios/Runner/Info.plist` 中 `CFBundleDisplayName` 改为 `冰淇淋`，
   并添加权限说明（审核与系统弹窗需要）：
   `NSPhotoLibraryUsageDescription`（选择商品照片）、
   `NSCameraUsageDescription`（拍摄商品照片）。
   Bundle ID 在 Xcode 工程里设为 `com.zhihe.app`。
3. `flutter pub get && flutter analyze && flutter build apk --release`
   / `flutter build ios --release --no-codesign`（未签名 IPA 由 CI 打包，
   用户自签）。

## 离线激活协议

- 机器码：`ZH-XXXX-XXXX-XXXX-XXXX` =
  `ZH-` + base32(sha256(设备标识 + 本地随机种子) 前 10 字节) 四字分组。
  随机种子存本地 settings，卸载重装会变（新机器码）。
- 激活码：`base64url(payloadJson) + '.' + base64url(ed25519签名)`，
  payload `{v:2, mid:机器码, exp:unix秒(0=永久), iat:签发时间, days:天数, jti:唯一编号}`（兼容旧 v1）。
- App 内只内置 Ed25519 公钥验签（`lib/services.dart` 的 `kPublicKeyHex`），
  私钥只在「冰淇淋授权管理」工具中。
- 到期锁定业务，但可导出备份与续期；每个激活码每台只能用一次
  （已用指纹存本机、不进备份、恢复不覆盖），重复使用拒绝且不增加
  有效期，续期必须用新码；
  记录最大见过时间，系统时间倒退超 1 天锁定并提示。

## 备份 .bql

zip 结构：`manifest.json`（version/created_at/counts/sha256）、
`data.json`（全表）、`images/`（商品图片）。
可选密码：整包 AES-256-CBC 加密，文件头 `ZHBE1 + salt16 + iv16`，
密钥 PBKDF2-HMAC-SHA256（10 万次）。
每天首次打开自动备份到应用目录 `backups/`，保留 7 份；
恢复前自动备份当前账本；备份不含授权信息，恢复不覆盖本机授权。
安卓与 iOS 备份互通。

## Excel 导出/导入

导出为真 .xlsx（数值单元格、金额 0.00 格式、表头冻结）：商品 / 客户 /
供应商 / 订单（含是否赠品列）/ 库存 / 财务 / 欠款 / 报表。
导入 xlsx（兼容旧 csv/txt）：商品 / 客户 / 供应商 / 订单 / 库存 / 财务，
表头与导出一致，校验 + 查重（订单/财务整单/整条指纹查重，库存按表盘点），
重复与坏行跳过不破坏账本。欠款/报表为汇总派生数据，只导出不导入。
开单可添加赠品行：0 元不计金额、仍扣库存、明细标记【赠品】。
新增客户可粘贴整段姓名/电话/地址自动拆分填入。

## 未验证项

本地环境无 Flutter，未做编译与真机测试；已做静态检查
（括号平衡、import 存在、符号引用人工核对）。首次 CI 编译后需核对：
依赖版本解析、image_picker/file_picker/share_plus 平台配置、
Ed25519 验签与授权工具签发端联调、备份跨端恢复。
