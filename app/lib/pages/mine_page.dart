import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../db.dart';
import '../models.dart';
import '../services.dart';
import '../theme.dart';
import 'common.dart';
import 'partners_page.dart';
import 'products_page.dart';
import 'settings_page.dart';
import 'stats_page.dart';

/// 我的（原版式简洁列表行：灰分隔带分组 + 白底整行 + 细分隔线，
/// 不用大圆角卡片）。按原版 index→setup/productSet/tool/dataOutput
/// 层级重排（见子菜单检查清单）：头像/名称→界面风格（首项，6 套只换
/// 颜色）→店铺信息→商品设置/工具箱/数据导出与备份/设置（二级页）
/// →授权状态→关于冰淇淋。不再把价格档位/类别/客户/库存等平铺重复。
/// 头像与名称可改（用户授权新增）；原版「我的」无截图，分组顺序为
/// 按原版层级近似，不宣称与原版逐项一致。
class MinePage extends StatefulWidget {
  const MinePage({super.key});
  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> {
  String _shopName = '';
  String _shopPhone = '';
  String _avatar = '';
  ActivationStatus? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shop = await DB.setting('shop_name') ?? '';
    final phone = await DB.setting('shop_phone') ?? '';
    final avatar = await DB.setting('shop_avatar') ?? '';
    final status = await Activation.status();
    if (!mounted) return;
    setState(() {
      _shopName = shop;
      _shopPhone = phone;
      _avatar = avatar;
      _status = status;
    });
  }

  /// 原版式列表行：小图标 + 标题（+右侧值）+ 箭头，不带副标题堆叠。
  Widget _entry(IconData icon, String title,
      {String? value, VoidCallback? onTap}) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(icon, color: kOrange, size: 24),
      title: Text(title, style: const TextStyle(fontSize: 16)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (value != null && value.isNotEmpty)
          Text(value, style: TextStyle(color: kTextGrey, fontSize: 14)),
        const Icon(Icons.chevron_right, color: Colors.black38),
      ]),
      onTap: onTap,
    );
  }

  /// 原版式分组：灰分隔带作组头 + 白底整宽列表，行间细分隔线，无卡片圆角。
  Widget _group(String title, List<Widget> children) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(Divider(height: 1, indent: 56, color: kDivider));
      rows.add(children[i]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      greyBand(title),
      Container(color: Colors.white, child: Column(children: rows)),
    ]);
  }

  /// 修改头像：相册 / 拍照 / 移除，存本机图片，设置存 shop_avatar。
  Future<void> _editAvatar() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
              title: Text('修改头像',
                  style: TextStyle(fontWeight: FontWeight.w600))),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册选择'),
            onTap: () => Navigator.pop(c, 'gallery'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍照'),
            onTap: () => Navigator.pop(c, 'camera'),
          ),
          if (_avatar.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('移除头像', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(c, 'remove'),
            ),
        ]),
      ),
    );
    if (action == null) return;
    if (action == 'remove') {
      await DB.setSetting('shop_avatar', '');
      _load();
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: action == 'camera' ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 512,
        maxHeight: 512,
      );
      if (picked == null) return;
      final name = await Files.saveImage(picked.path);
      await DB.setSetting('shop_avatar', name);
      _load();
    } catch (_) {
      if (mounted) toast(context, '无法打开相机或相册，请检查系统权限后重试');
    }
  }

  /// 修改名称（与店铺名称同一设置）。
  Future<void> _editName() async {
    final name = await inputDialog(context, '修改名称',
        hint: '请输入名称', initial: _shopName);
    if (name == null) return;
    await DB.setSetting('shop_name', name.trim());
    _load();
  }

  Future<void> _editShop() async {
    final nameCtrl = TextEditingController(text: _shopName);
    final phoneCtrl =
        TextEditingController(text: await DB.setting('shop_phone') ?? '');
    final addrCtrl =
        TextEditingController(text: await DB.setting('shop_address') ?? '');
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('店铺信息'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: '店铺名称')),
          TextField(
              controller: phoneCtrl,
              decoration: const InputDecoration(labelText: '联系电话')),
          TextField(
              controller: addrCtrl,
              decoration: const InputDecoration(labelText: '地址')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text('保存', style: TextStyle(color: kOrangeDark))),
        ],
      ),
    );
    if (ok == true) {
      await DB.setSetting('shop_name', nameCtrl.text.trim());
      await DB.setSetting('shop_phone', phoneCtrl.text.trim());
      await DB.setSetting('shop_address', addrCtrl.text.trim());
      _load();
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
    addrCtrl.dispose();
  }

  // ---------- 备份 / 恢复 ----------
  Future<void> _backup([BuildContext? ctx]) async {
    final context = ctx ?? this.context;
    final pwd = await inputDialog(context, '备份密码（可选）',
        hint: '留空为不加密备份', obscure: true);
    if (pwd == null) return;
    final f = await Backup.exportToFile(
        password: pwd.isEmpty ? null : pwd);
    await Files.shareFile(f.path, text: '冰淇淋备份文件');
  }

  Future<void> _restore([BuildContext? ctx]) async {
    final context = ctx ?? this.context;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: '选择冰淇淋备份文件',
      type: FileType.custom,
      allowedExtensions: ['bql', 'zhb'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    String? password;
    if (Backup.isEncrypted(bytes)) {
      if (!mounted) return;
      password = await inputDialog(context, '备份密码',
          hint: '该备份已加密，请输入密码', obscure: true);
      if (password == null) return;
    }
    BackupInfo info;
    try {
      info = Backup.parse(bytes, password: password);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
      return;
    }
    final counts = (info.manifest['counts'] as Map?) ?? {};
    if (!mounted) return;
    final ok = await confirm(
      context,
      '恢复备份',
      '备份时间：${info.manifest['created_at']}\n'
      '商品 ${counts['products'] ?? 0} 个，客户/供应商 ${counts['partners'] ?? 0} 个，'
      '订单 ${counts['orders'] ?? 0} 单，图片 ${info.images.length} 张。\n\n'
      '恢复将覆盖当前账本（恢复前会自动备份当前账本，授权不受影响）。确定恢复吗？',
    );
    if (!ok) return;
    await Backup.restore(info);
    if (!mounted) return;
    toast(context, '恢复完成');
    _load();
  }

  // ---------- 导出 / 导入 ----------
  Future<void> _exportMenu([BuildContext? ctx]) async {
    final context = ctx ?? this.context;
    final now = DateTime.now();
    final options = <(String, Future<File> Function())>[
      ('商品', Exporter.products),
      ('客户', () => Exporter.partners('customer')),
      ('供应商', () => Exporter.partners('supplier')),
      ('订单', Exporter.orders),
      ('库存', Exporter.stock),
      ('财务', Exporter.finance),
      ('欠款', Exporter.debts),
      ('本月报表', () => Exporter.report(
          startOfDay(DateTime(now.year, now.month, 1)), endOfDay(now))),
      ('年度报表', () => Exporter.report(
          startOfDay(DateTime(now.year, 1, 1)), endOfDay(now))),
    ];
    final idx = await showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('导出表格（Excel xlsx 文件）',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (var i = 0; i < options.length; i++)
              ListTile(
                title: Text('导出${options[i].$1}'),
                onTap: () => Navigator.pop(c, i),
              ),
          ],
        ),
      ),
    );
    if (idx == null) return;
    final f = await options[idx].$2();
    await Files.shareFile(f.path, text: '冰淇淋导出-${options[idx].$1}');
  }

  Future<void> _importMenu([BuildContext? ctx]) async {
    final context = ctx ?? this.context;
    final kind = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('导入表格（Excel xlsx，表头需与导出格式一致，重复自动跳过）',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('欠款/报表为汇总数据，只导出不导入'),
            ),
            for (final (label, value) in [
              ('导入商品', 'products'),
              ('导入客户', 'customers'),
              ('导入供应商', 'suppliers'),
              ('导入订单', 'orders'),
              ('导入库存', 'stock'),
              ('导入财务', 'finance'),
            ])
              ListTile(
                  title: Text(label),
                  onTap: () => Navigator.pop(c, value)),
          ],
        ),
      ),
    );
    if (kind == null) return;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: '选择要导入的表格文件',
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'txt'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final rows = Importer.parseBytes(await File(path).readAsBytes());
      final String result;
      if (kind == 'products') {
        result = await Importer.products(rows);
      } else if (kind == 'customers') {
        result = await Importer.customers(rows);
      } else if (kind == 'suppliers') {
        result = await Importer.suppliers(rows);
      } else if (kind == 'orders') {
        result = await Importer.orders(rows);
      } else if (kind == 'stock') {
        result = await Importer.stock(rows);
      } else {
        result = await Importer.finance(rows);
      }
      if (mounted) toast(context, result);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  // ---------- 激活 ----------
  Future<void> _activationDetail() async {
    final s = _status ?? await Activation.status();
    if (!mounted) return;
    final String expText;
    if (!s.activated) {
      expText = '未激活';
    } else if (s.exp == 0) {
      expText = '永久授权';
    } else {
      expText =
          '到期日 ${fmtDate(s.exp * 1000)}，剩余 ${s.remainingDays} 天';
    }
    final codeCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('授权状态'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('状态：${s.activated ? (s.expired ? '已到期' : '已激活') : '未激活'}'),
            if (s.iat > 0) Text('激活日：${fmtDate(s.iat * 1000)}'),
            Text(expText),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text('机器码：${s.machineCode}')),
              IconButton(
                icon: Icon(Icons.copy, size: 18, color: kOrangeDark),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: s.machineCode));
                  if (mounted) toast(context, '机器码已复制');
                },
              ),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: codeCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                  hintText: '输入新激活码续期', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
          TextButton(
            onPressed: () async {
              if (codeCtrl.text.trim().isEmpty) return;
              final err = await Activation.activate(codeCtrl.text);
              if (!mounted) return;
              toast(context, err ?? '续期成功');
              if (err == null) {
                Navigator.pop(c);
                _load();
              }
            },
            child: Text('续期激活', style: TextStyle(color: kOrangeDark)),
          ),
        ],
      ),
    );
    codeCtrl.dispose();
  }

  String get _activationSubtitle {
    final s = _status;
    if (s == null) return '';
    if (!s.activated) return '未激活';
    if (s.expired) return '已到期，点此续期';
    if (s.exp == 0) return '永久授权';
    return '剩余 ${s.remainingDays} 天，到期 ${fmtDate(s.exp * 1000)}';
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('我的'),
      body: ListView(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(children: [
            InkWell(
              onTap: _editAvatar,
              borderRadius: BorderRadius.circular(32),
              child: Stack(children: [
                if (_avatar.isEmpty)
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: kPaleOrange,
                    child:
                        Icon(Icons.eco_outlined, color: kOrangeDark, size: 32),
                  )
                else
                  ClipOval(
                    child: SizedBox(
                        width: 60,
                        height: 60,
                        child: ThumbImage(_avatar, size: 60)),
                  ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                        color: kOrange, shape: BoxShape.circle),
                    child: const Icon(Icons.camera_alt,
                        color: Colors.white, size: 12),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: InkWell(
                onTap: _editName,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(_shopName.isEmpty ? '冰淇淋' : _shopName,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: kInk,
                                fontSize: 18,
                                fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.edit_outlined,
                          color: kOrangeDark, size: 17),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                        _shopPhone.isEmpty
                            ? '点头像换头像，点名称改名称'
                            : _shopPhone,
                        style:
                            TextStyle(color: kTextGrey, fontSize: 13)),
                  ],
                ),
              ),
            ),
          ]),
        ),
        _group('界面', [
          _entry(Icons.palette_outlined, '界面风格',
              value: uiPalette.name,
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => UiThemePage(
                            onSelect: (id) =>
                                DB.setSetting('ui_theme', id))));
                if (mounted) setState(() {});
              }),
        ]),
        _group('店铺', [
          _entry(Icons.storefront_outlined, '店铺信息',
              value: _shopName, onTap: _editShop),
        ]),
        _group('功能', [
          _entry(Icons.shopping_bag_outlined, '商品设置',
              value: '显示/预警/价格/类别/仓库',
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            const DisplaySettingsPage(module: 'products')));
                _load();
              }),
          _entry(Icons.build_outlined, '工具箱',
              value: '客户/供应商/库存/财务',
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const _ToolboxPage()))),
          _entry(Icons.backup_outlined, '数据导出与备份',
              value: '备份/恢复/表格',
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => _DataPage(
                            onBackup: _backup,
                            onRestore: _restore,
                            onExport: _exportMenu,
                            onImport: _importMenu,
                          )))),
          _entry(Icons.settings_outlined, '设置',
              value: '界面/订单/商品/客户',
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const DisplaySettingsPage()));
                _load();
              }),
        ]),
        _group('授权', [
          _entry(Icons.verified_outlined, '授权状态',
              value: _activationSubtitle, onTap: _activationDetail),
          _entry(Icons.info_outline, '关于冰淇淋',
              value: '版本 1.0.0',
              // 自绘中文关于弹窗：系统关于弹窗会带英文许可证页，不用。
              onTap: () => showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('冰淇淋'),
                      content: const Text('版本 1.0.0\n\n'
                          '冰淇淋：商品多价格档位、客户绑价、'
                          '供应商进货、销售订单、库存、财务与利润报表，数据只保存在本机，'
                          '备份文件可在安卓与苹果之间互通恢复。'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: Text('关闭',
                              style: TextStyle(color: kOrangeDark)),
                        ),
                      ],
                    ),
                  )),
        ]),
        const SizedBox(height: 24),
      ]),
    );
  }
}


/// 我的二级页通用行（与我的页同一原版式列表行）。
Widget _subEntry(BuildContext context, IconData icon, String title,
    {String? value, Future<void> Function(BuildContext)? onTap}) {
  return ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    leading: Icon(icon, color: kOrange, size: 24),
    title: Text(title, style: const TextStyle(fontSize: 16)),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      if (value != null && value.isNotEmpty)
        Text(value, style: TextStyle(color: kTextGrey, fontSize: 14)),
      const Icon(Icons.chevron_right, color: Colors.black38),
    ]),
    onTap: onTap == null ? null : () => onTap(context),
  );
}

Widget _subGroup(String title, List<Widget> children) {
  final rows = <Widget>[];
  for (var i = 0; i < children.length; i++) {
    if (i > 0) rows.add(Divider(height: 1, indent: 56, color: kDivider));
    rows.add(children[i]);
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    greyBand(title),
    Container(color: Colors.white, child: Column(children: rows)),
  ]);
}

Future<void> _push(BuildContext context, Widget page) async {
  await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
}

/// 工具箱（原版 tool 层级）：往来单位与分类在前，库存与财务在后。
class _ToolboxPage extends StatelessWidget {
  const _ToolboxPage();

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('工具箱'),
      body: ListView(children: [
        _subGroup('往来', [
          _subEntry(context, Icons.people_outline, '客户管理',
              onTap: (c) => _push(c, const PartnersPage(kind: 'customer'))),
          _subEntry(context, Icons.local_shipping_outlined, '供应商',
              onTap: (c) => _push(c, const PartnersPage(kind: 'supplier'))),
          _subEntry(context, Icons.group_outlined, '客户分类管理',
              onTap: (c) => _push(
                  c,
                  const CategoryManagePage(
                      kind: 'customer', title: '客户分类管理'))),
          _subEntry(context, Icons.local_shipping_outlined, '供应商分类管理',
              onTap: (c) => _push(
                  c,
                  const CategoryManagePage(
                      kind: 'supplier', title: '供应商分类管理'))),
        ]),
        _subGroup('库存与财务', [
          _subEntry(context, Icons.inventory_2_outlined, '库存管理',
              onTap: (c) => _push(c, const InventoryPage())),
          _subEntry(context, Icons.history, '库存变动记录',
              onTap: (c) => _push(c, const StockLogsPage())),
          _subEntry(context, Icons.account_balance_wallet_outlined, '财务收支',
              onTap: (c) => _push(c, const FinancePage())),
        ]),
        const SizedBox(height: 24),
      ]),
    );
  }
}

/// 数据导出与备份（原版 dataOutput 层级）：备份恢复在前，表格导入导出在后。
class _DataPage extends StatelessWidget {
  final Future<void> Function(BuildContext) onBackup;
  final Future<void> Function(BuildContext) onRestore;
  final Future<void> Function(BuildContext) onExport;
  final Future<void> Function(BuildContext) onImport;
  const _DataPage({
    required this.onBackup,
    required this.onRestore,
    required this.onExport,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('数据导出与备份'),
      body: ListView(children: [
        _subGroup('备份', [
          _subEntry(context, Icons.backup_outlined, '备份导出',
              value: '含图片，可加密', onTap: onBackup),
          _subEntry(context, Icons.restore_outlined, '恢复备份',
              value: '覆盖恢复', onTap: onRestore),
        ]),
        _subGroup('表格', [
          _subEntry(context, Icons.file_download_outlined, '导出表格',
              value: 'Excel xlsx', onTap: onExport),
          _subEntry(context, Icons.file_upload_outlined, '导入表格',
              value: '商品/客户/供应商/订单/库存/财务', onTap: onImport),
        ]),
        const SizedBox(height: 24),
      ]),
    );
  }
}
