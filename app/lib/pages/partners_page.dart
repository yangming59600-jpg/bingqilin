import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import '../services.dart';
import '../theme.dart';
import 'common.dart';
import 'orders_page.dart';
import 'products_page.dart';
import 'settings_page.dart';

/// 客户 / 供应商列表（原版布局，kind: customer / supplier）
/// 左上「更多」、客户(数量)、右上齿轮设置与新建；总客户/欠货客户/欠款客户三格；
/// 搜索+筛选；销售额/欠款/日期排序；卡片欠款绿、欠货黄、销量灰标签。
class PartnersPage extends StatefulWidget {
  final String kind;
  const PartnersPage({super.key, required this.kind});
  @override
  State<PartnersPage> createState() => _PartnersPageState();
}

class _PartnersPageState extends State<PartnersPage> {
  List<Map<String, Object?>> _all = [];
  List<Map<String, Object?>> _items = [];
  Map<int, int> _debts = {};
  Map<int, ({double owedQty, int amountCents})> _agg = {};
  List<String> _cats = [];
  String _keyword = '';
  String _cat = '';
  int _statTab = 0; // 0总 1欠货 2欠款
  String _sortKey = 'date'; // sales/debt/date
  bool _sortAsc = false;
  bool _showTags = true;
  bool _sortInited = false; // 默认排序只在首次加载时套用（partner_default_sort）

  bool get _isCust => widget.kind == 'customer';
  String get _title => _isCust ? '客户' : '供应商';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _showTags = (await DB.setting('show_partner_tags') ?? '1') == '1';
    if (!_sortInited) {
      _sortInited = true;
      final defSort = await DB.setting('partner_default_sort') ?? 'date';
      if (['sales', 'debt', 'date'].contains(defSort)) _sortKey = defSort;
    }
    final items = await DB.partners(widget.kind);
    final debts = <int, int>{};
    for (final it in items) {
      debts[asInt(it['id'])] =
          await DB.partnerDebt(asInt(it['id']), widget.kind);
    }
    final agg = await DB.partnerAggregates(widget.kind);
    final catRows =
        await DB.q('categories', where: 'kind=?', whereArgs: [widget.kind]);
    if (!mounted) return;
    setState(() {
      _all = items;
      _debts = debts;
      _agg = agg;
      _cats = catRows.map((e) => asStr(e['name'])).toList();
      _applyFilter();
    });
  }

  double _owed(Map<String, Object?> it) =>
      _agg[asInt(it['id'])]?.owedQty ?? 0;
  int _amount(Map<String, Object?> it) =>
      _agg[asInt(it['id'])]?.amountCents ?? 0;
  int _debt(Map<String, Object?> it) => _debts[asInt(it['id'])] ?? 0;

  void _applyFilter() {
    var items = _all.where((it) {
      if (_cat.isNotEmpty && asStr(it['category']) != _cat) return false;
      if (_keyword.isNotEmpty &&
          !'${asStr(it['name'])} ${asStr(it['phone'])}'
              .contains(_keyword)) {
        return false;
      }
      if (_statTab == 1 && _owed(it) <= 0) return false;
      if (_statTab == 2 && _debt(it) <= 0) return false;
      return true;
    }).toList();
    items.sort((a, b) {
      num va, vb;
      switch (_sortKey) {
        case 'sales':
          va = _amount(a);
          vb = _amount(b);
          break;
        case 'debt':
          va = _debt(a);
          vb = _debt(b);
          break;
        default:
          va = asInt(a['created_at']) != 0
              ? asInt(a['created_at'])
              : asInt(a['id']);
          vb = asInt(b['created_at']) != 0
              ? asInt(b['created_at'])
              : asInt(b['id']);
      }
      final c = va.compareTo(vb);
      return _sortAsc ? c : -c;
    });
    _items = items;
  }

  int get _owedCount => _all.where((it) => _owed(it) > 0).length;
  int get _debtCount => _all.where((it) => _debt(it) > 0).length;

  void _tapSort(String key) {
    setState(() {
      if (_sortKey == key) {
        _sortAsc = !_sortAsc;
      } else {
        _sortKey = key;
        _sortAsc = false;
      }
      _applyFilter();
    });
  }

  Widget _tag(String text, Color bg) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
        child: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 13)),
      );

  /// 左上「更多」菜单（原版商品页同款底部菜单）：全部为真实入口。
  Future<void> _moreMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
              title: Text('$_title · 更多',
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          _menuTile(c, Icons.person_add_outlined, '新增$_title',
              '填写名称、分类、电话等资料', 'add'),
          _menuTile(c, Icons.group_outlined, '$_title分类管理',
              '新增 / 改名 / 删除分类', 'cats'),
          if (_isCust)
            _menuTile(c, Icons.sell_outlined, '价格档位管理',
                '客户默认价格档在这里维护', 'levels'),
          if (_isCust)
            _menuTile(c, Icons.local_shipping_outlined, '供应商',
                '查看供应商列表与应付款', 'suppliers')
          else
            _menuTile(c, Icons.people_outline, '客户',
                '查看客户列表与欠款', 'customers'),
          _menuTile(c, Icons.file_upload_outlined, '批量导入$_title',
              'Excel（xlsx）导入，表头与导出格式一致，重复自动跳过', 'import'),
          _menuTile(c, Icons.file_download_outlined, '导出$_title',
              '导出表格文件分享保存', 'export'),
          _menuTile(
              c,
              Icons.warning_amber_outlined,
              _statTab == 2 ? '查看全部$_title' : '只看欠款$_title',
              _statTab == 2 ? '取消欠款筛选' : '当前欠款$_title $_debtCount 个',
              'debtOnly'),
          _menuTile(c, Icons.settings_outlined, '$_title设置',
              '显示标签、默认排序、分类等', 'settings'),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'add':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => PartnerEditPage(kind: widget.kind)));
        break;
      case 'cats':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => CategoryManagePage(
                    kind: widget.kind, title: '$_title分类管理')));
        break;
      case 'suppliers':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => const PartnersPage(kind: 'supplier')));
        break;
      case 'customers':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => const PartnersPage(kind: 'customer')));
        break;
      case 'levels':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => const PriceLevelPage()));
        break;
      case 'import':
        await _batchImportPartners();
        break;
      case 'export':
        await _exportPartners();
        break;
      case 'debtOnly':
        setState(() {
          _statTab = _statTab == 2 ? 0 : 2;
          _applyFilter();
        });
        return;
      case 'settings':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => DisplaySettingsPage(
                          module: 'partners', partnerKind: widget.kind)));
        break;
    }
    _load();
  }

  Widget _menuTile(BuildContext sheetContext, IconData icon, String title,
      String subtitle, String action) {
    return ListTile(
      leading: paleIcon(icon, size: 36),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right, color: Colors.black38),
      onTap: () => Navigator.pop(sheetContext, action),
    );
  }

  /// 批量导入客户/供应商：Excel xlsx（兼容旧 csv/txt），重复自动跳过。
  Future<void> _batchImportPartners() async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: '选择要导入的$_title表格文件',
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'txt'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final rows = Importer.parseBytes(await File(path).readAsBytes());
      final result = await Importer.partners(widget.kind, rows);
      if (mounted) toast(context, result);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  /// 导出当前列表（客户/供应商）为表格文件并分享。
  Future<void> _exportPartners() async {
    final f = await Exporter.partners(widget.kind);
    await Files.shareFile(f.path, text: '冰淇淋导出-$_title');
  }

  Future<void> _pickFilter() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: Text('按$_title分类筛选',
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          ListTile(title: const Text('全部'), onTap: () => Navigator.pop(c, '')),
          for (final cat in _cats)
            ListTile(title: Text(cat), onTap: () => Navigator.pop(c, cat)),
          if (_cats.isEmpty)
            const ListTile(title: Text('暂无分类，可在编辑页新增分类')),
          ListTile(
            leading: Icon(Icons.settings_outlined, color: kOrangeDark),
            title: Text('$_title分类管理'),
            onTap: () => Navigator.pop(c, '\u0000manage'),
          ),
        ]),
      ),
    );
    if (picked == null) return;
    if (picked == '\u0000manage') {
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => CategoryManagePage(
                  kind: widget.kind, title: '$_title分类管理')));
      _load();
      return;
    }
    setState(() {
      _cat = picked;
      _applyFilter();
    });
  }


  /// 客户/供应商卡：默认只名称 + 三标签（欠款/欠货/销量）。
  Widget _partnerCard(Map<String, Object?> it) {
    final debt = _debt(it);
    return whiteCard(
      onTap: () async {
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    PartnerDetailPage(partner: it, kind: widget.kind)));
        _load();
      },
      child: Row(children: [
        Expanded(
          child: Text(asStr(it['name']),
              style: TextStyle(fontSize: 17, color: kInk),
              overflow: TextOverflow.ellipsis),
        ),
        if (_showTags) ...[
          _tag(
              debt < 0
                  ? '余额:${yuanText(-debt)}'
                  : '欠款:${yuanText(debt)}',
              const Color(0xFF1DB954)),
          _tag('欠货:${fmtQty(_owed(it))}', const Color(0xFFF5A623)),
          _tag('${_isCust ? '销量' : '进货'}:${yuanText(_amount(it))}',
              const Color(0xFF7A8A99)),
        ],
      ]),
    );
  }

  /// 长按菜单：查看详情 / 编辑 / 删除，均为真实操作。
  Future<void> _cardMenu(Map<String, Object?> it) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: const Text('查看详情'),
              onTap: () => Navigator.pop(c, 'detail')),
          ListTile(
              title: Text('编辑$_title'),
              onTap: () => Navigator.pop(c, 'edit')),
          ListTile(
              title: Text('删除$_title',
                  style: const TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'detail':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    PartnerDetailPage(partner: it, kind: widget.kind)));
        _load();
        break;
      case 'edit':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    PartnerEditPage(kind: widget.kind, partner: it)));
        _load();
        break;
      case 'delete':
        if (await confirm(context, '删除$_title',
            '删除后历史订单与账目仍保留（订单保存名称快照）。确定吗？')) {
          await DB.deletePartner(asInt(it['id']));
          _load();
        }
        break;
    }
  }

  /// 左滑删除（确认弹窗，真实删除）+ 长按菜单。
  Widget _swipeCard(Map<String, Object?> it) {
    return Dismissible(
      key: ValueKey('partner-${asInt(it['id'])}'),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        decoration: BoxDecoration(
            color: Colors.red, borderRadius: BorderRadius.circular(16)),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.delete_outline, color: Colors.white),
          SizedBox(width: 4),
          Text('删除', style: TextStyle(color: Colors.white, fontSize: 15)),
        ]),
      ),
      confirmDismiss: (_) => confirm(context, '删除$_title',
          '删除后历史订单与账目仍保留（订单保存名称快照）。确定吗？'),
      onDismissed: (_) async {
        setState(() {
          _all.removeWhere((e) => e['id'] == it['id']);
          _applyFilter();
        });
        await DB.deletePartner(asInt(it['id']));
        _load();
      },
      child: GestureDetector(
        onLongPress: () => _cardMenu(it),
        child: _partnerCard(it),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar(
        '',
        // 客户为底部 Tab 页：左上「更多」（原版位置）；
        // 供应商由我的/更多推入：左上保留返回，「更多」放右上首位。
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              )
            : InkWell(
                onTap: _moreMenu,
                child: Center(
                  child: Text('更多',
                      style: TextStyle(color: uiPalette.appBarFg, fontSize: 16)),
                ),
              ),
        titleWidget: Text('$_title(${_all.length})',
            style: TextStyle(
                color: uiPalette.appBarFg, fontSize: 19, fontWeight: FontWeight.w700)),
        actions: [
          if (Navigator.canPop(context))
            TextButton(
              onPressed: _moreMenu,
              child: Text('更多',
                  style: TextStyle(color: uiPalette.appBarFg, fontSize: 16)),
            ),
          IconButton(
            icon: const Icon(Icons.settings, size: 26),
            tooltip: '设置',
            onPressed: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => DisplaySettingsPage(
                          module: 'partners', partnerKind: widget.kind)));
              _load();
            },
          ),
          IconButton(
            icon: const Icon(Icons.add, size: 30),
            tooltip: '新增$_title',
            onPressed: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => PartnerEditPage(kind: widget.kind)));
              _load();
            },
          ),
        ],
      ),
      body: Column(children: [
        orangeStatStrip(
          [
            ('总$_title', '${_all.length}'),
            ('欠货$_title', '$_owedCount'),
            ('欠款$_title', '$_debtCount'),
          ],
          _statTab,
          (i) => setState(() {
            _statTab = i;
            _applyFilter();
          }),
        ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 10, 6, 4),
          child: Column(children: [
            Row(children: [
              Expanded(
                child: greySearchBox('输入搜索的关键词', (v) {
                  setState(() {
                    _keyword = v.trim();
                    _applyFilter();
                  });
                }),
              ),
              IconButton(
                icon: Icon(Icons.filter_alt_outlined,
                    color: _cat.isEmpty ? kSubInk : kOrangeDark),
                tooltip: '筛选',
                onPressed: _pickFilter,
              ),
            ]),
            Row(children: [
              Expanded(
                  child: sortHeaderItem(
                      _isCust ? '销售额' : '进货额',
                      _sortKey == 'sales',
                      () => _tapSort('sales'),
                      arrow: _sortKey == 'sales'
                          ? (_sortAsc ? '▲' : '▼')
                          : '⇅')),
              Expanded(
                  child: sortHeaderItem(
                      '欠款', _sortKey == 'debt', () => _tapSort('debt'),
                      arrow:
                          _sortKey == 'debt' ? (_sortAsc ? '▲' : '▼') : '⇅')),
              Expanded(
                child: InkWell(
                  onTap: () => _tapSort('date'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Center(
                      child: Text(
                          _sortKey == 'date' && _sortAsc ? '日期升序' : '日期降序',
                          style: TextStyle(
                              fontSize: 15,
                              color: _sortKey == 'date' ? kInk : kSubInk,
                              fontWeight: _sortKey == 'date'
                                  ? FontWeight.w600
                                  : FontWeight.normal)),
                    ),
                  ),
                ),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: _items.isEmpty
              ? emptyView('暂无$_title，点右上角 + 新增',
                  icon: Icons.person_outline)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: _items.length,
                  itemBuilder: (c, i) => _swipeCard(_items[i]),
                ),
        ),
      ]),
    );
  }
}

class PartnerEditPage extends StatefulWidget {
  final String kind;
  final Map<String, Object?>? partner;
  const PartnerEditPage({super.key, required this.kind, this.partner});
  @override
  State<PartnerEditPage> createState() => _PartnerEditPageState();
}

class _PartnerEditPageState extends State<PartnerEditPage> {
  final _paste = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _remark = TextEditingController();
  String _cat = '';
  int? _levelId;
  List<String> _cats = [];
  List<Map<String, Object?>> _levels = [];

  bool get _isCust => widget.kind == 'customer';
  bool get _isNew => widget.partner == null;

  @override
  void initState() {
    super.initState();
    final pt = widget.partner;
    if (pt != null) {
      _name.text = asStr(pt['name']);
      _phone.text = asStr(pt['phone']);
      _address.text = asStr(pt['address']);
      _remark.text = asStr(pt['remark']);
      _cat = asStr(pt['category']);
      _levelId =
          pt['default_level_id'] == null ? null : asInt(pt['default_level_id']);
    }
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final catRows =
        await DB.q('categories', where: 'kind=?', whereArgs: [widget.kind]);
    final levels = await DB.priceLevels();
    if (!mounted) return;
    setState(() {
      _cats = catRows.map((e) => asStr(e['name'])).toList();
      _levels = levels.where((l) => asInt(l['is_cost']) == 0).toList();
    });
  }

  @override
  void dispose() {
    _paste.dispose();
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _remark.dispose();
    super.dispose();
  }

  /// 地址粘贴识别：整段姓名/电话/地址自动拆分填入（识别到的才覆盖）。
  void _recognizePaste({bool silent = false}) {
    final r = parseContactAddress(_paste.text);
    if (r.isEmpty) {
      if (!silent) toast(context, '没识别出姓名、电话或地址，请检查粘贴内容');
      return;
    }
    setState(() {
      if (r.name.isNotEmpty) _name.text = r.name;
      if (r.phone.isNotEmpty) _phone.text = r.phone;
      if (r.address.isNotEmpty) _address.text = r.address;
    });
    if (!silent) {
      toast(context,
          '已识别填入${r.name.isEmpty ? '' : ' 姓名'}${r.phone.isEmpty ? '' : ' 电话'}${r.address.isEmpty ? '' : ' 地址'}');
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, '请填写名称');
      return;
    }
    final row = <String, Object?>{
      'name': _name.text.trim(),
      'kind': widget.kind,
      'category': _cat,
      'phone': _phone.text.trim(),
      'address': _address.text.trim(),
      'remark': _remark.text.trim(),
      'default_level_id': _isCust ? _levelId : null,
    };
    if (_isNew) {
      row['deleted'] = 0;
      row['created_at'] = DateTime.now().millisecondsSinceEpoch;
      await DB.insert('partners', row);
    } else {
      await DB.update('partners', row, asInt(widget.partner!['id']));
    }
    if (!mounted) return;
    toast(context, '已保存');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final title = _isCust ? '客户' : '供应商';
    return Scaffold(
      appBar: orangeAppBar(_isNew ? '新增$title' : '$title明细'),
      body: ListView(children: [
        if (_isCust)
          formRow(
            '粘贴识别',
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              plainField(_paste,
                  hint: '粘贴姓名、电话、地址，自动拆分填入',
                  maxLines: 3, onChanged: (v) {
                // 整段粘贴进来即自动识别（也可点「识别填入」手动触发）
                if (v.contains('\n') || v.trim().length >= 20) {
                  _recognizePaste(silent: true);
                }
              }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _recognizePaste,
                  icon: const Icon(Icons.content_paste_search, size: 18),
                  label: const Text('识别填入'),
                ),
              ),
            ]),
          ),
        formRow('$title名称', plainField(_name, hint: '请输入$title名称')),
        formRow(
          '$title分类',
          Row(children: [
            Expanded(
              child: DropdownButton<String>(
                value: _cats.contains(_cat) ? _cat : '',
                isExpanded: true,
                underline: const SizedBox(),
                items: [
                  const DropdownMenuItem(value: '', child: Text('无分类')),
                  for (final c in _cats)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _cat = v ?? ''),
              ),
            ),
            IconButton(
              icon: Icon(Icons.add_circle_outline, color: kOrange),
              onPressed: () async {
                final name = await inputDialog(context, '新增分类', hint: '分类名称');
                if (name == null || name.trim().isEmpty) return;
                await DB.insert(
                    'categories', {'name': name.trim(), 'kind': widget.kind});
                await _loadMeta();
                if (mounted) setState(() => _cat = name.trim());
              },
            ),
          ]),
        ),
        formRow('联系电话',
            plainField(_phone, hint: '请输入电话', keyboard: TextInputType.phone)),
        formRow('地址', plainField(_address, hint: '请输入地址')),
        if (_isCust)
          formRow(
            '默认价格档',
            DropdownButton<int?>(
              // 默认档已删/失效时按未绑定显示，避免下拉 value 不在选项里崩页
              value: _levels.any((e) => asInt(e['id']) == _levelId)
                  ? _levelId
                  : null,
              isExpanded: true,
              underline: const SizedBox(),
              hint: const Text('开单自动匹配该档价格'),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('未绑定')),
                for (final l in _levels)
                  DropdownMenuItem<int?>(
                      value: asInt(l['id']), child: Text(asStr(l['name']))),
              ],
              onChanged: (v) => setState(() => _levelId = v),
            ),
          ),
        formRow('备注', plainField(_remark, hint: '备注', maxLines: 2)),
      ]),
      bottomNavigationBar: bottomSaveButton('保存', _save),
    );
  }
}

/// 客户/供应商详情：消费统计、欠款、历史订单、收款/付款记录、退货记录
class PartnerDetailPage extends StatefulWidget {
  final Map<String, Object?> partner;
  final String kind;
  const PartnerDetailPage({super.key, required this.partner, required this.kind});
  @override
  State<PartnerDetailPage> createState() => _PartnerDetailPageState();
}

class _PartnerDetailPageState extends State<PartnerDetailPage> {
  Map<String, Object?> _partner = {};
  List<Map<String, Object?>> _orders = [];
  List<Map<String, Object?>> _payments = [];
  int _debt = 0;
  int _totalAmount = 0;
  int _totalPaid = 0;

  bool get _isCust => widget.kind == 'customer';
  int get _id => asInt(_partner['id']);

  @override
  void initState() {
    super.initState();
    _partner = widget.partner;
    _load();
  }

  Future<void> _load() async {
    final rows = await DB.q('partners', where: 'id=?', whereArgs: [_id]);
    final orders = await DB.orders(partnerId: _id);
    final payments = await DB.q('payments',
        where: 'partner_id=?', whereArgs: [_id], order: 'date DESC, id DESC');
    final debt = await DB.partnerDebt(_id, widget.kind);
    // 累计含运费（应收/应付口径）；退货已退款冲减累计收款，
    // 这样 欠款 = 累计 - 累计收款，余额 = 累计收款 - 累计 = -欠款。
    var total = 0, paid = 0;
    for (final o in orders) {
      final net = orderDueCents(o);
      if (o['kind'] == (_isCust ? OrderKind.sale : OrderKind.purchase)) {
        total += net;
        paid += asInt(o['paid_cents']);
      }
      if (o['kind'] ==
          (_isCust ? OrderKind.saleReturn : OrderKind.purchaseReturn)) {
        total -= net;
        paid -= asInt(o['paid_cents']);
      }
    }
    for (final p in payments) {
      if (p['order_id'] == null) paid += asInt(p['amount_cents']);
    }
    if (!mounted) return;
    setState(() {
      if (rows.isNotEmpty) _partner = rows.first;
      _orders = orders;
      _payments = payments;
      _debt = debt;
      _totalAmount = total;
      _totalPaid = paid;
    });
  }

  Future<void> _addPayment() async {
    final amountStr = await inputDialog(
        context, _isCust ? '客户收款' : '供应商付款',
        hint:
            '金额（元），当前${_debt < 0 ? '余额 ${fmtMoney(-_debt)}' : '欠款 ${fmtMoney(_debt)}'}');
    if (amountStr == null) return;
    final amount = parseMoney(amountStr);
    if (amount == null || amount <= 0) {
      if (mounted) toast(context, '金额不正确');
      return;
    }
    await DB.insert('payments', {
      'partner_id': _id,
      'partner_name': asStr(_partner['name']),
      'kind': _isCust ? 'receive' : 'pay',
      'amount_cents': amount,
      'date': DateTime.now().millisecondsSinceEpoch,
      'remark': '',
      'order_id': null,
    });
    _load();
  }

  /// 客户充值 / 供应商预付：记一笔独立收付款（remark=充值/预付），
  /// 余额 = 累计收款 - 累计消费 = -欠款，充值后欠款变负即显示余额。
  Future<void> _addRecharge() async {
    final amountStr = await inputDialog(
        context, _isCust ? '客户充值' : '供应商预付',
        hint:
            '充值金额（元），当前${_debt < 0 ? '余额 ${fmtMoney(-_debt)}' : '欠款 ${fmtMoney(_debt)}'}');
    if (amountStr == null) return;
    final amount = parseMoney(amountStr);
    if (amount == null || amount <= 0) {
      if (mounted) toast(context, '金额不正确');
      return;
    }
    await DB.insert('payments', {
      'partner_id': _id,
      'partner_name': asStr(_partner['name']),
      'kind': _isCust ? 'receive' : 'pay',
      'amount_cents': amount,
      'date': DateTime.now().millisecondsSinceEpoch,
      'remark': _isCust ? '充值' : '预付',
      'order_id': null,
    });
    _load();
  }

  Widget _statCell(String label, int cents, {Color? color}) => Expanded(
        child: Column(children: [
          Text(fmtMoney(cents),
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600, color: color)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(color: Colors.black54, fontSize: 12)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final returns = _orders
        .where((o) =>
            o['kind'] ==
            (_isCust ? OrderKind.saleReturn : OrderKind.purchaseReturn))
        .toList();
    return Scaffold(
      appBar: orangeAppBar(asStr(_partner['name']), actions: [
        IconButton(
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            await Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) =>
                        PartnerEditPage(kind: widget.kind, partner: _partner)));
            _load();
          },
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await confirm(context, '删除${_isCust ? '客户' : '供应商'}',
                '删除后历史订单与账目仍保留（订单保存名称快照）。确定吗？')) {
              await DB.deletePartner(_id);
              if (mounted) Navigator.pop(context);
            }
          },
        ),
      ]),
      body: ListView(children: [
        ListTile(
          leading: CircleAvatar(
            backgroundColor: kPaleOrange,
            child: Icon(Icons.person_outline, color: kOrangeDark),
          ),
          title: Text(asStr(_partner['name'])),
          subtitle: Text(
              '${asStr(_partner['category'])}  ${asStr(_partner['phone'])}\n${asStr(_partner['address'])}  ${asStr(_partner['remark'])}'),
          isThreeLine: true,
        ),
        greyBand(),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(children: [
            _statCell(_isCust ? '累计消费' : '累计进货', _totalAmount),
            _statCell(_isCust ? '累计收款' : '累计付款', _totalPaid),
            if (_debt < 0)
              _statCell(_isCust ? '余额' : '预付余额', -_debt,
                  color: Colors.green)
            else
              _statCell(_isCust ? '欠款' : '应付款', _debt,
                  color: _debt > 0 ? Colors.red : null),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: kOrange, foregroundColor: Colors.white),
                onPressed: _addPayment,
                child: Text(_isCust ? '收款' : '付款'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _addRecharge,
                child: Text(_isCust ? '充值' : '预付'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => PartnerBillPage(
                              partner: _partner, kind: widget.kind)));
                  _load();
                },
                child: const Text('账单'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => OrderEditPage(
                                kind: _isCust
                                    ? OrderKind.saleReturn
                                    : OrderKind.purchaseReturn,
                                partner: _partner,
                              )));
                  _load();
                },
                child: const Text('退货'),
              ),
            ),
          ]),
        ),
        greyBand('历史订单（${_orders.length}）'),
        for (final o in _orders)
          ListTile(
            title: Text(
                '${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])}${asStr(o['tag']).isEmpty ? '' : ' · ${asStr(o['tag'])}'}'),
            subtitle: Text(fmtDate(asInt(o['date']))),
            trailing: Text(fmtMoney(orderDueCents(o))),
            onTap: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => OrderDetailPage(order: o)));
              _load();
            },
          ),
        greyBand('${_isCust ? '收款' : '付款'}记录（${_payments.length}）'),
        for (final p in _payments)
          ListTile(
            title: Text(fmtMoney(asInt(p['amount_cents']))),
            subtitle: Text(
                '${fmtDate(asInt(p['date']))}  ${asStr(p['remark'])}'),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () async {
                if (await confirm(context, '删除记录', '确定删除这条记录吗？欠款会相应恢复。')) {
                  await DB.delete('payments', asInt(p['id']));
                  _load();
                }
              },
            ),
          ),
        greyBand('退货记录（${returns.length}）'),
        for (final o in returns)
          ListTile(
            title: Text('${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])}'),
            subtitle: Text(fmtDate(asInt(o['date']))),
            trailing: Text(fmtMoney(orderDueCents(o))),
          ),
        const SizedBox(height: 24),
      ]),
    );
  }
}

/// 账单流水一行：delta 为对欠款的影响（正=欠款增加，负=欠款减少/余额增加），
/// cumulative 为该行之后累计欠款（负数即余额）。
class _BillEntry {
  final int date;
  final int seq;
  final String title;
  final String subtitle;
  final int delta;
  final Map<String, Object?>? order;
  int cumulative = 0;
  _BillEntry(this.date, this.seq, this.title, this.subtitle, this.delta,
      {this.order});
}

/// 客户/供应商账单：订单（含运费应收、订单已收拆行）与独立收付款
/// （收款/付款/充值/预付）按日期合并，逐行显示金额与累计欠款/余额。
/// 列表最新在上，累计值按时间正序算好后倒序展示。
class PartnerBillPage extends StatefulWidget {
  final Map<String, Object?> partner;
  final String kind;
  const PartnerBillPage({super.key, required this.partner, required this.kind});
  @override
  State<PartnerBillPage> createState() => _PartnerBillPageState();
}

class _PartnerBillPageState extends State<PartnerBillPage> {
  List<_BillEntry> _entries = [];
  int _debt = 0;
  int _totalAmount = 0;
  int _totalPaid = 0;

  bool get _isCust => widget.kind == 'customer';
  int get _id => asInt(widget.partner['id']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final orders = await DB.orders(partnerId: _id, order: 'date ASC, id ASC');
    // 只取独立收付款；订单已收/已付在订单行下拆行显示，避免重复计
    final payments = await DB.q('payments',
        where: 'partner_id=? AND order_id IS NULL',
        whereArgs: [_id],
        order: 'date ASC, id ASC');
    final debt = await DB.partnerDebt(_id, widget.kind);
    final mainKind = _isCust ? OrderKind.sale : OrderKind.purchase;
    final entries = <_BillEntry>[];
    var seq = 0;
    var total = 0;
    var paid = 0;
    for (final o in orders) {
      final due = orderDueCents(o);
      final isMain = o['kind'] == mainKind;
      final date = asInt(o['date']);
      final tag = asStr(o['tag']);
      final freight = asInt(o['freight_cents']);
      final detail = <String>[
        if (tag.isNotEmpty) tag,
        if (freight != 0) '含运费 ${fmtMoney(freight)}',
        if (asStr(o['remark']).isNotEmpty) asStr(o['remark']),
      ].join('  ');
      entries.add(_BillEntry(
        date,
        seq++,
        '${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])}',
        '${fmtDate(date)}${detail.isEmpty ? '' : '  $detail'}',
        isMain ? due : -due,
        order: o,
      ));
      total += isMain ? due : -due;
      final orderPaid = asInt(o['paid_cents']);
      if (orderPaid != 0) {
        // 主单已收减少欠款；退货已退款使欠款回升（与 partnerDebt 口径一致）
        entries.add(_BillEntry(
          date,
          seq++,
          isMain
              ? (_isCust ? '订单收款' : '订单付款')
              : (_isCust ? '退货退款' : '退货收款'),
          '${fmtDate(date)}  #${asInt(o['id'])}',
          isMain ? -orderPaid : orderPaid,
          order: o,
        ));
        paid += isMain ? orderPaid : -orderPaid;
      }
    }
    for (final p in payments) {
      final amount = asInt(p['amount_cents']);
      final remark = asStr(p['remark']);
      final title = remark == '充值'
          ? '充值'
          : remark == '预付'
              ? '预付'
              : (_isCust ? '收款' : '付款');
      entries.add(_BillEntry(
        asInt(p['date']),
        seq++,
        title,
        '${fmtDate(asInt(p['date']))}${remark.isEmpty || remark == title ? '' : '  $remark'}',
        -amount,
      ));
      paid += amount;
    }
    entries.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.seq.compareTo(b.seq);
    });
    var running = 0;
    for (final e in entries) {
      running += e.delta;
      e.cumulative = running;
    }
    if (!mounted) return;
    setState(() {
      _entries = entries.reversed.toList();
      _debt = debt;
      _totalAmount = total;
      _totalPaid = paid;
    });
  }

  String _cumulativeText(int cumulative) {
    if (cumulative < 0) {
      return '${_isCust ? '余额' : '预付余额'} ${fmtMoney(-cumulative)}';
    }
    return '${_isCust ? '累计欠款' : '累计应付'} ${fmtMoney(cumulative)}';
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar(
          '${asStr(widget.partner['name'])} · ${_isCust ? '客户账单' : '供应商账单'}'),
      body: Column(children: [
        greyBand(
            '累计${_isCust ? '消费' : '进货'} ${fmtMoney(_totalAmount)}（含运费） · 累计${_isCust ? '收款' : '付款'} ${fmtMoney(_totalPaid)} · ${_cumulativeText(_debt)}'),
        Expanded(
          child: _entries.isEmpty
              ? emptyView('暂无账单流水', icon: Icons.receipt_long_outlined)
              : ListView.separated(
                  itemCount: _entries.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final e = _entries[i];
                    return ListTile(
                      title: Text(e.title),
                      subtitle: Text(e.subtitle),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                              '${e.delta > 0 ? '+' : e.delta < 0 ? '-' : ''}${fmtMoney(e.delta < 0 ? -e.delta : e.delta)}',
                              style: TextStyle(
                                  color: e.delta > 0
                                      ? Colors.red
                                      : Colors.green,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600)),
                          Text(_cumulativeText(e.cumulative),
                              style: TextStyle(
                                  color: kTextGrey, fontSize: 11)),
                        ],
                      ),
                      onTap: e.order == null
                          ? null
                          : () async {
                              await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          OrderDetailPage(order: e.order!)));
                              _load();
                            },
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
