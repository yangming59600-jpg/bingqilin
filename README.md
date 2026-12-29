# 冰淇淋（BingQiLin）· 纯离线进销存

参考微商进销存 5.7.5 核心功能重新开发的纯离线进销存/财务记账 App：商品（多价格档位）、客户绑价、供应商进货、销售/退货订单、库存、财务、利润报表；无登录、无会员、无广告、无打印、无云同步、无服务器。一机一码离线激活，.bql 备份 iOS/安卓互通。

配套独立工具「冰淇淋授权管理」：离线生成激活码（7/15/30/60/90/180/365/自定义/永久/续期），私钥只存在于授权工具一侧，冰淇淋 App 内只内置公钥验签。

## 工程结构

仓库根目录即本目录（`bingqilin/`）：

```
bingqilin/
├── app/                    # 冰淇淋 App（Flutter，iOS+安卓）
│   ├── lib/                # Dart 源码
│   ├── android/ ios/       # 平台目录（工程手写；CI 缺失时自动补齐，见下）
│   └── pubspec.yaml
├── license-tool/           # 冰淇淋授权管理工具（Flutter，iOS+安卓）
│   ├── lib/
│   ├── android/ ios/
│   └── pubspec.yaml
├── .github/workflows/
│   └── build.yml           # GitHub Actions：未签名 IPA + APK
├── 需求书.md               # 最终开发需求要点
├── 功能对照清单.md         # 与原版 5.7.5 逐项对照（85 页）
├── 已删除功能清单.md
├── 数据库结构说明.md       # SQLite schema，金额整数分
├── 备份格式说明.md         # .bql 格式（zip / 可选 AES 加密）
├── 测试报告.md / 已知问题.md / 版本更新记录.md
└── keys/                   # 授权密钥（私钥切勿提交公开仓库/打包进冰淇淋 App）
```

> 安全：`keys/license_private.pem` 只能用于授权工具一侧，禁止打进冰淇淋 App、禁止提交到公开仓库；冰淇淋 App 只内置公钥。

## 本地运行

前置：Flutter stable（`flutter --version` 可用），iOS 需 macOS + Xcode，安卓需 Android SDK。

```bash
cd app            # 或 license-tool
flutter pub get
flutter run       # 连接真机/模拟器后运行；多设备时 flutter run -d <device-id>
```

本地打安装包：

```bash
flutter build apk --release                    # 安卓 APK: build/app/outputs/flutter-apk/app-release.apk
flutter build ios --release --no-codesign      # iOS 未签名 .app: build/ios/iphoneos/Runner.app（仅 macOS）
```

## GitHub Actions 打包（未签名 IPA / APK）

工作流 `.github/workflows/build.yml`，push 或手动 `workflow_dispatch` 触发，两个 App（冰淇淋、授权工具）并行构建：

| Job | 运行环境 | 产物（artifacts） |
|---|---|---|
| build-ios | macos-latest | `bingqilin-unsigned-ipa`（冰淇淋-unsigned.ipa）、`license-tool-unsigned-ipa`（冰淇淋授权管理-unsigned.ipa） |
| build-android | ubuntu-latest（JDK 17） | `bingqilin-apk`（冰淇淋.apk）、`license-tool-apk`（冰淇淋授权管理.apk） |

关键步骤（workflow 内已写稳健处理）：

1. `actions/checkout@v4` + `subosito/flutter-action@v2`（channel: stable，开启缓存）。
2. 平台目录补齐：若 `android/` 或 `ios/` 缺失，先备份 `lib/` 与 `pubspec.yaml`，执行 `flutter create --platforms=android,ios .` 生成平台目录，再恢复备份——**不覆盖业务代码与依赖声明**；平台目录齐全时跳过。
3. iOS：`flutter build ios --release --no-codesign` → 将 `build/ios/iphoneos/Runner.app` 放入 `Payload/` → `zip -r` 打成未签名 `.ipa`。
4. 安卓：`flutter build apk --release` → 复制为中文名 `.apk`。
5. `actions/upload-artifact@v4` 上传，产物缺失时 job 报错（不静默成功）。

下载：仓库 Actions 页 → 对应运行 → Artifacts。

### 安装说明

- **未签名 IPA 不能直接安装**，需用户用自己的证书/自签工具签名后安装（与此前约定一致：做未签名 IPA，用户自签）。
- APK 为 release 构建；若工程未配置正式签名密钥，CI 产物使用 Flutter 默认 debug 签名，可直接安装测试，正式分发前应配置自己的 keystore 并妥善保管。

## 文档索引

- 需求与对照：`需求书.md`、`功能对照清单.md`、`已删除功能清单.md`
- 数据与备份：`数据库结构说明.md`、`备份格式说明.md`
- 质量与版本：`测试报告.md`、`已知问题.md`、`版本更新记录.md`（含未真机测试、CI 待验证的如实标注）
