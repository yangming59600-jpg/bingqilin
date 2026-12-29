import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';
import 'products_page.dart';

/// 设置分层（按原版各模块独立 setInfo + setup/productSet 层级重排，
/// 见子菜单检查清单）：module=orders 订单设置 / products 商品设置 /
/// partners 客户或供应商设置（partnerKind 区分）/ global 全局设置
/// （我的→设置：界面风格→各模块设置→价格档位与类别→关于）。
/// 各页只放本模块设置，不再一页大杂烩。开关与选项存 settings 表，
/// 返回列表页后立即生效。默认仓库为下拉选真实仓库（读 warehouses 表），
/// 同时存 default_warehouse_id 与 default_warehouse（名称，商品新增页
/// 按名称预选），改名/删除后回本页自动同步或清空，不再手填。
class DisplaySettingsPage extends StatefulWidget {
  final String module; // global / orders / products / partners
  final String partnerKind; // customer / supplier（module=partners 时）
  const DisplaySettingsPage(
      {super.key, this.module = 'global', this.partnerKind = 'customer'});
  @override
  State<DisplaySettingsPage> createState() => _DisplaySettingsPageState();
}

class _DisplaySettingsPageState extends State<DisplaySettingsPage> {
  // 订单显示（show_cost_profit 已由订单页读取）
  bool _showCostProfit = true;
  // 商品显示（show_price_blocks / show_spec 已由商品页读取）
  bool _showPriceBlocks = true;
  bool _showSpec = true;
  // 客户显示（show_partner_tags /
  // partner_default_sort 已由客户页读取）
  bool _showPartnerTags = true;
  String _partnerSort = 'date'; // date/sales/debt
  // 库存预警（low_stock_threshold 已由商品页读取）
  final _threshold = TextEditingController(text: '5');
  // 仓库设置项：show_warehouse 控制商品列表仓库信息显示；
  // 默认仓库下拉选 warehouses 表真实仓库，存 id + 名称双键。
  bool _showWarehouse = true;
  List<Map<String, Object?>> _warehouses = [];
  int? _defaultWarehouseId;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<bool> _flag(String key, {bool def = true}) async =>
      (await DB.setting(key) ?? (def ? '1' : '0')) == '1';

  Future<void> _load() async {
    _showCostProfit = await _flag('show_cost_profit');
    _showPriceBlocks = await _flag('show_price_blocks');
    _showSpec = await _flag('show_spec');
    _showPartnerTags = await _flag('show_partner_tags');
    final sort = await DB.setting('partner_default_sort') ?? 'date';
    _partnerSort = ['date', 'sales', 'debt'].contains(sort) ? sort : 'date';
    _threshold.text = await DB.setting('low_stock_threshold') ?? '5';
    _showWarehouse = await _flag('show_warehouse');
    await _loadWarehouses();
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _threshold.dispose();
    super.dispose();
  }

  /// 读真实仓库并校准默认仓库：优先按 id，旧版只有名称时按名称认领；
  /// 仓库已改名则同步名称键，已删除/名称对不上则清空双键，
  /// 避免存一个不存在的仓库名导致新增商品预选失效。
  Future<void> _loadWarehouses() async {
    final warehouses = await DB.warehouses();
    final idText = await DB.setting('default_warehouse_id') ?? '';
    final name = (await DB.setting('default_warehouse') ?? '').trim();
    int? id = int.tryParse(idText);
    Map<String, Object?>? match;
    for (final w in warehouses) {
      if (id != null && asInt(w['id']) == id) match = w;
    }
    if (match == null && name.isNotEmpty) {
      for (final w in warehouses) {
        if (asStr(w['name']) == name) match = w;
      }
    }
    if (match != null) {
      id = asInt(match['id']);
      await DB.setSetting('default_warehouse_id', '$id');
      await DB.setSetting('default_warehouse', asStr(match['name']));
    } else {
      id = null;
      if (idText.isNotEmpty || name.isNotEmpty) {
        await DB.setSetting('default_warehouse_id', '');
        await DB.setSetting('default_warehouse', '');
      }
    }
    if (!mounted) return;
    setState(() {
      _warehouses = warehouses;
      _defaultWarehouseId = id;
    });
  }

  Future<void> _pickDefaultWarehouse(int? id) async {
    String name = '';
    for (final w in _warehouses) {
      if (asInt(w['id']) == id) name = asStr(w['name']);
    }
    setState(() => _defaultWarehouseId = id);
    await DB.setSetting('default_warehouse_id', id == null ? '' : '$id');
    await DB.setSetting('default_warehouse', name);
    if (mounted) {
      toast(context,
          name.isEmpty ? '已清空默认仓库' : '默认仓库已设为「$name」，新增商品自动预选');
    }
  }

  Widget _toggle(String title, String subtitle, bool value,
      ValueChanged<bool> onChanged) {
    return SwitchListTile(
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      activeColor: kOrange,
      onChanged: onChanged,
    );
  }

  /// 开关统一落库：更新界面 + 写 settings。
  void _setFlag(String key, bool v, void Function(bool) apply) {
    setState(() => apply(v));
    DB.setSetting(key, v ? '1' : '0');
  }

  Widget _entry(IconData icon, String title, String subtitle, Widget page,
      {VoidCallback? onReturn}) {
    return ListTile(
      leading: Icon(icon, color: kOrange, size: 24),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right, color: Colors.black38),
      onTap: () async {
        await Navigator.push(
            context, MaterialPageRoute(builder: (_) => page));
        onReturn?.call();
      },
    );
  }

  Future<void> _saveThreshold() async {
    final v = parseQty(_threshold.text);
    if (v < 0) {
      toast(context, '库存预警阈值不能小于 0');
      return;
    }
    await DB.setSetting('low_stock_threshold', fmtQty(v));
    if (mounted) toast(context, '已保存，库存不高于 ${fmtQty(v)} 时计入库存预警');
  }

  Future<void> _pickPartnerSort() async {
    const options = [('date', '日期降序'), ('sales', '销售额'), ('debt', '欠款')];
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: Text(widget.partnerKind == 'supplier' ? '供应商默认排序' : '客户默认排序',
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          for (final (key, label) in options)
            ListTile(
              title: Text(label),
              trailing: _partnerSort == key
                  ? Icon(Icons.check, color: kOrangeDark)
                  : null,
              onTap: () => Navigator.pop(c, key),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    setState(() => _partnerSort = picked);
    await DB.setSetting('partner_default_sort', picked);
  }

  String get _partnerSortLabel => switch (_partnerSort) {
        'sales' => '销售额',
        'debt' => '欠款',
        _ => '日期降序',
      };

  String get _title => switch (widget.module) {
        'orders' => '订单设置',
        'products' => '商品设置',
        'partners' => widget.partnerKind == 'supplier' ? '供应商设置' : '客户设置',
        _ => '设置',
      };

  bool get _isGlobal => widget.module == 'global';

  Widget _uiStyleEntry() => ListTile(
        leading: Icon(Icons.palette_outlined, color: kOrange, size: 24),
        title: const Text('界面风格'),
        subtitle: Text('当前：${uiPalette.name}，只换颜色不换样子'),
        trailing: const Icon(Icons.chevron_right, color: Colors.black38),
        onTap: () async {
          await Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => UiThemePage(
                      onSelect: (id) => DB.setSetting('ui_theme', id))));
          if (mounted) setState(() {});
        },
      );

  List<Widget> _orderSection() => [
        greyBand('订单显示设置'),
        _toggle('订单显示成本和利润', '订单卡片右侧显示应收、成本、利润',
            _showCostProfit,
            (v) => _setFlag('show_cost_profit', v, (x) => _showCostProfit = x)),
      ];

  List<Widget> _productSection() => [
        greyBand('商品显示设置'),
        _toggle('商品显示价格块', '商品卡片显示进价、零售和各档价格及毛利',
            _showPriceBlocks,
            (v) => _setFlag(
                'show_price_blocks', v, (x) => _showPriceBlocks = x)),
        _toggle('商品显示规格行', '商品卡片底部显示规格', _showSpec,
            (v) => _setFlag('show_spec', v, (x) => _showSpec = x)),
        greyBand('库存预警'),
        formRow(
          '预警阈值',
          Row(children: [
            Expanded(
              child: plainField(_threshold,
                  hint: '如：5', keyboard: moneyKeyboard),
            ),
            TextButton(
              onPressed: _saveThreshold,
              child: Text('保存', style: TextStyle(color: kOrangeDark)),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text('库存不高于该数量的商品计入商品页「库存预警」。',
              style: TextStyle(color: kTextGrey, fontSize: 13)),
        ),
        greyBand('价格档位与类别'),
        _entry(Icons.sell_outlined, '价格档位管理', '新增 / 改名 / 删除档位',
            const PriceLevelPage()),
        _entry(Icons.category_outlined, '商品类别管理', '新增 / 改名 / 删除类别',
            const CategoryManagePage(kind: 'product', title: '商品类别管理')),
        greyBand('仓库'),
        _entry(Icons.warehouse_outlined, '仓库管理',
            '新增 / 改名 / 删除仓库，查看各仓存量', const WarehouseManagePage(),
            onReturn: _loadWarehouses),
        _toggle('显示仓库', '商品列表显示仓库信息，关掉后不再显示', _showWarehouse,
            (v) => _setFlag('show_warehouse', v, (x) => _showWarehouse = x)),
        formRow(
          '默认仓库',
          _warehouses.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('暂无仓库，先在上方「仓库管理」新增',
                      style: TextStyle(color: kTextGrey, fontSize: 14)),
                )
              : DropdownButton<int?>(
                  value: _warehouses
                          .any((w) => asInt(w['id']) == _defaultWarehouseId)
                      ? _defaultWarehouseId
                      : null,
                  isExpanded: true,
                  underline: const SizedBox(),
                  hint: const Text('未设置'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('未设置')),
                    for (final w in _warehouses)
                      DropdownMenuItem<int?>(
                          value: asInt(w['id']),
                          child: Text(asStr(w['name']))),
                  ],
                  onChanged: _pickDefaultWarehouse,
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Text('从真实仓库里选，新增商品时自动预选该仓库；仓库改名或删除后这里自动同步。',
              style: TextStyle(color: kTextGrey, fontSize: 13)),
        ),
      ];

  List<Widget> _partnerSection() {
    final name = widget.partnerKind == 'supplier' ? '供应商' : '客户';
    return [
      greyBand('$name显示设置'),
      _toggle('$name显示欠款标签', '$name卡片显示欠款、欠货、销量标签',
          _showPartnerTags,
          (v) => _setFlag(
              'show_partner_tags', v, (x) => _showPartnerTags = x)),
      ListTile(
        leading: Icon(Icons.sort, color: kOrange, size: 24),
        title: Text('$name默认排序'),
        subtitle: Text('进入$name页时按$_partnerSortLabel排序'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(_partnerSortLabel, style: TextStyle(color: kTextGrey)),
          const Icon(Icons.chevron_right, color: Colors.black38),
        ]),
        onTap: _pickPartnerSort,
      ),
      greyBand('分类与价格'),
      _entry(Icons.group_outlined, '$name分类管理', '新增 / 改名 / 删除分类',
          CategoryManagePage(kind: widget.partnerKind, title: '$name分类管理')),
      if (widget.partnerKind == 'customer')
        _entry(Icons.sell_outlined, '价格档位管理', '客户默认价格档在这里维护',
            const PriceLevelPage()),
    ];
  }

  List<Widget> _globalSection() => [
        greyBand('界面风格'),
        _uiStyleEntry(),
        greyBand('模块设置'),
        _entry(Icons.receipt_long_outlined, '订单设置', '订单显示成本和利润',
            const DisplaySettingsPage(module: 'orders')),
        _entry(Icons.shopping_bag_outlined, '商品设置',
            '商品显示、库存预警、价格档位、类别、仓库',
            const DisplaySettingsPage(module: 'products')),
        _entry(Icons.people_outline, '客户设置', '客户显示、默认排序、分类',
            const DisplaySettingsPage(module: 'partners')),
        _entry(
            Icons.local_shipping_outlined,
            '供应商设置',
            '供应商显示、默认排序、分类',
            const DisplaySettingsPage(
                module: 'partners', partnerKind: 'supplier')),
        greyBand('价格档位与类别'),
        _entry(Icons.sell_outlined, '价格档位管理', '新增 / 改名 / 删除档位',
            const PriceLevelPage()),
        _entry(Icons.category_outlined, '商品类别管理', '新增 / 改名 / 删除类别',
            const CategoryManagePage(kind: 'product', title: '商品类别管理')),
        _entry(Icons.group_outlined, '客户分类管理', '新增 / 改名 / 删除分类',
            const CategoryManagePage(kind: 'customer', title: '客户分类管理')),
        _entry(
            Icons.local_shipping_outlined,
            '供应商分类管理',
            '新增 / 改名 / 删除分类',
            const CategoryManagePage(
                kind: 'supplier', title: '供应商分类管理')),
        greyBand('关于'),
        const ListTile(
          title: Text('冰淇淋'),
          subtitle: Text('版本 1.0.0，数据只保存在本机'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar(_title),
      body: !_loaded
          ? Center(child: CircularProgressIndicator(color: kOrange))
          : ListView(children: [
              if (_isGlobal) ..._globalSection(),
              if (widget.module == 'orders') ..._orderSection(),
              if (widget.module == 'products') ..._productSection(),
              if (widget.module == 'partners') ..._partnerSection(),
              const SizedBox(height: 24),
            ]),
    );
  }
}
