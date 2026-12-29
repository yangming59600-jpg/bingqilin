import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'db.dart';
import 'services.dart';
import 'theme.dart';
import 'pages/activation_page.dart';
import 'pages/common.dart';
import 'pages/mine_page.dart';
import 'pages/orders_page.dart';
import 'pages/partners_page.dart';
import 'pages/products_page.dart';
import 'pages/stats_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 禁缩放/固定方向：竖屏
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await DB.db; // 预热数据库
  applyUiTheme(await DB.setting('ui_theme')); // 界面风格（默认原版橙）
  // 首帧前就把状态栏设成主题色，避免打开瞬间白条。
  SystemChrome.setSystemUIOverlayStyle(uiSystemOverlayStyle);
  runApp(const BingQiLinApp());
}

class BingQiLinApp extends StatelessWidget {
  const BingQiLinApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: uiThemeId,
      builder: (context, _, __) => MaterialApp(
      title: '冰淇淋',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: false,
        primaryColor: kOrange,
        // 主色必须精确等于当前界面风格色：只给 seed 时派生主色会偏色，
        // 日期选择/开关/勾选等系统控件就会与顶栏对不上。
        colorScheme: ColorScheme.fromSeed(
          seedColor: kOrange,
          primary: kOrange,
          onPrimary: Colors.white,
          secondary: kOrangeDark,
          onSecondary: Colors.white,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: kPageBg,
        listTileTheme: ListTileThemeData(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          titleTextStyle: TextStyle(fontSize: 16, color: kInk),
          subtitleTextStyle: TextStyle(fontSize: 13, color: kTextGrey),
        ),
        // 系统控件全跟随界面风格，不留默认蓝/橙残留。
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? kOrange : null),
          trackColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? kPaleOrange : null),
        ),
        checkboxTheme: CheckboxThemeData(
          fillColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? kOrange : null),
        ),
        radioTheme: RadioThemeData(
          fillColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? kOrange : null),
        ),
        progressIndicatorTheme: ProgressIndicatorThemeData(color: kOrange),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: kOrangeDark,
          selectionColor: kPaleOrange,
          selectionHandleColor: kOrange,
        ),
        inputDecorationTheme: InputDecorationTheme(
          focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: kOrange, width: 1.5)),
          labelStyle: TextStyle(color: kSubInk),
          floatingLabelStyle: TextStyle(color: kOrangeDark),
        ),
        dividerTheme: DividerThemeData(color: kDivider, thickness: 0.7),
        appBarTheme: AppBarTheme(
          // 所有主题顶栏同一形态：主题色底 + 白字，只换颜色。
          // 状态栏同色铺满（安卓靠 statusBarColor，iOS 靠顶栏背景延伸）。
          systemOverlayStyle: uiSystemOverlayStyle,
          backgroundColor: uiPalette.appBarBg,
          foregroundColor: uiPalette.appBarFg,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: const TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
          iconTheme: const IconThemeData(color: Colors.white),
          actionsIconTheme: const IconThemeData(color: Colors.white),
        ),
        // 全局扁平小圆角（原版式）：按钮/卡片/标签都不用胶囊大圆角。
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: kDivider),
          ),
        ),
        chipTheme: ChipThemeData(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4)),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: kOrangeDark,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: kOrange,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: kOrange,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: kOrangeDark,
            side: BorderSide(color: kOrange),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
        ),
      ),
      // 禁用系统字体缩放，保证双端界面一致
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        // 全局状态栏跟随主题：无顶栏的页面（统计自绘头、加载页、弹窗下）
        // 状态栏也铺主题色+白字，换主题整树重建即时生效。
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: uiSystemOverlayStyle,
          child: MediaQuery(
            data: mq.copyWith(textScaler: const TextScaler.linear(1.0)),
            child: child ?? const SizedBox(),
          ),
        );
      },
      // 非 const：主题切换时整树重建，五栏页顶栏/三格/按钮/图标全跟随
      home: _Gate(),
      ),
    );
  }
}

/// 启动门：查激活状态 + 每天首次自动备份；未激活/到期/时间异常进激活页。
class _Gate extends StatefulWidget {
  const _Gate();
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  ActivationStatus? _status;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final status = await Activation.status();
    // 每天首次打开自动备份（不阻塞）
    Backup.autoBackupIfNeeded();
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null) {
      // 加载页无顶栏：顶部补一条主题色铺满状态栏（iOS 靠背景色延伸）。
      return Scaffold(
        body: Column(children: [
          Container(
              height: MediaQuery.of(context).padding.top,
              color: uiPalette.appBarBg),
          Expanded(
              child:
                  Center(child: CircularProgressIndicator(color: kOrange))),
        ]),
      );
    }
    if (!s.usable) {
      return ActivationPage(status: s, onActivated: _check);
    }
    return _Shell();
  }
}

/// 底部五栏：订单 / 商品 / 客户 / 统计 / 我的
class _Shell extends StatefulWidget {
  const _Shell();
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _index = 0;
  // 非 const 且每次 build 新建：const 页会被 Flutter 短路不重建，
  // 导致换主题只变「我的」页、商品等页顶栏三格仍旧色（用户截图）。
  // 新建 widget 实例只触发 build，State（滚动/筛选）保留。
  List<Widget> get _pages => [
        OrdersPage(),
        ProductsPage(),
        PartnersPage(kind: 'customer'),
        StatsPage(),
        MinePage(),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: kDivider)),
        ),
        child: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        backgroundColor: Colors.white,
        elevation: 0,
        currentIndex: _index,
        selectedItemColor: kOrange,
        unselectedItemColor: const Color(0xFF333333), // 原版固定深灰，不随主题变
        selectedFontSize: 11,
        unselectedFontSize: 11,
        iconSize: 24,
        onTap: (i) => setState(() => _index = i),
        items: const [
          BottomNavigationBarItem(
              icon: Icon(Icons.description_outlined), label: '订单'),
          BottomNavigationBarItem(
              icon: Icon(Icons.shopping_cart_outlined), label: '商品'),
          BottomNavigationBarItem(
              icon: Icon(Icons.diamond_outlined), label: '客户'),
          BottomNavigationBarItem(
              icon: Icon(Icons.bar_chart), label: '统计'),
          BottomNavigationBarItem(
              icon: Icon(Icons.person_outline), label: '我的'),
        ],
        ),
      ),
    );
  }
}
