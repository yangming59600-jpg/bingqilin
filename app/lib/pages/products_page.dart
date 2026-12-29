import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../db.dart';
import '../models.dart';
import '../services.dart';
import '../theme.dart';
import 'common.dart';
import 'settings_page.dart';

/// 商品（原版布局）：左上更多、商品(数量)、右上齿轮设置与新建；
/// 总商品/过期商品/库存预警三格；分类、搜索、条码筛选；
/// 库存/销量/添加日期排序；卡片图、库存欠货销量、彩色价格块、规格行。
/// 多规格 SKU：每规格库存/价格覆盖/欠货，仓库分仓（入口在更多/齿轮）。
/// 注：需求书删除商品有效期，故「过期商品」保留原版布局位置、恒为 0；
/// 扫码已删除，右上图标改为条码手动筛选。
class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});
  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  List<Map<String, Object?>> _all = [];
  List<Map<String, Object?>> _items = [];
  List<Map<String, Object?>> _cats = [];
  List<Map<String, Object?>> _levels = [];
  Map<int, Map<int, int>> _prices = {};
  Map<int, double> _salesQty = {};
  Map<int, double> _owedQty = {};
  Map<int, List<Map<String, Object?>>> _skusByProduct = {};
  Map<int, List<Map<String, Object?>>> _stockRowsByProduct = {};
  String _keyword = '';
  String _barcode = '';
  int? _catId;
  int _statTab = 0; // 0总商品 1过期商品 2库存预警
  String _sortKey = 'created'; // stock/sales/created
  bool _sortAsc = false;
  double _threshold = 5;
  bool _showPriceBlocks = true;
  bool _showSpec = true;
  bool _showWarehouse = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _showPriceBlocks = (await DB.setting('show_price_blocks') ?? '1') == '1';
    _showSpec = (await DB.setting('show_spec') ?? '1') == '1';
    _showWarehouse = (await DB.setting('show_warehouse') ?? '1') == '1';
    _threshold = parseQty(await DB.setting('low_stock_threshold') ?? '5');
    final cats =
        await DB.q('categories', where: 'kind=?', whereArgs: ['product']);
    final levels = await DB.priceLevels();
    final all = await DB.products(order: 'id DESC');
    final prices = <int, Map<int, int>>{};
    for (final it in all) {
      prices[asInt(it['id'])] = await DB.productPrices(asInt(it['id']));
    }
    final salesQty = await DB.productSalesQty();
    final owedQty = await DB.productOwedQty();
    final skusByProduct = await DB.allProductSkus();
    final stockRowsByProduct = <int, List<Map<String, Object?>>>{};
    for (final r in await DB.skuStockRows()) {
      stockRowsByProduct
          .putIfAbsent(asInt(r['product_id']), () => [])
          .add(r);
    }
    if (!mounted) return;
    setState(() {
      _cats = cats;
      _levels = levels;
      _all = all;
      _prices = prices;
      _salesQty = salesQty;
      _owedQty = owedQty;
      _skusByProduct = skusByProduct;
      _stockRowsByProduct = stockRowsByProduct;
      _applyFilter();
    });
  }

  /// 有效库存：有规格取规格合计，无规格用原库存。
  double _stockOf(Map<String, Object?> it) {
    final skus = _skusByProduct[asInt(it['id'])];
    if (skus == null || skus.isEmpty) return asDouble(it['stock']);
    return skus.fold<double>(0, (s, e) => s + asDouble(e['stock']));
  }

  /// 规格串：多规格名「白色-S / 蓝色-S」，无规格回退旧单文本。
  String _specTextOf(Map<String, Object?> it) {
    final skus = _skusByProduct[asInt(it['id'])] ?? const [];
    if (skus.isNotEmpty) {
      return specString(skus.map((s) => asStr(s['name'])));
    }
    return asStr(it['spec']);
  }

  /// 仓库串：分仓行涉及的仓库名去重，无则回退缓存文本。
  String _warehouseTextOf(Map<String, Object?> it) {
    if (!_showWarehouse) return '';
    final names = <String>[];
    for (final r in _stockRowsByProduct[asInt(it['id'])] ?? const []) {
      final n = asStr(r['warehouse_name']);
      if (n.isNotEmpty && !names.contains(n)) names.add(n);
    }
    return names.isEmpty ? asStr(it['warehouse']) : names.join('、');
  }

  void _applyFilter() {
    var items = _all.where((it) {
      if (_catId != null && asInt(it['category_id']) != _catId) return false;
      if (_barcode.isNotEmpty &&
          !asStr(it['barcode']).contains(_barcode)) {
        return false;
      }
      if (_keyword.isNotEmpty) {
        final hay =
            '${asStr(it['name'])} ${asStr(it['sku'])} ${asStr(it['barcode'])} ${_specTextOf(it)} ${asStr(it['warehouse'])} ${asStr(it['unit'])}';
        if (!hay.contains(_keyword)) return false;
      }
      if (_statTab == 1) return false; // 无有效期，过期恒为 0
      if (_statTab == 2 && _stockOf(it) > _threshold) return false;
      return true;
    }).toList();
    int cmp(Map<String, Object?> a, Map<String, Object?> b) {
      num va, vb;
      switch (_sortKey) {
        case 'stock':
          va = _stockOf(a);
          vb = _stockOf(b);
          break;
        case 'sales':
          va = _salesQty[asInt(a['id'])] ?? 0;
          vb = _salesQty[asInt(b['id'])] ?? 0;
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
    }

    items.sort(cmp);
    _items = items;
  }

  String _catName() {
    for (final c in _cats) {
      if (asInt(c['id']) == _catId) return asStr(c['name']);
    }
    return '全部';
  }

  int get _warnCount =>
      _all.where((it) => _stockOf(it) <= _threshold).length;

  String _shortLevelName(Map<String, Object?> l) {
    final name = asStr(l['name']);
    if (asInt(l['is_cost']) == 1) return '进价';
    if (name.endsWith('价') && name.length > 2) {
      return name.substring(0, name.length - 1);
    }
    return name;
  }

  static const _blockColors = [
    (Color(0xFFFDECEC), Color(0xFFD93A3A)),
    (Color(0xFFE6F4EC), Color(0xFF084F3B)),
    (Color(0xFFE7F6E3), Color(0xFF3D9B35)),
    (Color(0xFFE3F0FD), Color(0xFF2B7CD3)),
    (Color(0xFFE8E6FB), Color(0xFF4B3FD6)),
    (Color(0xFFFBE7F6), Color(0xFFB83A9B)),
  ];

  Widget _priceBlock(String label, int cents, int index) {
    final colors = _blockColors[index % _blockColors.length];
    return Container(
      margin: const EdgeInsets.only(right: 6, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
          color: colors.$1, borderRadius: BorderRadius.circular(5)),
      child: Column(children: [
        Text(label, style: TextStyle(color: colors.$2, fontSize: 12)),
        Text(yuanText(cents),
            style: TextStyle(
                color: colors.$2,
                fontSize: 15,
                fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _productCard(Map<String, Object?> it) {
    final id = asInt(it['id']);
    final specText = _showSpec ? _specTextOf(it) : '';
    final warehouseText = _warehouseTextOf(it);
    final prices = _prices[id] ?? {};
    int? costId;
    int? retailId;
    for (final l in _levels) {
      if (asInt(l['is_cost']) == 1) {
        costId = asInt(l['id']);
      } else {
        retailId ??= asInt(l['id']);
      }
    }
    final cost = costId == null ? 0 : (prices[costId] ?? 0);
    final retail = retailId == null ? 0 : (prices[retailId] ?? 0);
    return whiteCard(
      onTap: () async {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => ProductEditPage(product: it)));
        _load();
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: ThumbImage(asStr(it['image_path']), size: 82),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(asStr(it['name']),
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: kInk),
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                        color: kGreyBand,
                        borderRadius: BorderRadius.circular(4)),
                    child: Text(
                        '库存:${fmtQty(_stockOf(it))}   欠货数:${fmtQty(_owedQty[id] ?? 0)}   销量:${fmtQty(_salesQty[id] ?? 0)}',
                        style:
                            TextStyle(color: kSubInk, fontSize: 13)),
                  ),
                  if (_showPriceBlocks) ...[
                    const SizedBox(height: 8),
                    Wrap(children: [
                      for (var i = 0; i < _levels.length; i++)
                        _priceBlock(_shortLevelName(_levels[i]),
                            prices[asInt(_levels[i]['id'])] ?? 0, i),
                      _priceBlock('毛利', retail - cost, _levels.length),
                    ]),
                  ],
                ]),
          ),
        ]),
        if (specText.isNotEmpty || warehouseText.isNotEmpty) ...[
          const Divider(height: 18),
          Row(children: [
            Icon(Icons.bookmark_border, color: kOrange, size: 19),
            const SizedBox(width: 6),
            Text(specText.isEmpty ? '仓库' : '规格',
                style: TextStyle(fontSize: 15, color: kInk)),
            const Spacer(),
            Flexible(
              child: Text(
                  '$specText${warehouseText.isEmpty ? '' : '${specText.isEmpty ? '' : ' / '}仓库 $warehouseText'}',
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: kSubInk, fontSize: 14)),
            ),
          ]),
        ],
      ]),
    );
  }


  Future<void> _deleteProduct(Map<String, Object?> it) async {
    await DB.deleteProduct(asInt(it['id']));
    _load();
  }

  /// 长按菜单：编辑（明细）/ 删除，均为真实操作。
  Future<void> _cardMenu(Map<String, Object?> it) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: const Text('编辑商品'),
              onTap: () => Navigator.pop(c, 'edit')),
          ListTile(
              title: const Text('删除商品', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => ProductEditPage(product: it)));
      _load();
    } else if (await confirm(context, '删除商品',
        '确定删除「${asStr(it['name'])}」吗？历史订单不受影响。')) {
      await _deleteProduct(it);
    }
  }

  /// 左滑删除（确认弹窗，真实删除）+ 长按菜单。
  Widget _swipeCard(Map<String, Object?> it) {
    return Dismissible(
      key: ValueKey('product-${asInt(it['id'])}'),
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
      confirmDismiss: (_) => confirm(context, '删除商品',
          '确定删除「${asStr(it['name'])}」吗？历史订单不受影响。'),
      onDismissed: (_) async {
        setState(() {
          _all.removeWhere((e) => e['id'] == it['id']);
          _applyFilter();
        });
        await _deleteProduct(it);
      },
      child: GestureDetector(
        onLongPress: () => _cardMenu(it),
        child: _productCard(it),
      ),
    );
  }

  Future<void> _pickCategory() async {
    final picked = await showModalBottomSheet<int?>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
              title: Text('选择分类',
                  style: TextStyle(fontWeight: FontWeight.w600))),
          ListTile(
              title: const Text('全部'),
              onTap: () => Navigator.pop(c, -1)),
          for (final cat in _cats)
            ListTile(
                title: Text(asStr(cat['name'])),
                onTap: () => Navigator.pop(c, asInt(cat['id']))),
          ListTile(
            leading: Icon(Icons.settings_outlined, color: kOrangeDark),
            title: const Text('分类管理'),
            onTap: () => Navigator.pop(c, -2),
          ),
        ]),
      ),
    );
    if (picked == null) return;
    if (picked == -2) {
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const CategoryManagePage(
                  kind: 'product', title: '商品类别管理')));
      _load();
      return;
    }
    setState(() {
      _catId = picked == -1 ? null : picked;
      _applyFilter();
    });
  }

  Future<void> _moreMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: const Text('新增商品'),
              onTap: () => Navigator.pop(c, 'add')),
          ListTile(
              title: const Text('商品类别管理'),
              onTap: () => Navigator.pop(c, 'cats')),
          ListTile(
              title: const Text('价格档位管理'),
              onTap: () => Navigator.pop(c, 'levels')),
          ListTile(
              title: const Text('仓库管理'),
              onTap: () => Navigator.pop(c, 'warehouses')),
          ListTile(
              title: const Text('批量导入商品'),
              onTap: () => Navigator.pop(c, 'import')),
          ListTile(
              title: const Text('导出商品'),
              onTap: () => Navigator.pop(c, 'export')),
          ListTile(
              title: const Text('商品设置'),
              onTap: () => Navigator.pop(c, 'settings')),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'add':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => const ProductEditPage()));
        break;
      case 'levels':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => const PriceLevelPage()));
        break;
      case 'cats':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => const CategoryManagePage(
                    kind: 'product', title: '商品类别管理')));
        break;
      case 'warehouses':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => const WarehouseManagePage()));
        break;
      case 'import':
        await _batchImportProducts();
        break;
      case 'export':
        await _exportProducts();
        break;
      case 'settings':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    const DisplaySettingsPage(module: 'products')));
        break;
    }
    _load();
  }

  /// 批量导入商品：Excel xlsx（兼容旧 csv/txt），重复自动跳过，
  /// 与客户/供应商更多菜单同序同法。
  Future<void> _batchImportProducts() async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: '选择要导入的商品表格文件',
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'txt'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final rows = Importer.parseBytes(await File(path).readAsBytes());
      final result = await Importer.products(rows);
      if (mounted) toast(context, result);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  /// 导出商品为表格文件并分享。
  Future<void> _exportProducts() async {
    final f = await Exporter.products();
    await Files.shareFile(f.path, text: '冰淇淋导出-商品');
  }

  /// 齿轮：直达商品设置（商品显示/库存预警/价格档位/类别/仓库），
  /// 与订单、客户齿轮同为模块设置整页，不再两项弹窗。
  Future<void> _gearMenu() async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => const DisplaySettingsPage(module: 'products')));
    _load();
  }

  void _tapSort(String key) {
    setState(() {
      if (_sortKey == key) {
        _sortAsc = !_sortAsc;
      } else {
        _sortKey = key;
        _sortAsc = key == 'stock';
      }
      _applyFilter();
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar(
        '',
        leading: InkWell(
          onTap: _moreMenu,
          child: Center(
            child: Text('更多',
                style: TextStyle(color: uiPalette.appBarFg, fontSize: 16)),
          ),
        ),
        titleWidget: Text('商品(${_all.length})',
            style: TextStyle(
                color: uiPalette.appBarFg, fontSize: 19, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, size: 26),
            tooltip: '设置',
            onPressed: _gearMenu,
          ),
          IconButton(
            icon: const Icon(Icons.add, size: 30),
            tooltip: '新增商品',
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const ProductEditPage()));
              _load();
            },
          ),
        ],
      ),
      body: Column(children: [
        orangeStatStrip(
          [
            ('总商品', '${_all.length}'),
            ('过期商品', '0'),
            ('库存预警', '$_warnCount'),
          ],
          _statTab,
          (i) {
            setState(() {
              _statTab = i;
              _applyFilter();
            });
          },
        ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 10, 6, 4),
          child: Column(children: [
            Row(children: [
              InkWell(
                onTap: _pickCategory,
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFD8DCE3)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('分类:${_catName()}',
                      style:
                          TextStyle(color: kSubInk, fontSize: 14)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: greySearchBox('输入搜索的关键词', (v) {
                  setState(() {
                    _keyword = v.trim();
                    _applyFilter();
                  });
                }),
              ),
              IconButton(
                icon: Icon(Icons.crop_free,
                    color: _barcode.isEmpty ? kSubInk : kOrangeDark),
                tooltip: '按条码筛选',
                onPressed: () async {
                  final input = await inputDialog(context, '按条码筛选',
                      hint: '手动输入条码，留空清除筛选', initial: _barcode);
                  if (input == null) return;
                  setState(() {
                    _barcode = input.trim();
                    _applyFilter();
                  });
                },
              ),
            ]),
            Row(children: [
              Expanded(
                  child: sortHeaderItem(
                      '库存', _sortKey == 'stock', () => _tapSort('stock'),
                      arrow: _sortKey == 'stock'
                          ? (_sortAsc ? '▲' : '▼')
                          : '⇅')),
              Expanded(
                  child: sortHeaderItem(
                      '销量', _sortKey == 'sales', () => _tapSort('sales'),
                      arrow: _sortKey == 'sales'
                          ? (_sortAsc ? '▲' : '▼')
                          : '⇅')),
              Expanded(
                child: InkWell(
                  onTap: () => _tapSort('created'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text('添加日期',
                              style: TextStyle(
                                  fontSize: 15,
                                  color: _sortKey == 'created'
                                      ? kInk
                                      : kSubInk,
                                  fontWeight: _sortKey == 'created'
                                      ? FontWeight.w600
                                      : FontWeight.normal)),
                          Text(_sortAsc && _sortKey == 'created' ? '▲' : '▼',
                              style: TextStyle(
                                  fontSize: 12, color: kInk)),
                        ]),
                  ),
                ),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: _statTab == 1
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.event_busy_outlined,
                        size: 56, color: const Color(0xFFCCCCCC)),
                    const SizedBox(height: 12),
                    Text('过期商品 0',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: kInk)),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text('本版不设商品有效期，没有过期商品。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: kSubInk, fontSize: 14)),
                    ),
                  ]),
                )
              : _items.isEmpty
                  ? emptyView(
                      _statTab == 2
                          ? '暂无库存预警商品'
                          : '暂无商品，点右上角 + 新增',
                      icon: Icons.shopping_cart_outlined)
                  : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 20),
                  itemCount: _items.length + 1,
                  itemBuilder: (c, i) {
                    if (i == _items.length) {
                      return Padding(
                        padding: EdgeInsets.only(top: 18),
                        child: Center(
                          child: Text('-- END --',
                              style: TextStyle(
                                  color: kSubInk, fontSize: 14)),
                        ),
                      );
                    }
                    return _swipeCard(_items[i]);
                  },
                ),
        ),
      ]),
    );
  }
}

/// 商品明细里的一行规格分仓编辑行：规格名 + 仓库 + 库存 + 价格覆盖（可空）。
/// 同一规格放多个仓库就加多行（名称相同、仓库不同），保存时自动合并。
class _SkuRow {
  int? skuId;
  final name = TextEditingController();
  final qty = TextEditingController(text: '0');
  final price = TextEditingController();
  int? warehouseId;
  _SkuRow({this.skuId, this.warehouseId});
  void dispose() {
    name.dispose();
    qty.dispose();
    price.dispose();
  }
}

/// 商品明细：上传照片 / 名称 / 货号 / 类别 / 多价格档位 / 条码（手输）/
/// 多规格（增删，每规格库存/价格覆盖/分仓）/ 单位 / 仓库（选）/ 初始化库存 / 保存。
/// 无规格时用原库存+所选仓库；有规格时库存=规格合计。
/// （无保存并新增、无有效期、无描述、无扫码）
class ProductEditPage extends StatefulWidget {
  final Map<String, Object?>? product;
  const ProductEditPage({super.key, this.product});
  @override
  State<ProductEditPage> createState() => _ProductEditPageState();
}

class _ProductEditPageState extends State<ProductEditPage> {
  final _name = TextEditingController();
  final _sku = TextEditingController();
  final _barcode = TextEditingController();
  final _unit = TextEditingController();
  final _stock = TextEditingController(text: '0');
  String _imageName = '';
  int? _catId;
  int? _warehouseId; // 无规格时的所选仓库
  List<Map<String, Object?>> _cats = [];
  List<Map<String, Object?>> _levels = [];
  List<Map<String, Object?>> _warehouses = [];
  final List<_SkuRow> _skuRows = [];
  Map<int, double> _owedBySku = {};
  bool _skusLoaded = false;
  bool _saving = false;
  final Map<int, TextEditingController> _priceCtrls = {};

  bool get _isNew => widget.product == null;

  @override
  void initState() {
    super.initState();
    final pr = widget.product;
    if (pr != null) {
      _name.text = asStr(pr['name']);
      _sku.text = asStr(pr['sku']);
      _barcode.text = asStr(pr['barcode']);
      _unit.text = asStr(pr['unit']);
      _stock.text = fmtQty(asDouble(pr['stock']));
      _imageName = asStr(pr['image_path']);
      _catId = pr['category_id'] == null ? null : asInt(pr['category_id']);
      _warehouseId =
          pr['warehouse_id'] == null ? null : asInt(pr['warehouse_id']);
    }
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final cats = await DB.q('categories', where: 'kind=?', whereArgs: ['product']);
    final levels = await DB.priceLevels();
    final warehouses = await DB.warehouses();
    Map<int, int> prices = {};
    if (!_isNew) prices = await DB.productPrices(asInt(widget.product!['id']));
    // 规格行只在首次加载时从库里展开（之后增删档位/仓库刷新不能冲掉未保存编辑）
    // 新增商品默认仓库：优先按设置页存的仓库 id 预选（仓库改名后
    // 名称键可能滞后，只按名称会预选失效），id 对不上再按名称认领。
    if (_isNew && _warehouseId == null && !_skusLoaded) {
      final defId =
          int.tryParse((await DB.setting('default_warehouse_id') ?? '').trim());
      final defName = (await DB.setting('default_warehouse') ?? '').trim();
      for (final w in warehouses) {
        if (defId != null && asInt(w['id']) == defId) {
          _warehouseId = defId;
        }
      }
      if (_warehouseId == null) {
        for (final w in warehouses) {
          if (asStr(w['name']) == defName) _warehouseId = asInt(w['id']);
        }
      }
    }
    List<_SkuRow>? skuRows;
    Map<int, double> owedBySku = _owedBySku;
    if (!_skusLoaded) {
      owedBySku = await DB.skuOwedQty();
      skuRows = [];
      if (!_isNew) {
        final pid = asInt(widget.product!['id']);
        final stockRows = await DB.skuStockRows(pid);
        for (final s in await DB.productSkus(pid)) {
          final sid = asInt(s['id']);
          final mine =
              stockRows.where((r) => asInt(r['sku_id']) == sid).toList();
          if (mine.isEmpty) {
            skuRows.add(_newSkuRow(s, _warehouseId, 0));
          } else {
            for (final r in mine) {
              final wid = asInt(r['warehouse_id']);
              skuRows.add(
                  _newSkuRow(s, wid == 0 ? null : wid, asDouble(r['qty'])));
            }
          }
        }
        // 无规格商品：仓库选择以分仓行为准（缓存 warehouse_id 可能滞后）
        if (skuRows.isEmpty) {
          final plain =
              stockRows.where((r) => asInt(r['sku_id']) == 0).toList();
          if (plain.isNotEmpty) {
            final wid = asInt(plain.first['warehouse_id']);
            _warehouseId = wid == 0 ? null : wid;
          }
        }
      }
    }
    if (!mounted) {
      if (skuRows != null) {
        for (final r in skuRows) {
          r.dispose();
        }
      }
      return;
    }
    setState(() {
      _cats = cats;
      _warehouses = warehouses;
      _syncLevels(levels, prices);
      final rowsToAdd = skuRows;
      if (rowsToAdd != null) {
        _skuRows.addAll(rowsToAdd);
        _owedBySku = owedBySku;
        _skusLoaded = true;
      }
    });
  }

  _SkuRow _newSkuRow(
      Map<String, Object?> sku, int? warehouseId, double qty) {
    final row = _SkuRow(skuId: asInt(sku['id']), warehouseId: warehouseId);
    row.name.text = asStr(sku['name']);
    row.qty.text = fmtQty(qty);
    row.price.text =
        sku['price_cents'] == null ? '' : moneyText(asInt(sku['price_cents']));
    return row;
  }

  double get _skuTotalQty =>
      _skuRows.fold<double>(0, (s, r) => s + parseQty(r.qty.text));

  /// 新增一行规格：第一行承接当前总库存与所选仓库，后续行库存 0。
  void _addSkuRow() {
    final row = _SkuRow(warehouseId: _warehouseId);
    if (_skuRows.isEmpty) row.qty.text = _stock.text;
    setState(() => _skuRows.add(row));
  }

  /// 删除一行规格：删到最后一行时把其库存/仓库还给无规格库存行，总量不丢。
  void _removeSkuRow(_SkuRow row) {
    setState(() {
      if (_skuRows.length == 1) {
        _stock.text = fmtQty(parseQty(row.qty.text));
        _warehouseId = row.warehouseId;
      }
      _skuRows.remove(row);
    });
    row.dispose();
  }

  /// 页内新增仓库（与仓库管理页同一张 warehouses 表），建完选中。
  Future<int?> _addWarehouse() async {
    final name = await inputDialog(context, '新增仓库', hint: '如：主仓 / 门店仓');
    if (name == null || name.trim().isEmpty) return null;
    final id = await DB.addWarehouse(name.trim());
    final warehouses = await DB.warehouses();
    if (mounted) setState(() => _warehouses = warehouses);
    return id;
  }

  /// 仓库下拉（未分仓 + 全部仓库 + 新增按钮）。value 不在列表时按未分仓显示。
  Widget _warehousePicker(int? value, ValueChanged<int?> onChanged) {
    final valid =
        _warehouses.any((w) => asInt(w['id']) == value) ? value : null;
    return Row(children: [
      Expanded(
        child: DropdownButton<int?>(
          value: valid,
          isExpanded: true,
          underline: const SizedBox(),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('未分仓')),
            for (final w in _warehouses)
              DropdownMenuItem<int?>(
                  value: asInt(w['id']), child: Text(asStr(w['name']))),
          ],
          onChanged: onChanged,
        ),
      ),
      IconButton(
        icon: Icon(Icons.add_circle_outline, color: kOrange, size: 26),
        tooltip: '新增仓库',
        onPressed: () async {
          final id = await _addWarehouse();
          if (id != null) onChanged(id);
        },
      ),
    ]);
  }

  /// 同步价格档位行：保留已输入未保存的价格，新档位建输入框，
  /// 已删除档位移除并释放其输入框（保存时不再写入该档）。
  void _syncLevels(List<Map<String, Object?>> levels,
      [Map<int, int> prices = const {}]) {
    final ids = {for (final l in levels) asInt(l['id'])};
    for (final id in _priceCtrls.keys.where((id) => !ids.contains(id)).toList()) {
      _priceCtrls.remove(id)?.dispose();
    }
    _levels = levels;
    for (final l in levels) {
      final id = asInt(l['id']);
      _priceCtrls.putIfAbsent(
          id, () => TextEditingController(text: moneyText(prices[id] ?? 0)));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _sku.dispose();
    _barcode.dispose();
    _unit.dispose();
    _stock.dispose();
    for (final r in _skuRows) {
      r.dispose();
    }
    for (final c in _priceCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册选择'),
            onTap: () => Navigator.pop(c, ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍照'),
            onTap: () => Navigator.pop(c, ImageSource.camera),
          ),
        ]),
      ),
    );
    if (source == null) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 70, // 压缩
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked == null) return;
      final name = await Files.saveImage(picked.path);
      if (!mounted) return;
      setState(() => _imageName = name);
    } catch (_) {
      // 无相机/相册权限等：提示而不是无声失败或抛错
      if (mounted) toast(context, '无法打开相机或相册，请检查系统权限后重试');
    }
  }

  Future<void> _addCategory() async {
    final name = await inputDialog(context, '新增类别', hint: '类别名称');
    if (name == null || name.trim().isEmpty) return;
    final id = await DB.insert(
        'categories', {'name': name.trim(), 'kind': 'product'});
    await _loadMeta();
    if (mounted) setState(() => _catId = id);
  }

  /// 在本页新增价格档位（与价格档位管理页同一张 price_levels 表）：
  /// 新档位立刻出现在下方价格行，可直接填价随商品一起保存。
  Future<void> _addPriceLevel() async {
    final name = await inputDialog(context, '新增价格档位', hint: '如：代理价');
    if (name == null || name.trim().isEmpty) return;
    final trimmed = name.trim();
    if (_levels.any((l) => asStr(l['name']) == trimmed)) {
      if (mounted) toast(context, '已有同名价格档位');
      return;
    }
    var sort = 0;
    for (final l in _levels) {
      if (asInt(l['sort']) >= sort) sort = asInt(l['sort']) + 1;
    }
    await DB.insert(
        'price_levels', {'name': trimmed, 'sort': sort, 'is_cost': 0});
    await _loadMeta();
  }

  /// 删除价格档位：进货成本不可删（与价格档位管理页规则一致）；
  /// 复用 DB.deletePriceLevel，清各商品该档价格与客户默认档引用，
  /// 历史订单存的是成交价快照，不受影响。
  Future<void> _deletePriceLevel(Map<String, Object?> level) async {
    if (asInt(level['is_cost']) == 1) return;
    // 至少保留一个售价档，否则开单无价可选、价格下拉为空。
    if (_levels.where((l) => asInt(l['is_cost']) == 0).length <= 1) {
      toast(context, '至少保留一个价格档位，不能删除最后一个');
      return;
    }
    if (!await confirm(context, '删除档位',
        '删除「${asStr(level['name'])}」后，各商品该档价格与客户默认档引用会被清除，历史订单价格不受影响。确定吗？')) {
      return;
    }
    await DB.deletePriceLevel(asInt(level['id']));
    await _loadMeta();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_name.text.trim().isEmpty) {
      toast(context, '请填写商品名称');
      return;
    }
    final prices = <int, int>{};
    for (final e in _priceCtrls.entries) {
      final v = parseMoney(e.value.text);
      if (v == null || v < 0) {
        toast(context, '价格填写不正确');
        return;
      }
      prices[e.key] = v;
    }
    // 规格行校验：名称必填；价格覆盖可空（跟随档位价）；
    // 同名规格（多仓多行）价格覆盖必须一致。
    final drafts = <ProductSkuDraft>[];
    final priceByName = <String, int?>{};
    for (final r in _skuRows) {
      final name = r.name.text.trim();
      if (name.isEmpty) {
        toast(context, '请填写规格名称，如：白色-S');
        return;
      }
      int? override;
      if (r.price.text.trim().isNotEmpty) {
        override = parseMoney(r.price.text);
        if (override == null || override < 0) {
          toast(context, '规格「$name」价格填写不正确');
          return;
        }
      }
      if (priceByName.containsKey(name) &&
          priceByName[name] != null &&
          override != null &&
          priceByName[name] != override) {
        toast(context, '规格「$name」在各仓库的价格覆盖不一致');
        return;
      }
      priceByName[name] = priceByName[name] ?? override;
      drafts.add(ProductSkuDraft(
        id: r.skuId,
        name: name,
        qty: parseQty(r.qty.text),
        priceCents: override,
        warehouseId: r.warehouseId,
      ));
    }
    _saving = true;
    try {
    // 单事务保存：商品 + 价格档位 + 多规格 + 分仓存量 + 库存变动记录。
    // 有规格时库存=规格合计；无规格用库存字段+所选仓库。
    await DB.saveProduct(
      id: _isNew ? null : asInt(widget.product!['id']),
      name: _name.text.trim(),
      sku: _sku.text.trim(),
      categoryId: _catId,
      barcode: _barcode.text.trim(),
      unit: _unit.text.trim(),
      imagePath: _imageName,
      warehouseId: _warehouseId,
      stockQty: parseQty(_stock.text),
      prices: prices,
      skus: drafts,
    );
    } catch (_) {
      _saving = false;
      if (mounted) toast(context, '保存失败，请重试');
      return;
    }
    _saving = false;
    if (!mounted) return;
    toast(context, '已保存');
    Navigator.pop(context);
  }

  /// 一行规格分仓编辑：规格名（欠货只读提示）/ 仓库 / 库存 / 价格覆盖。
  Widget _skuRowWidget(_SkuRow row) {
    final owed = row.skuId == null ? 0.0 : (_owedBySku[row.skuId] ?? 0);
    return Container(
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kDivider))),
      padding: const EdgeInsets.fromLTRB(16, 2, 4, 6),
      child: Column(children: [
        Row(children: [
          Expanded(
              child: plainField(row.name, hint: '规格名，如：白色-S')),
          if (owed != 0)
            Text('欠货:${fmtQty(owed)}',
                style: TextStyle(color: kOrangeDark, fontSize: 13)),
          IconButton(
            icon: const Icon(Icons.delete_outline,
                size: 20, color: Colors.black38),
            tooltip: '删除规格',
            onPressed: () => _removeSkuRow(row),
          ),
        ]),
        Row(children: [
          SizedBox(
              width: 44,
              child: Text('仓库', style: TextStyle(color: kSubInk, fontSize: 14))),
          Expanded(
            child: _warehousePicker(row.warehouseId, (v) {
              setState(() => row.warehouseId = v);
            }),
          ),
        ]),
        Row(children: [
          SizedBox(
              width: 44,
              child: Text('库存', style: TextStyle(color: kSubInk, fontSize: 14))),
          Expanded(
            child: plainField(row.qty,
                hint: '0',
                keyboard: moneyKeyboard,
                onChanged: (_) => setState(() {})),
          ),
          SizedBox(
              width: 64,
              child: Text('价格覆盖',
                  style: TextStyle(color: kSubInk, fontSize: 14))),
          Expanded(
            child: plainField(row.price,
                hint: '空=跟随档位价', keyboard: moneyKeyboard),
          ),
          const SizedBox(width: 44),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar('商品明细', actions: [
        TextButton(
          onPressed: _save,
          child: Text('保存',
              style: TextStyle(color: uiPalette.appBarFg, fontSize: 16)),
        ),
      ]),
      body: ListView(children: [
        InkWell(
          onTap: _pickImage,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ThumbImage(_imageName, size: 64),
              ),
              const SizedBox(width: 12),
              Text('上传照片', style: TextStyle(color: kOrangeDark, fontSize: 15)),
            ]),
          ),
        ),
        greyBand(),
        formRow('商品名称', plainField(_name, hint: '请输入商品名称')),
        formRow('商品货号', plainField(_sku, hint: '请输入商品货号')),
        formRow(
          '商品类别',
          Row(children: [
            Expanded(
              child: DropdownButton<int?>(
                value: _cats.any((c) => asInt(c['id']) == _catId) ? _catId : null,
                isExpanded: true,
                underline: const SizedBox(),
                hint: const Text('请选择类别'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('未分类')),
                  for (final c in _cats)
                    DropdownMenuItem<int?>(
                        value: asInt(c['id']), child: Text(asStr(c['name']))),
                ],
                onChanged: (v) => setState(() => _catId = v),
              ),
            ),
            IconButton(
                icon: Icon(Icons.add_circle_outline, color: kOrange, size: 26),
                onPressed: _addCategory),
          ]),
        ),
        Container(
          width: double.infinity,
          color: kGreyBand,
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(children: [
            const Text('价格档位',
                style: TextStyle(color: Colors.black54, fontSize: 13)),
            const Spacer(),
            TextButton.icon(
              onPressed: _addPriceLevel,
              icon: Icon(Icons.add_circle_outline,
                  size: 18, color: kOrange),
              label: Text('添加档位',
                  style: TextStyle(color: kOrangeDark, fontSize: 13)),
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            ),
          ]),
        ),
        for (final l in _levels)
          formRow(
            asStr(l['name']),
            Row(children: [
              Expanded(
                child: plainField(
                    _priceCtrls[asInt(l['id'])] ?? TextEditingController(),
                    hint: '0.00',
                    keyboard: moneyKeyboard),
              ),
              if (asInt(l['is_cost']) != 1)
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: 20, color: Colors.black38),
                  tooltip: '删除档位',
                  onPressed: () => _deletePriceLevel(l),
                ),
            ]),
          ),
        greyBand(),
        formRow('商品条码', plainField(_barcode, hint: '手动输入商品条码')),
        formRow('单位', plainField(_unit, hint: '如：件 / 袋 / 箱')),
        Container(
          width: double.infinity,
          color: kGreyBand,
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(children: [
            const Text('多规格 / 分仓库存',
                style: TextStyle(color: Colors.black54, fontSize: 13)),
            const Spacer(),
            TextButton.icon(
              onPressed: _addSkuRow,
              icon: Icon(Icons.add_circle_outline,
                  size: 18, color: kOrange),
              label: Text('添加规格',
                  style: TextStyle(color: kOrangeDark, fontSize: 13)),
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            ),
          ]),
        ),
        if (_skuRows.isEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Text('未设规格：按下方库存与仓库记账。点「添加规格」可拆分颜色/尺码等规格，各规格单独记库存与价格。',
                style: TextStyle(color: kSubInk, fontSize: 13)),
          ),
          formRow(
              '仓库',
              _warehousePicker(_warehouseId, (v) {
                setState(() => _warehouseId = v);
              })),
          formRow(_isNew ? '初始化库存' : '当前库存',
              plainField(_stock, hint: '0', keyboard: moneyKeyboard)),
        ] else ...[
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Text('同一规格放多个仓库：再添加一行，名称相同、选不同仓库。价格覆盖留空则跟随上方价格档位。',
                style: TextStyle(color: kSubInk, fontSize: 13)),
          ),
          for (final row in _skuRows) _skuRowWidget(row),
          formRow(
            '合计库存',
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(fmtQty(_skuTotalQty),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
        const SizedBox(height: 24),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kOrange,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6)),
              ),
              onPressed: _save,
              child: const Text('保存', style: TextStyle(fontSize: 16)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分类管理（商品类别 / 客户分类 / 供应商分类）
class CategoryManagePage extends StatefulWidget {
  final String kind; // product / customer / supplier
  final String title;
  const CategoryManagePage({super.key, required this.kind, required this.title});
  @override
  State<CategoryManagePage> createState() => _CategoryManagePageState();
}

class _CategoryManagePageState extends State<CategoryManagePage> {
  List<Map<String, Object?>> _cats = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cats = await DB.q('categories',
        where: 'kind=?', whereArgs: [widget.kind], order: 'id ASC');
    if (mounted) setState(() => _cats = cats);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar(widget.title, actions: [
        IconButton(
          icon: const Icon(Icons.add),
          onPressed: () async {
            final name = await inputDialog(context, '新增分类', hint: '分类名称');
            if (name == null || name.trim().isEmpty) return;
            await DB.insert(
                'categories', {'name': name.trim(), 'kind': widget.kind});
            _load();
          },
        ),
      ]),
      body: _cats.isEmpty
          ? const Center(child: Text('暂无分类'))
          : ListView.separated(
              itemCount: _cats.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (c, i) {
                final cat = _cats[i];
                return ListTile(
                  title: Text(asStr(cat['name'])),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final name = await inputDialog(context, '改名',
                            initial: asStr(cat['name']));
                        if (name == null || name.trim().isEmpty) return;
                        await DB.update('categories', {'name': name.trim()},
                            asInt(cat['id']));
                        _load();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(
                            context, '删除分类', '确定删除「${asStr(cat['name'])}」吗？')) {
                          await DB.delete('categories', asInt(cat['id']));
                          _load();
                        }
                      },
                    ),
                  ]),
                );
              },
            ),
    );
  }
}

/// 价格档位管理：新增 / 改名 / 删除（进货成本不可删）
class PriceLevelPage extends StatefulWidget {
  const PriceLevelPage({super.key});
  @override
  State<PriceLevelPage> createState() => _PriceLevelPageState();
}

class _PriceLevelPageState extends State<PriceLevelPage> {
  List<Map<String, Object?>> _levels = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final levels = await DB.priceLevels();
    if (mounted) setState(() => _levels = levels);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar('价格档位管理', actions: [
        IconButton(
          icon: const Icon(Icons.add),
          onPressed: () async {
            final name = await inputDialog(context, '新增价格档位', hint: '如：代理价');
            if (name == null || name.trim().isEmpty) return;
            // 同名档位会让开单选价与表格导入导出按名匹配时分不清，禁止重名。
            if (_levels.any((e) => asStr(e['name']) == name.trim())) {
              if (context.mounted) toast(context, '已有同名价格档位');
              return;
            }
            var sort = 0;
            for (final e in _levels) {
              if (asInt(e['sort']) >= sort) sort = asInt(e['sort']) + 1;
            }
            await DB.insert('price_levels',
                {'name': name.trim(), 'sort': sort, 'is_cost': 0});
            _load();
          },
        ),
      ]),
      body: ListView.separated(
        itemCount: _levels.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (c, i) {
          final l = _levels[i];
          final isCost = asInt(l['is_cost']) == 1;
          return ListTile(
            title: Text(asStr(l['name'])),
            subtitle: isCost ? const Text('进货成本档，不可删除') : null,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final name =
                      await inputDialog(context, '改名', initial: asStr(l['name']));
                  if (name == null || name.trim().isEmpty) return;
                  if (_levels.any((e) =>
                      asInt(e['id']) != asInt(l['id']) &&
                      asStr(e['name']) == name.trim())) {
                    if (context.mounted) toast(context, '已有同名价格档位');
                    return;
                  }
                  await DB.update(
                      'price_levels', {'name': name.trim()}, asInt(l['id']));
                  _load();
                },
              ),
              if (!isCost)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    // 至少保留一个售价档，否则开单无价可选。
                    if (_levels
                            .where((e) => asInt(e['is_cost']) == 0)
                            .length <=
                        1) {
                      toast(context, '至少保留一个价格档位，不能删除最后一个');
                      return;
                    }
                    if (await confirm(context, '删除档位',
                        '删除「${asStr(l['name'])}」后，各商品该档价格与客户默认档引用会被清除，历史订单价格不受影响。确定吗？')) {
                      await DB.deletePriceLevel(asInt(l['id']));
                      _load();
                    }
                  },
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// 仓库管理：增删改仓库，看各仓存量。删仓时存量移到未分仓，总库存不变。
class WarehouseManagePage extends StatefulWidget {
  const WarehouseManagePage({super.key});
  @override
  State<WarehouseManagePage> createState() => _WarehouseManagePageState();
}

class _WarehouseManagePageState extends State<WarehouseManagePage> {
  List<Map<String, Object?>> _warehouses = [];
  Map<int, ({double qty, int productCount})> _totals = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final warehouses = await DB.warehouses();
    final totals = await DB.warehouseStockTotals();
    if (!mounted) return;
    setState(() {
      _warehouses = warehouses;
      _totals = totals;
    });
  }

  String _subtitle(int warehouseId, String remark) {
    final t = _totals[warehouseId];
    final stock = t == null
        ? '库存 0'
        : '库存 ${fmtQty(t.qty)} · ${t.productCount} 种商品';
    return remark.isEmpty ? stock : '$remark · $stock';
  }

  Future<void> _add() async {
    final r = await showDialog<({String name, String remark})>(
      context: context,
      builder: (_) => const _WarehouseEditDialog(title: '新增仓库'),
    );
    if (r == null || r.name.trim().isEmpty) return;
    if (_warehouses.any((w) => asStr(w['name']) == r.name.trim())) {
      if (mounted) toast(context, '已有同名仓库');
      return;
    }
    await DB.addWarehouse(r.name.trim(), remark: r.remark);
    _load();
  }

  Future<void> _edit(Map<String, Object?> w) async {
    final r = await showDialog<({String name, String remark})>(
      context: context,
      builder: (_) => _WarehouseEditDialog(
        title: '编辑仓库',
        initialName: asStr(w['name']),
        initialRemark: asStr(w['remark']),
      ),
    );
    if (r == null || r.name.trim().isEmpty) return;
    final id = asInt(w['id']);
    if (_warehouses
        .any((e) => asInt(e['id']) != id && asStr(e['name']) == r.name.trim())) {
      if (mounted) toast(context, '已有同名仓库');
      return;
    }
    await DB.renameWarehouse(id, r.name.trim(), remark: r.remark);
    _load();
  }

  Future<void> _delete(Map<String, Object?> w) async {
    final id = asInt(w['id']);
    final t = _totals[id];
    final qtyText = t == null ? '0' : fmtQty(t.qty);
    if (!await confirm(context, '删除仓库',
        '删除「${asStr(w['name'])}」后，该仓库存 $qtyText 将移到未分仓，总库存不变。确定吗？')) {
      return;
    }
    await DB.deleteWarehouse(id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final unassigned = _totals[0];
    final showUnassigned =
        unassigned != null && (unassigned.qty != 0 || unassigned.productCount > 0);
    return Scaffold(
      appBar: orangeAppBar('仓库管理', actions: [
        IconButton(icon: const Icon(Icons.add), onPressed: _add),
      ]),
      body: _warehouses.isEmpty && !showUnassigned
          ? const Center(child: Text('暂无仓库，点右上角 + 新增'))
          : ListView.separated(
              itemCount: _warehouses.length + (showUnassigned ? 1 : 0),
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (c, i) {
                if (showUnassigned && i == _warehouses.length) {
                  return ListTile(
                    leading: Icon(Icons.inventory_2_outlined,
                        color: kSubInk),
                    title: const Text('未分仓'),
                    subtitle: Text(_subtitle(0, '未指定仓库的存量')),
                  );
                }
                final w = _warehouses[i];
                return ListTile(
                  leading:
                      Icon(Icons.warehouse_outlined, color: kOrange),
                  title: Text(asStr(w['name'])),
                  subtitle:
                      Text(_subtitle(asInt(w['id']), asStr(w['remark']))),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _edit(w),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(w),
                    ),
                  ]),
                );
              },
            ),
    );
  }
}

/// 仓库新增/编辑弹窗：名称 + 备注。
class _WarehouseEditDialog extends StatefulWidget {
  final String title;
  final String initialName;
  final String initialRemark;
  const _WarehouseEditDialog({
    required this.title,
    this.initialName = '',
    this.initialRemark = '',
  });
  @override
  State<_WarehouseEditDialog> createState() => _WarehouseEditDialogState();
}

class _WarehouseEditDialogState extends State<_WarehouseEditDialog> {
  late final _name = TextEditingController(text: widget.initialName);
  late final _remark = TextEditingController(text: widget.initialRemark);

  @override
  void dispose() {
    _name.dispose();
    _remark.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return AlertDialog(
      title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(hintText: '仓库名称，如：主仓'),
        ),
        TextField(
          controller: _remark,
          decoration: const InputDecoration(hintText: '备注（可选）'),
        ),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(
              context, (name: _name.text, remark: _remark.text)),
          child: Text('确定', style: TextStyle(color: kOrangeDark)),
        ),
      ],
    );
  }
}
