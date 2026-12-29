import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 界面风格（UI主题）：用户可在「我的/设置 → 界面风格」里自己切换，
/// 切换即时生效并保存本机。默认原版橙。
/// 多主题只换颜色、不换形态：所有主题顶栏均为主题色底+白字（与原版橙
/// 顶栏同一形态），统计头等渐变也压成主题纯色，不再白底深字/渐变变色。
class UiPalette {
  final String id, name, desc;
  final Color primary, dark, pale, greyBand, divider, pageBg, ink, subInk;
  final Color appBarBg, appBarFg;
  final List<Color> gradient;
  const UiPalette(this.id, this.name, this.desc, this.primary, this.dark,
      this.pale, this.greyBand, this.divider, this.pageBg, this.ink,
      this.subInk, this.appBarBg, this.appBarFg, this.gradient);
}

const uiPalettes = <UiPalette>[
  UiPalette('orange', '原版橙', '和原版一样的橙色（默认）',
      Color(0xFFF57C00), Color(0xFFE65100), Color(0xFFFFE8D6),
      Color(0xFFF5F5F5), Color(0xFFE8E8E8), Color(0xFFF7F7F7),
      Color(0xFF222222), Color(0xFF888888), Color(0xFFF57C00), Colors.white,
      [Color(0xFFF57C00), Color(0xFFF57C00), Color(0xFFF57C00)]),
  UiPalette('green', '清爽深绿', '深绿顶栏，清爽干净',
      Color(0xFF0B6B4F), Color(0xFF084F3B), Color(0xFFDFF2E8),
      Color(0xFFEEF3F0), Color(0xFFE1EBE4), Color(0xFFF7FAF8),
      Color(0xFF17211C), Color(0xFF6B7A70), Color(0xFF0B6B4F), Colors.white,
      [Color(0xFF0B6B4F), Color(0xFF0B6B4F), Color(0xFF0B6B4F)]),
  UiPalette('caramel', '暖米焦糖', '暖米色底，焦糖棕点缀',
      Color(0xFFA9713F), Color(0xFF8A5527), Color(0xFFF3E4D3),
      Color(0xFFF6EFE6), Color(0xFFEBDFD0), Color(0xFFFBF7F1),
      Color(0xFF2E2118), Color(0xFF8A7A6A), Color(0xFFA9713F), Colors.white,
      [Color(0xFFA9713F), Color(0xFFA9713F), Color(0xFFA9713F)]),
  UiPalette('blue', '清爽蓝', '蓝色顶栏，利落清爽',
      Color(0xFF1976D2), Color(0xFF0D47A1), Color(0xFFDCEEFF),
      Color(0xFFEEF4FA), Color(0xFFDCE7F2), Color(0xFFF7FAFD),
      Color(0xFF16232E), Color(0xFF6A7D8C), Color(0xFF1976D2), Colors.white,
      [Color(0xFF1976D2), Color(0xFF1976D2), Color(0xFF1976D2)]),
  UiPalette('mono', '简约黑白', '黑白灰，简约耐看',
      Color(0xFF222222), Color(0xFF000000), Color(0xFFECECEC),
      Color(0xFFF2F2F2), Color(0xFFE0E0E0), Color(0xFFF7F7F7),
      Color(0xFF1A1A1A), Color(0xFF777777), Color(0xFF222222), Colors.white,
      [Color(0xFF222222), Color(0xFF222222), Color(0xFF222222)]),
  UiPalette('pinkpurple', '柔和粉紫', '柔和粉紫，温柔好看',
      Color(0xFF9B5DE5), Color(0xFF7B3FC4), Color(0xFFF1E4FB),
      Color(0xFFF7F0FA), Color(0xFFEBDDF2), Color(0xFFFCF8FE),
      Color(0xFF2A1E33), Color(0xFF8A7A96), Color(0xFF9B5DE5), Colors.white,
      [Color(0xFF9B5DE5), Color(0xFF9B5DE5), Color(0xFF9B5DE5)]),
];

/// 当前主题 id，切换时通知全 App 重建，即时生效。
final ValueNotifier<String> uiThemeId = ValueNotifier<String>('orange');

UiPalette get uiPalette => uiPalettes.firstWhere((p) => p.id == uiThemeId.value,
    orElse: () => uiPalettes.first);

/// 状态栏样式：颜色跟随当前界面风格铺满，图标/文字白色。
/// 所有页面共用（顶栏页走 AppBarTheme，无顶栏页走全局 AnnotatedRegion），
/// 换主题即时跟随，不留白色缺块。
SystemUiOverlayStyle get uiSystemOverlayStyle => SystemUiOverlayStyle(
      statusBarColor: uiPalette.appBarBg,
      statusBarIconBrightness: Brightness.light,
      // iOS：dark 表示状态栏内容为浅色（白字），与主题色底配套。
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
    );

void applyUiTheme(String? id) {
  // 未设置或存了无效值一律默认原版橙。
  uiThemeId.value =
      uiPalettes.any((p) => p.id == id) ? id! : uiPalettes.first.id;
}

/// 界面风格选择页：点一套立即切换并保存（onSelect 负责落库）。
class UiThemePage extends StatelessWidget {
  final Future<void> Function(String id) onSelect;
  const UiThemePage({super.key, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    // 整页（含底色/分隔线）随主题重建，点选后本页立即换色，不留旧色。
    return ValueListenableBuilder<String>(
      valueListenable: uiThemeId,
      builder: (context, current, _) {
        final pal = uiPalette;
        return Scaffold(
          backgroundColor: pal.pageBg,
          // 顶栏走全局 appBarTheme，点选主题时本页顶栏也即时变色
          appBar: AppBar(
            centerTitle: true,
            elevation: 0,
            title: const Text('界面风格'),
          ),
          body: ListView(
            children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Text('选一套你喜欢的，点一下马上换，关掉软件再打开也记着。只换颜色，页面样子不变。',
                  style: TextStyle(color: Color(0xFF888888), fontSize: 13)),
            ),
            Container(
              color: Colors.white,
              child: Column(children: [
                for (var i = 0; i < uiPalettes.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 16, color: pal.divider),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    leading: Row(mainAxisSize: MainAxisSize.min, children: [
                      _dot(uiPalettes[i].primary),
                      const SizedBox(width: 4),
                      _dot(uiPalettes[i].pale),
                      const SizedBox(width: 4),
                      _dot(uiPalettes[i].dark),
                    ]),
                    title: Text(uiPalettes[i].name,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    subtitle: Text(uiPalettes[i].desc),
                    trailing: uiPalettes[i].id == current
                        ? Icon(Icons.check, color: uiPalettes[i].primary)
                        : const Icon(Icons.chevron_right,
                            color: Colors.black38),
                    onTap: () async {
                      applyUiTheme(uiPalettes[i].id);
                      await onSelect(uiPalettes[i].id);
                    },
                  ),
                ],
              ]),
            ),
            ],
          ),
        );
      },
    );
  }

  Widget _dot(Color c) => Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFE0E0E0))),
      );
}
