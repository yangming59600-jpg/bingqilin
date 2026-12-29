import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'common.dart';
import 'generate_page.dart';
import 'history_page.dart';
import 'models.dart';
import 'settings_page.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  applyUiTheme(await LicenseStore.instance.readSetting('ui_theme'));
  // 首帧前就把状态栏设成主题色，避免打开瞬间白条。
  SystemChrome.setSystemUIOverlayStyle(uiSystemOverlayStyle);
  runApp(const ZhiheLicenseApp());
}

/// 知禾授权管理：仅授权方本人使用的离线激活码生成工具。
/// 纯离线，无账号、无服务器；私钥由使用者导入，只存本机沙盒。
class ZhiheLicenseApp extends StatelessWidget {
  const ZhiheLicenseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: uiThemeId,
      builder: (context, _, __) {
        final colorScheme = ColorScheme.fromSeed(
          seedColor: kZhiheOrange,
          primary: kZhiheOrange,
        );
        return MaterialApp(
      title: '知禾授权管理',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: uiPalette.pageBg,
        appBarTheme: AppBarTheme(
          // 与知禾一致：所有主题顶栏主题色底+白字，只换颜色不换形态。
          // 状态栏同色铺满（安卓靠 statusBarColor，iOS 靠顶栏背景延伸）。
          systemOverlayStyle: uiSystemOverlayStyle,
          backgroundColor: uiPalette.appBarBg,
          foregroundColor: uiPalette.appBarFg,
          elevation: 0,
          centerTitle: true,
          surfaceTintColor: uiPalette.appBarBg,
          titleTextStyle: const TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
          iconTheme: const IconThemeData(color: Colors.white),
          actionsIconTheme: const IconThemeData(color: Colors.white),
        ),
        navigationBarTheme: NavigationBarThemeData(
          indicatorColor: kZhiheOrangeLight,
          // 未选中固定深灰 #333（与知禾底栏一致），不随主题变。
          iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? kZhiheOrangeDark
                  : const Color(0xFF333333))),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return TextStyle(
                color: kZhiheOrangeDark,
                fontWeight: FontWeight.bold,
              );
            }
            return const TextStyle(color: Color(0xFF333333));
          }),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: kZhiheOrange,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: kZhiheOrangeDark,
            side: BorderSide(color: kZhiheOrange),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: kZhiheOrange, width: 1.5),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: uiPalette.divider),
          ),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: uiPalette.divider),
          ),
        ),
        chipTheme: ChipThemeData(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4)),
          selectedColor: kZhiheOrangeLight,
          labelStyle: const TextStyle(color: Colors.black87),
          side: BorderSide(color: kZhiheOrange),
        ),
      ),
      // 全局状态栏跟随主题，换主题整树重建即时生效，不留白色缺块。
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: uiSystemOverlayStyle,
        child: child ?? const SizedBox(),
      ),
      // 非 const：主题切换时整树重建，三页全跟随
      home: HomeShell(),
        );
      },
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  RenewPrefill? _prefill;
  int _prefillToken = 0;

  void _goSettings() => setState(() => _tab = 2);

  void _startRenew(RenewPrefill prefill) {
    setState(() {
      _prefill = prefill;
      _prefillToken++;
      _tab = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['生成激活码', '授权记录', '设置'];
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text('知禾授权管理 · ${titles[_tab]}',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700)),
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          GeneratePage(
            key: ValueKey('generate-$_prefillToken'),
            prefill: _prefill,
            onGoSettings: _goSettings,
          ),
          HistoryPage(onRenew: _startRenew),
          SettingsPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.vpn_key_outlined),
            selectedIcon: Icon(Icons.vpn_key),
            label: '生成',
          ),
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: '记录',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '设置',
          ),
        ],
      ),
    );
  }
}
