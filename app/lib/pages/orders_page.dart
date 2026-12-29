import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';
import 'products_page.dart';
import 'settings_page.dart';

/// 订单（原版布局）：左上齿轮设置、排序、销售单/备货清单切换、右上新建；
/// 按客户名/按商品名称双搜索、客户商品汇总；按时间/待处理订单/颜色标签筛选；
/// 订单卡：客户名日期、应收成本利润、商品图规格数量、未备货未收款未发货标签。

/// 收/付款（退货单为退款登记）：预填未结清金额，校验不超应收/应付，
/// 写回订单 paid_cents 并留一条关联本单的收付款记录（财务页可查，
/// partnerDebt/summary 对 order_id 非空记录不重复计，口径见 db.dart）。
Future<bool> collectOrder(BuildContext context, Map<String, Object?> o) async {
  final due = orderDueCents(o);
  final unpaid = due - asInt(o['paid_cents']);
  final kind = asStr(o['kind']);
  final isReturn =
      kind == OrderKind.saleReturn || kind == OrderKind.purchaseReturn;
  final label = isReturn
      ? '退款登记'
      : (OrderKind.isCustomerSide(kind) ? '收款' : '付款');
  if (unpaid <= 0) {
    toast(context, '本单已结清');
    return false;
  }
  final input = await inputDialog(context, label,
      hint: '金额（元），未结清 ${fmtMoney(unpaid)}',
      initial: moneyText(unpaid));
  if (input == null) return false;
  final amount = parseMoney(input);
  if (amount == null || amount <= 0) {
    if (context.mounted) toast(context, '金额不正确');
    return false;
  }
  if (amount > unpaid) {
    if (context.mounted) {
      toast(context, '金额超过未结清 ${fmtMoney(unpaid)}，请改小或先编辑订单');
    }
    return false;
  }
  await DB.update(
      'orders', {'paid_cents': asInt(o['paid_cents']) + amount}, asInt(o['id']));
  await DB.insert('payments', {
    'partner_id': o['partner_id'],
    'partner_name': asStr(o['partner_name']),
    'kind': OrderKind.isCustomerSide(kind) ? 'receive' : 'pay',
    'amount_cents': amount,
    'date': DateTime.now().millisecondsSinceEpoch,
    'remark': isReturn ? '$label·${OrderKind.label(kind)}#${asInt(o['id'])}' : '',
    'order_id': asInt(o['id']),
  });
  return true;
}

Future<void> toggleOrderFlag(Map<String, Object?> o, String field) async {
  final next = asInt(o[field]) == 0 ? 1 : 0;
  await DB.update('orders', {field: next}, asInt(o['id']));
}

/// 卡片金额标签：销售应收、进货应付、退货应退。
String dueLabel(String kind) {
  switch (kind) {
    case OrderKind.sale:
      return '应收';
    case OrderKind.purchase:
      return '应付';
    default:
      return '应退';
  }
}

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  List<Map<String, Object?>> _items = [];
  Map<int, List<Map<String, Object?>>> _details = {};
  String _partnerKeyword = '';
  String _productKeyword = '';
  bool _stocking = false; // 备货清单视图
  bool _pendingOnly = false; // 待处理订单
  String _colorTag = ''; // 颜色标签筛选，空=全部
  DateTime? _from;
  DateTime? _to;
  String _order = 'date DESC, id DESC';
  bool _grid = false;
  bool _showCostProfit = true;

  static const _colors = ['红', '橙', '黄', '绿', '蓝', '紫'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _showCostProfit = (await DB.setting('show_cost_profit') ?? '1') == '1';
    // 顶栏只留销售单/备货清单并列切换（原版）；进货/团购/退货从右上「+」开单，
    // 已开单据在客户/供应商详情与统计中可查。
    var items = await DB.orders(
      kinds: [OrderKind.sale],
      partnerKeyword: _partnerKeyword,
      productKeyword: _productKeyword,
      fromMs: _from == null ? null : startOfDay(_from!),
      toMs: _to == null ? null : endOfDay(_to!),
      order: _order,
    );
    if (_stocking) {
      items = items
          .where((o) =>
              o['kind'] == OrderKind.sale && asInt(o['prepared']) == 0)
          .toList();
    }
    if (_pendingOnly) {
      items = items.where(_isPending).toList();
    }
    if (_colorTag.isNotEmpty) {
      items = items.where((o) => asStr(o['color_tag']) == _colorTag).toList();
    }
    final details =
        await DB.orderItemsFor(items.map((o) => asInt(o['id'])).toList());
    if (!mounted) return;
    setState(() {
      _items = items;
      _details = details;
    });
  }

  bool _isPending(Map<String, Object?> o) {
    final unpaid = orderDueCents(o) - asInt(o['paid_cents']) > 0;
    if (o['kind'] == OrderKind.sale) {
      return asInt(o['prepared']) == 0 || asInt(o['shipped']) == 0 || unpaid;
    }
    return unpaid;
  }

  Future<void> _newOrder(String kind, {String initialTag = ''}) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                OrderEditPage(kind: kind, initialTag: initialTag)));
    _load();
  }

  Future<void> _openSettings() async {
    await Navigator.push(context,
        MaterialPageRoute(
            builder: (_) => const DisplaySettingsPage(module: 'orders')));
    _load();
  }

  int _costOf(Map<String, Object?> o) => (_details[asInt(o['id'])] ?? [])
      .fold(0, (s, it) => s + (asDouble(it['qty']) * asInt(it['cost_cents'])).round());

  String _shortDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final year = d.year == DateTime.now().year ? '' : '${d.year}年';
    return '$year${d.month}月${d.day}号';
  }

  Future<void> _toggleFlag(Map<String, Object?> o, String field) async {
    await toggleOrderFlag(o, field);
    _load();
  }

  Future<void> _collect(Map<String, Object?> o) async {
    if (await collectOrder(context, o)) _load();
  }

  Future<void> _setColor(Map<String, Object?> o) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
              title: Text('颜色标签',
                  style: TextStyle(fontWeight: FontWeight.w600))),
          ListTile(
              title: const Text('无标签'),
              onTap: () => Navigator.pop(c, '')),
          for (final color in _colors)
            ListTile(
              leading: Icon(Icons.circle, color: _colorOf(color)),
              title: Text('$color色标签'),
              onTap: () => Navigator.pop(c, color),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    await DB.update('orders', {'color_tag': picked}, asInt(o['id']));
    _load();
  }

  Color _colorOf(String name) {
    switch (name) {
      case '红':
        return Colors.red;
      case '橙':
        return kOrange;
      case '黄':
        return const Color(0xFFF2C200);
      case '绿':
        return Colors.green;
      case '蓝':
        return Colors.blue;
      case '紫':
        return Colors.purple;
      default:
        return Colors.grey;
    }
  }

  Future<void> _moreMenu(Map<String, Object?> o) async {
    final isSale = o['kind'] == OrderKind.sale;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: const Text('查看详情'),
              onTap: () => Navigator.pop(c, 'detail')),
          ListTile(
              title: const Text('编辑订单'),
              onTap: () => Navigator.pop(c, 'edit')),
          if (isSale)
            ListTile(
                title: Text(asInt(o['prepared']) == 0 ? '标记已备货' : '标记未备货'),
                onTap: () => Navigator.pop(c, 'prepared')),
          if (isSale)
            ListTile(
                title: Text(asInt(o['shipped']) == 0 ? '标记已发货' : '标记未发货'),
                onTap: () => Navigator.pop(c, 'shipped')),
          ListTile(
              title: Text((o['kind'] == OrderKind.saleReturn ||
                      o['kind'] == OrderKind.purchaseReturn)
                  ? '退款登记'
                  : (OrderKind.isCustomerSide(asStr(o['kind']))
                      ? '收款'
                      : '付款')),
              onTap: () => Navigator.pop(c, 'collect')),
          ListTile(
              title: const Text('颜色标签'),
              onTap: () => Navigator.pop(c, 'color')),
          if (o['kind'] == OrderKind.sale || o['kind'] == OrderKind.purchase)
            ListTile(
                title: const Text('退货'),
                onTap: () => Navigator.pop(c, 'return')),
          ListTile(
              title: const Text('删除订单', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'detail':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => OrderDetailPage(order: o)));
        _load();
        break;
      case 'edit':
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    OrderEditPage(kind: asStr(o['kind']), order: o)));
        _load();
        break;
      case 'prepared':
        await _toggleFlag(o, 'prepared');
        break;
      case 'shipped':
        await _toggleFlag(o, 'shipped');
        break;
      case 'collect':
        await _collect(o);
        break;
      case 'color':
        await _setColor(o);
        break;
      case 'return':
        final items = await DB.orderItems(asInt(o['id']));
        if (!mounted) return;
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => OrderEditPage(
                      kind: o['kind'] == OrderKind.sale
                          ? OrderKind.saleReturn
                          : OrderKind.purchaseReturn,
                      prefillItems: items
                          .map((it) => OrderItemDraft(
                                productId: it['product_id'] == null
                                    ? null
                                    : asInt(it['product_id']),
                                productName: asStr(it['product_name']),
                                sku: asStr(it['sku']),
                                imagePath: asStr(it['image_path']),
                                qty: asDouble(it['qty']),
                                priceCents: asInt(it['price_cents']),
                                costCents: asInt(it['cost_cents']),
                                skuId: it['sku_id'] == null
                                    ? null
                                    : asInt(it['sku_id']),
                                specName: asStr(it['spec_name']),
                                isGift: asInt(it['is_gift']) != 0,
                              ))
                          .toList(),
                      prefillPartnerId: o['partner_id'] == null
                          ? null
                          : asInt(o['partner_id']),
                      prefillPartnerName: asStr(o['partner_name']),
                    )));
        _load();
        break;
      case 'delete':
        if (await confirm(context, '删除订单', '删除后库存与欠款将自动回滚。确定吗？')) {
          await DB.deleteOrder(asInt(o['id']));
          _load();
        }
        break;
    }
  }

  Widget _statusChip(String text, bool done, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: done ? const Color(0xFFE3F4E5) : const Color(0xFFE8EAF0),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 14, color: done ? Colors.green : kInk)),
      ),
    );
  }

  Widget _orderCard(Map<String, Object?> o, {bool compact = false}) {
    final due = orderDueCents(o);
    final cost = _costOf(o);
    final profit = orderGoodsCents(o) - cost;
    final unpaid = due - asInt(o['paid_cents']);
    final isSale = o['kind'] == OrderKind.sale;
    final items = _details[asInt(o['id'])] ?? [];
    final name =
        asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name']);
    return whiteCard(
      onTap: () async {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => OrderDetailPage(order: o)));
        _load();
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(
            child: Text(name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: kInk)),
          ),
          const SizedBox(width: 8),
          Text(_shortDate(asInt(o['date'])),
              style: TextStyle(color: kSubInk, fontSize: 13)),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              textAlign: TextAlign.right,
              TextSpan(children: [
            TextSpan(
                text: '${dueLabel(asStr(o['kind']))} ',
                style: TextStyle(color: kSubInk, fontSize: 13)),
            TextSpan(
                text: fmtYuan(due),
                style: TextStyle(
                    color: kOrangeDark,
                    fontSize: 15,
                    fontWeight: FontWeight.w700)),
            if (_showCostProfit && !compact && OrderKind.isCustomerSide(asStr(o['kind']))) ...[
              TextSpan(
                  text: '  成本 ',
                  style: TextStyle(color: kSubInk, fontSize: 13)),
              TextSpan(
                  text: fmtYuan(cost),
                  style: TextStyle(
                      color: kSubInk,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
              TextSpan(
                  text: '  利润 ',
                  style: TextStyle(color: kSubInk, fontSize: 13)),
              TextSpan(
                  text: fmtYuan(profit),
                  style: TextStyle(
                      color: kSubInk,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
            ],
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        for (final it in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ThumbImage(asStr(it['image_path']), size: 38),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${asStr(it['product_name'])}${asStr(it['sku']).isEmpty ? '' : ' ${asStr(it['sku'])}'}${asInt(it['is_gift']) != 0 ? ' 【赠品】' : ''}  ×${fmtQty(asDouble(it['qty']))}',
                  style: TextStyle(fontSize: 15, color: kSubInk),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (isSale)
              _statusChip(asInt(o['prepared']) == 0 ? '未备货' : '已备货',
                  asInt(o['prepared']) != 0, () => _toggleFlag(o, 'prepared')),
            _statusChip(
                unpaid > 0
                    ? ((o['kind'] == OrderKind.saleReturn ||
                            o['kind'] == OrderKind.purchaseReturn)
                        ? '未退款'
                        : (OrderKind.isCustomerSide(asStr(o['kind']))
                            ? '未收款'
                            : '未付款'))
                    : ((o['kind'] == OrderKind.saleReturn ||
                            o['kind'] == OrderKind.purchaseReturn)
                        ? '已退款'
                        : (OrderKind.isCustomerSide(asStr(o['kind']))
                            ? '已收款'
                            : '已付款')),
                unpaid <= 0,
                () => _collect(o)),
            if (isSale)
              _statusChip(asInt(o['shipped']) == 0 ? '未发货' : '已发货',
                  asInt(o['shipped']) != 0, () => _toggleFlag(o, 'shipped')),
            InkWell(
              onTap: () => _moreMenu(o),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Text('更多 ···',
                    style: TextStyle(color: kSubInk, fontSize: 14)),
              ),
            ),
          ],
        ),
      ]),
    );
  }



  /// 左滑删除（确认弹窗，真实删除并回滚库存/欠款）+ 长按菜单（同「更多」）。
  Widget _swipeCard(Map<String, Object?> o, {bool compact = false}) {
    return Dismissible(
      key: ValueKey('order-${asInt(o['id'])}'),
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
      confirmDismiss: (_) =>
          confirm(context, '删除订单', '删除后库存与欠款将自动回滚。确定吗？'),
      onDismissed: (_) async {
        setState(() => _items.removeWhere((e) => e['id'] == o['id']));
        await DB.deleteOrder(asInt(o['id']));
        _load();
      },
      child: GestureDetector(
        onLongPress: () => _moreMenu(o),
        child: _orderCard(o, compact: compact),
      ),
    );
  }

  Widget _filterBox(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? kPaleOrange : kGreyBand,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(children: [
          Expanded(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 14,
                    color: active ? kOrangeDark : kSubInk)),
          ),
          Icon(Icons.search,
              size: 18, color: active ? kOrangeDark : Color(0xFF555555)),
        ]),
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
        leading: IconButton(
          icon: const Icon(Icons.settings, size: 26),
          tooltip: '设置',
          onPressed: _openSettings,
        ),
        titleWidget: Row(mainAxisSize: MainAxisSize.min, children: [
          PopupMenuButton<String>(
            tooltip: '排序',
            icon: Text('1↓',
                style: TextStyle(color: uiPalette.appBarFg, fontSize: 17, fontWeight: FontWeight.w700)),
            onSelected: (v) {
              setState(() => _order = v);
              _load();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'date DESC, id DESC', child: Text('按日期从新到旧')),
              PopupMenuItem(value: 'date ASC, id ASC', child: Text('按日期从旧到新')),
              PopupMenuItem(value: 'total_cents DESC', child: Text('按金额从高到低')),
              PopupMenuItem(value: 'total_cents ASC', child: Text('按金额从低到高')),
              PopupMenuItem(value: 'partner_name ASC, date DESC', child: Text('按客户名')),
            ],
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: () {
              if (!_stocking) return;
              setState(() => _stocking = false);
              _load();
            },
            child: Text('销售单',
                style: TextStyle(
                    color: _stocking
                        ? uiPalette.appBarFg.withOpacity(0.65)
                        : uiPalette.appBarFg,
                    fontSize: 19,
                    fontWeight:
                        _stocking ? FontWeight.w400 : FontWeight.w700)),
          ),
          const SizedBox(width: 14),
          InkWell(
            onTap: () {
              if (_stocking) return;
              setState(() => _stocking = true);
              _load();
            },
            child: Text('备货清单',
                style: TextStyle(
                    color: _stocking ? uiPalette.appBarFg : kSubInk,
                    fontSize: 16,
                    fontWeight:
                        _stocking ? FontWeight.w700 : FontWeight.w400)),
          ),
        ]),
        actions: [
          PopupMenuButton<String>(
            tooltip: '新建',
            icon: const Icon(Icons.add, size: 30),
            onSelected: (v) {
              if (v == 'group') {
                _newOrder(OrderKind.sale, initialTag: '团购');
              } else {
                _newOrder(v);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: OrderKind.sale, child: Text('新建销售单')),
              PopupMenuItem(value: OrderKind.purchase, child: Text('新建进货单')),
              PopupMenuItem(value: 'group', child: Text('团购开单')),
              PopupMenuItem(
                  value: OrderKind.saleReturn, child: Text('销售退货')),
              PopupMenuItem(
                  value: OrderKind.purchaseReturn, child: Text('进货退货')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Column(children: [
            Row(children: [
              Expanded(
                flex: 5,
                child: greySearchBox('按客户名搜索', (v) {
                  _partnerKeyword = v.trim();
                  _load();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: greySearchBox('按商品名称搜索', (v) {
                  _productKeyword = v.trim();
                  _load();
                }),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () async {
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const OrderSummaryPage()));
                  _load();
                },
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: kPaleOrange,
                      borderRadius: BorderRadius.circular(6)),
                  child: Text('客户/商品汇总 ›',
                      style: TextStyle(color: kOrangeDark, fontSize: 14)),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                flex: 3,
                child: _filterBox(
                    _from == null
                        ? '按时间'
                        : '${_shortDate(_from!.millisecondsSinceEpoch)}-${_shortDate(_to!.millisecondsSinceEpoch)}',
                    _from != null, () async {
                  final now = DateTime.now();
                  final picked = await showModalBottomSheet<String>(
                    context: context,
                    builder: (c) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const ListTile(
                            title: Text('按时间筛选',
                                style: TextStyle(fontWeight: FontWeight.w600))),
                        ListTile(
                            title: const Text('全部时间'),
                            trailing: _from == null
                                ? Icon(Icons.check, color: kOrangeDark)
                                : null,
                            onTap: () => Navigator.pop(c, 'all')),
                        ListTile(
                            title: const Text('今日'),
                            onTap: () => Navigator.pop(c, 'today')),
                        ListTile(
                            title: const Text('本月'),
                            onTap: () => Navigator.pop(c, 'month')),
                        ListTile(
                            title: const Text('本年'),
                            onTap: () => Navigator.pop(c, 'year')),
                        ListTile(
                            title: const Text('自定义范围…'),
                            onTap: () => Navigator.pop(c, 'custom')),
                      ]),
                    ),
                  );
                  if (!mounted || picked == null) return;
                  switch (picked) {
                    case 'all':
                      setState(() {
                        _from = null;
                        _to = null;
                      });
                      break;
                    case 'today':
                      setState(() {
                        _from = DateTime(now.year, now.month, now.day);
                        _to = now;
                      });
                      break;
                    case 'month':
                      setState(() {
                        _from = DateTime(now.year, now.month, 1);
                        _to = now;
                      });
                      break;
                    case 'year':
                      setState(() {
                        _from = DateTime(now.year, 1, 1);
                        _to = now;
                      });
                      break;
                    case 'custom':
                      final range = await showDateRangePicker(
                        context: context,
                        locale: const Locale('zh', 'CN'),
                        helpText: '选择时间范围',
                        cancelText: '取消',
                        confirmText: '确定',
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                        initialDateRange: _from == null
                            ? null
                            : DateTimeRange(start: _from!, end: _to!),
                      );
                      if (range == null) return;
                      setState(() {
                        _from = range.start;
                        _to = range.end;
                      });
                      break;
                  }
                  _load();
                })              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _filterBox('待处理订单', _pendingOnly, () {
                  setState(() => _pendingOnly = !_pendingOnly);
                  _load();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _filterBox(
                    _colorTag.isEmpty ? '颜色标签' : '$_colorTag色标签',
                    _colorTag.isNotEmpty, () async {
                  final picked = await showModalBottomSheet<String>(
                    context: context,
                    builder: (c) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const ListTile(
                            title: Text('按颜色标签筛选',
                                style:
                                    TextStyle(fontWeight: FontWeight.w600))),
                        ListTile(
                            title: const Text('全部'),
                            onTap: () => Navigator.pop(c, '')),
                        for (final color in _colors)
                          ListTile(
                            leading:
                                Icon(Icons.circle, color: _colorOf(color)),
                            title: Text('$color色标签'),
                            onTap: () => Navigator.pop(c, color),
                          ),
                      ]),
                    ),
                  );
                  if (picked != null) {
                    setState(() => _colorTag = picked);
                    _load();
                  }
                }),
              ),
              IconButton(
                icon: Icon(_grid ? Icons.view_list : Icons.grid_view,
                    color: kInk),
                tooltip: _grid ? '列表视图' : '网格视图',
                onPressed: () => setState(() => _grid = !_grid),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: _items.isEmpty
              ? emptyView(_stocking ? '暂无待备货订单' : '暂无订单',
                  icon: Icons.description_outlined)
              : _grid
                  ? GridView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2, childAspectRatio: 0.72),
                      itemCount: _items.length,
                      itemBuilder: (c, i) => SingleChildScrollView(
                          child: GestureDetector(
                              onLongPress: () => _moreMenu(_items[i]),
                              child: _orderCard(_items[i], compact: true))),
                    )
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

/// 客户/商品汇总：按客户或商品汇总销售单数、金额、欠款、利润（真实账目），
/// 可按今日/本月/本年/全部切换，点一行下钻该客户/商品的订单列表。
class OrderSummaryPage extends StatefulWidget {
  const OrderSummaryPage({super.key});
  @override
  State<OrderSummaryPage> createState() => _OrderSummaryPageState();
}

class _OrderSummaryPageState extends State<OrderSummaryPage> {
  int _tab = 0; // 0客户 1商品
  String _range = 'all'; // all/today/month/year
  List<({String name, int count, int amount, int unpaid, int profit, double qty})>
      _rows = [];

  (int?, int?) get _rangeMs {
    final now = DateTime.now();
    switch (_range) {
      case 'today':
        return (startOfDay(now), endOfDay(now));
      case 'month':
        return (startOfDay(DateTime(now.year, now.month, 1)), endOfDay(now));
      case 'year':
        return (startOfDay(DateTime(now.year, 1, 1)), endOfDay(now));
      default:
        return (null, null);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (fromMs, toMs) = _rangeMs;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: fromMs,
        toMs: toMs);
    final details =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    final map =
        <String, ({String name, int count, int amount, int unpaid, int profit, double qty})>{};
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.sale ? 1 : -1;
      final items = details[asInt(o['id'])] ?? [];
      if (_tab == 0) {
        final name =
            asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name']);
        final cost = items.fold(
            0,
            (s, it) =>
                s + (asDouble(it['qty']) * asInt(it['cost_cents'])).round());
        final cur = map[name] ??
            (name: name, count: 0, amount: 0, unpaid: 0, profit: 0, qty: 0.0);
        map[name] = (
          name: name,
          count: cur.count + sign,
          amount: cur.amount + sign * orderDueCents(o),
          unpaid: cur.unpaid +
              sign * (orderDueCents(o) - asInt(o['paid_cents'])),
          profit: cur.profit + sign * (orderGoodsCents(o) - cost),
          qty: cur.qty +
              sign * items.fold(0.0, (s, it) => s + asDouble(it['qty'])),
        );
      } else {
        for (final it in items) {
          final name = asStr(it['product_name']);
          final amount = (asDouble(it['qty']) * asInt(it['price_cents'])).round();
          final cost = (asDouble(it['qty']) * asInt(it['cost_cents'])).round();
          final cur = map[name] ??
              (name: name, count: 0, amount: 0, unpaid: 0, profit: 0, qty: 0.0);
          map[name] = (
            name: name,
            count: cur.count + sign,
            amount: cur.amount + sign * amount,
            unpaid: 0,
            profit: cur.profit + sign * (amount - cost),
            qty: cur.qty + sign * asDouble(it['qty']),
          );
        }
      }
    }
    final rows = map.values.toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
    if (mounted) setState(() => _rows = rows);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final totalAmount = _rows.fold(0, (s, r) => s + r.amount);
    final totalProfit = _rows.fold(0, (s, r) => s + r.profit);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('客户/商品汇总'),
      body: Column(children: [
        Container(
          color: Colors.white,
          child: Column(children: [
            tabRow(const ['客户汇总', '商品汇总'], _tab, (i) {
              setState(() => _tab = i);
              _load();
            }),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Row(children: [
                for (final e in const [
                  ('all', '全部'),
                  ('today', '今日'),
                  ('month', '本月'),
                  ('year', '本年'),
                ]) ...[
                  ChoiceChip(
                    label: Text(e.$2),
                    selected: _range == e.$1,
                    selectedColor: kOrange.withOpacity(0.25),
                    onSelected: (_) {
                      setState(() => _range = e.$1);
                      _load();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ]),
            ),
          ]),
        ),
        if (_rows.isNotEmpty)
          Container(
            width: double.infinity,
            color: kPaleOrange,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
                '合计 ${fmtYuan(totalAmount)} · 利润 ${fmtYuan(totalProfit)} · 点一行看订单',
                style: TextStyle(fontSize: 13, color: kOrangeDark)),
          ),
        Expanded(
          child: _rows.isEmpty
              ? emptyView('该区间暂无销售数据', icon: Icons.summarize_outlined)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: _rows.length,
                  itemBuilder: (c, i) {
                    final r = _rows[i];
                    final (fromMs, toMs) = _rangeMs;
                    return whiteCard(
                      onTap: () async {
                        await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => _SummaryOrdersPage(
                                      title: r.name,
                                      byProduct: _tab == 1,
                                      fromMs: fromMs,
                                      toMs: toMs,
                                    )));
                        _load();
                      },
                      child: Row(children: [
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.name,
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: kInk)),
                                const SizedBox(height: 4),
                                Text(
                                    _tab == 0
                                        ? '${r.count} 单 · 数量 ${fmtQty(r.qty)} · 欠款 ${fmtYuan(r.unpaid)}'
                                        : '数量 ${fmtQty(r.qty)}',
                                    style: TextStyle(
                                        color: kSubInk, fontSize: 13)),
                              ]),
                        ),
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(fmtYuan(r.amount),
                                  style: TextStyle(
                                      color: kOrangeDark,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700)),
                              Text('利润 ${fmtYuan(r.profit)}',
                                  style: TextStyle(
                                      color: kSubInk, fontSize: 13)),
                            ]),
                        const Icon(Icons.chevron_right, color: Colors.black26),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// 汇总下钻：某客户或某商品在区间内的销售/退货订单，点单进详情。
class _SummaryOrdersPage extends StatefulWidget {
  final String title;
  final bool byProduct;
  final int? fromMs;
  final int? toMs;
  const _SummaryOrdersPage(
      {required this.title,
      required this.byProduct,
      this.fromMs,
      this.toMs});
  @override
  State<_SummaryOrdersPage> createState() => _SummaryOrdersPageState();
}

class _SummaryOrdersPageState extends State<_SummaryOrdersPage> {
  List<Map<String, Object?>> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: widget.fromMs,
        toMs: widget.toMs);
    if (widget.byProduct) {
      final details =
          await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
      orders = orders
          .where((o) => (details[asInt(o['id'])] ?? const [])
              .any((it) => asStr(it['product_name']) == widget.title))
          .toList();
    } else {
      orders = orders.where((o) {
        final name =
            asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name']);
        return name == widget.title;
      }).toList();
    }
    if (mounted) setState(() => _orders = orders);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('${widget.title} · 订单'),
      body: _orders.isEmpty
          ? emptyView('暂无订单', icon: Icons.description_outlined)
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: _orders.length,
              itemBuilder: (c, i) {
                final o = _orders[i];
                final unpaid = orderDueCents(o) - asInt(o['paid_cents']);
                return whiteCard(
                  onTap: () async {
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => OrderDetailPage(order: o)));
                    _load();
                  },
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                '${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])} · ${asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name'])}',
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: kInk)),
                            const SizedBox(height: 3),
                            Text(
                                '${fmtDate(asInt(o['date']))}${unpaid > 0 ? ' · 未结清 ${fmtYuan(unpaid)}' : ' · 已结清'}',
                                style: TextStyle(
                                    color: kSubInk, fontSize: 13)),
                          ]),
                    ),
                    Text(fmtYuan(orderDueCents(o)),
                        style: TextStyle(
                            color: kOrangeDark,
                            fontSize: 16,
                            fontWeight: FontWeight.w700)),
                    const Icon(Icons.chevron_right, color: Colors.black26),
                  ]),
                );
              },
            ),
    );
  }
}

class OrderDetailPage extends StatefulWidget {
  final Map<String, Object?> order;
  const OrderDetailPage({super.key, required this.order});
  @override
  State<OrderDetailPage> createState() => _OrderDetailPageState();
}

class _OrderDetailPageState extends State<OrderDetailPage> {
  Map<String, Object?> _order = {};
  List<Map<String, Object?>> _items = [];

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    _load();
  }

  Future<void> _load() async {
    final rows =
        await DB.q('orders', where: 'id=?', whereArgs: [asInt(_order['id'])]);
    final items = await DB.orderItems(asInt(_order['id']));
    if (!mounted) return;
    setState(() {
      if (rows.isNotEmpty) _order = rows.first;
      _items = items;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final net = orderDueCents(_order);
    final unpaid = net - asInt(_order['paid_cents']);
    final kind = asStr(_order['kind']);
    final isCust = OrderKind.isCustomerSide(kind);
    return Scaffold(
      appBar: orangeAppBar('${OrderKind.label(kind)} #${asInt(_order['id'])}',
          actions: [
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            OrderEditPage(kind: kind, order: _order)));
                _load();
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirm(context, '删除订单',
                    '删除后库存与欠款将自动回滚。确定吗？')) {
                  await DB.deleteOrder(asInt(_order['id']));
                  if (mounted) Navigator.pop(context);
                }
              },
            ),
          ]),
      body: ListView(children: [
        formRow(isCust ? '客户' : '供应商',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(asStr(_order['partner_name']).isEmpty
                    ? '散客'
                    : asStr(_order['partner_name'])))),
        formRow('日期',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtDate(asInt(_order['date']))))),
        if (kind == OrderKind.sale) ...[
          formRow('备货状态',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(asInt(_order['prepared']) == 0 ? '未备货' : '已备货'))),
          formRow('发货状态',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(asInt(_order['shipped']) == 0 ? '未发货' : '已发货'))),
        ],
        if (asStr(_order['color_tag']).isNotEmpty)
          formRow('颜色标签',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('${asStr(_order['color_tag'])}色'))),
        greyBand('商品明细'),
        for (final it in _items)
          ListTile(
            leading: ThumbImage(asStr(it['image_path'])),
            title: Text(
                '${asStr(it['product_name'])}${asInt(it['is_gift']) != 0 ? ' 【赠品】' : ''}'),
            subtitle: Text(
                '${asStr(it['sku']).isEmpty ? '' : '${asStr(it['sku'])} · '}${fmtMoney(asInt(it['is_gift']) != 0 ? 0 : asInt(it['price_cents']))} × ${fmtQty(asDouble(it['qty']))}'),
            trailing: Text(fmtMoney(asInt(it['is_gift']) != 0
                ? 0
                : (asDouble(it['qty']) * asInt(it['price_cents'])).round())),
          ),
        greyBand(),
        formRow('合计',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(asInt(_order['total_cents']))))),
        formRow('优惠',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(asInt(_order['discount_cents']))))),
        if (asInt(_order['freight_cents']) != 0)
          formRow('运费',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(fmtMoney(asInt(_order['freight_cents']))))),
        formRow('应收/应付',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(net),
                    style: TextStyle(
                        color: kOrangeDark, fontWeight: FontWeight.w600)))),
        formRow(isCust ? '已收款' : '已付款',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(asInt(_order['paid_cents']))))),
        formRow('欠款',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(unpaid),
                    style: TextStyle(
                        color: unpaid > 0 ? Colors.red : null,
                        fontWeight: FontWeight.w600)))),
        if (asStr(_order['tag']).isNotEmpty)
          formRow('订单标签',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(asStr(_order['tag'])))),
        if (asStr(_order['remark']).isNotEmpty)
          formRow('备注',
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(asStr(_order['remark'])))),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 10, runSpacing: 8, children: [
            if (kind == OrderKind.sale) ...[
              OutlinedButton(
                onPressed: () async {
                  await toggleOrderFlag(_order, 'prepared');
                  _load();
                },
                child: Text(asInt(_order['prepared']) == 0 ? '标记已备货' : '标记未备货'),
              ),
              OutlinedButton(
                onPressed: () async {
                  await toggleOrderFlag(_order, 'shipped');
                  _load();
                },
                child: Text(asInt(_order['shipped']) == 0 ? '标记已发货' : '标记未发货'),
              ),
            ],
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: kOrange, foregroundColor: Colors.white),
              onPressed: () async {
                if (await collectOrder(context, _order)) _load();
              },
              child: Text((kind == OrderKind.saleReturn ||
                      kind == OrderKind.purchaseReturn)
                  ? '退款登记'
                  : (isCust ? '收款' : '付款')),
            ),
            if (kind == OrderKind.sale || kind == OrderKind.purchase)
              OutlinedButton(
              onPressed: () async {
                // 退货：预填本单明细
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => OrderEditPage(
                              kind: kind == OrderKind.sale
                                  ? OrderKind.saleReturn
                                  : OrderKind.purchaseReturn,
                              prefillItems: _items
                                  .map((it) => OrderItemDraft(
                                        productId: it['product_id'] == null
                                            ? null
                                            : asInt(it['product_id']),
                                        productName: asStr(it['product_name']),
                                        sku: asStr(it['sku']),
                                        imagePath: asStr(it['image_path']),
                                        qty: asDouble(it['qty']),
                                        priceCents: asInt(it['price_cents']),
                                        costCents: asInt(it['cost_cents']),
                                        skuId: it['sku_id'] == null
                                            ? null
                                            : asInt(it['sku_id']),
                                        specName: asStr(it['spec_name']),
                                        isGift: asInt(it['is_gift']) != 0,
                                      ))
                                  .toList(),
                              prefillPartnerId: _order['partner_id'] == null
                                  ? null
                                  : asInt(_order['partner_id']),
                              prefillPartnerName: asStr(_order['partner_name']),
                            )));
                _load();
              },
                child: const Text('退货'),
              ),
          ]),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}

/// 开单 / 编辑订单：选客户（自动匹配默认价格档，可切换）、选商品图片数量、
/// 可手动改价、优惠折扣、运费、订单标签、收款/欠款、备注。保存走事务回滚+应用。
class OrderEditPage extends StatefulWidget {
  final String kind;
  final Map<String, Object?>? order; // 编辑已有单
  final Map<String, Object?>? partner; // 预选往来单位
  final List<OrderItemDraft>? prefillItems;
  final int? prefillPartnerId;
  final String? prefillPartnerName;
  final String initialTag; // 新建时预填标签（如团购开单传 '团购'），编辑已有单以单据标签为准
  const OrderEditPage({
    super.key,
    required this.kind,
    this.order,
    this.partner,
    this.prefillItems,
    this.prefillPartnerId,
    this.prefillPartnerName,
    this.initialTag = '',
  });
  @override
  State<OrderEditPage> createState() => _OrderEditPageState();
}

class _OrderEditPageState extends State<OrderEditPage> {
  int? _partnerId;
  String _partnerName = '';
  DateTime _date = DateTime.now();
  final List<OrderItemDraft> _items = [];
  final _discount = TextEditingController(text: '0');
  final _freight = TextEditingController(text: '0');
  final _paid = TextEditingController(text: '0');
  final _tag = TextEditingController();
  String _colorTag = '';
  final _remark = TextEditingController();
  List<Map<String, Object?>> _levels = [];
  int? _levelId; // 当前价格档（销售用）
  int? _costLevelId;
  bool _saving = false;

  bool get _isCust => OrderKind.isCustomerSide(widget.kind);
  bool get _isPurchaseSide => !_isCust;
  int get _total => _items.fold(0, (s, e) => s + e.amountCents);

  @override
  void initState() {
    super.initState();
    if (widget.partner != null) {
      _partnerId = asInt(widget.partner!['id']);
      _partnerName = asStr(widget.partner!['name']);
      final lv = widget.partner!['default_level_id'];
      if (lv != null) _levelId = asInt(lv);
    }
    if (widget.prefillPartnerId != null) {
      _partnerId = widget.prefillPartnerId;
      _partnerName = widget.prefillPartnerName ?? '';
    }
    if (widget.prefillItems != null) _items.addAll(widget.prefillItems!);
    _tag.text = widget.initialTag;
    final o = widget.order;
    if (o != null) {
      _partnerId = o['partner_id'] == null ? null : asInt(o['partner_id']);
      _partnerName = asStr(o['partner_name']);
      _date = DateTime.fromMillisecondsSinceEpoch(asInt(o['date']));
      _discount.text = moneyText(asInt(o['discount_cents']));
      _freight.text = moneyText(asInt(o['freight_cents']));
      _paid.text = moneyText(asInt(o['paid_cents']));
      _tag.text = asStr(o['tag']);
      _colorTag = asStr(o['color_tag']);
      _remark.text = asStr(o['remark']);
    }
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final levels = await DB.priceLevels();
    if (!mounted) return;
    setState(() {
      _levels = levels;
      for (final l in levels) {
        if (asInt(l['is_cost']) == 1) _costLevelId = asInt(l['id']);
      }
      // 客户默认档可能已删/是成本档/恢复备份带入失效引用：校验后回退
      // 到第一个售价档，否则下拉 value 不在选项里会直接崩页。
      final valid = levels.any((l) =>
          asInt(l['id']) == _levelId && asInt(l['is_cost']) == 0);
      if (!valid) {
        _levelId = null;
        for (final l in levels) {
          if (asInt(l['is_cost']) == 0) {
            _levelId = asInt(l['id']);
            break;
          }
        }
      }
    });
    final o = widget.order;
    if (o != null) {
      final items = await DB.orderItems(asInt(o['id']));
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(items.map((it) => OrderItemDraft(
                productId:
                    it['product_id'] == null ? null : asInt(it['product_id']),
                productName: asStr(it['product_name']),
                sku: asStr(it['sku']),
                imagePath: asStr(it['image_path']),
                qty: asDouble(it['qty']),
                priceCents: asInt(it['price_cents']),
                costCents: asInt(it['cost_cents']),
                // 编辑已有单：保留原规格快照，保存时按原规格落库存
                skuId: it['sku_id'] == null ? null : asInt(it['sku_id']),
                specName: asStr(it['spec_name']),
                isGift: asInt(it['is_gift']) != 0,
              )));
      });
    }
  }

  @override
  void dispose() {
    _discount.dispose();
    _freight.dispose();
    _paid.dispose();
    _tag.dispose();
    _remark.dispose();
    super.dispose();
  }

  Future<int> _priceFor(int productId, int? levelId) async {
    if (levelId == null) return 0;
    final prices = await DB.productPrices(productId);
    return prices[levelId] ?? 0;
  }

  /// 规格价格覆盖（product_skus.price_cents），无覆盖/规格已删返回 null。
  Future<int?> _skuOverridePrice(int productId, int skuId) async {
    for (final r in await DB.productSkus(productId)) {
      if (asInt(r['id']) == skuId) {
        return r['price_cents'] == null ? null : asInt(r['price_cents']);
      }
    }
    return null;
  }

  /// 切换价格档：按新档重算各商品单价（之后仍可手动改）；
  /// 规格有价格覆盖的不跟随档位，保持规格价（与选规格带价口径一致）。
  Future<void> _switchLevel(int? levelId) async {
    setState(() => _levelId = levelId);
    for (final it in _items) {
      if (it.productId == null || it.isGift) continue; // 赠品恒 0 元，不跟档位
      final override = it.skuId == null
          ? null
          : await _skuOverridePrice(it.productId!, it.skuId!);
      it.priceCents = override ?? await _priceFor(it.productId!, levelId);
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickPartner() async {
    final picked = await Navigator.push<Map<String, Object?>>(
      context,
      MaterialPageRoute(
          builder: (_) => _PartnerPickerPage(
              kind: _isCust ? 'customer' : 'supplier', levels: _levels)),
    );
    if (picked == null) return;
    if (picked['_clear'] == true) {
      setState(() {
        _partnerId = null;
        _partnerName = '';
      });
      return;
    }
    setState(() {
      _partnerId = asInt(picked['id']);
      _partnerName = asStr(picked['name']);
    });
    // 客户绑默认档：自动匹配（失效/成本档引用不切换，避免单价被刷成 0）
    final lv = picked['default_level_id'];
    if (_isCust &&
        lv != null &&
        _levels.any(
            (e) => asInt(e['id']) == asInt(lv) && asInt(e['is_cost']) == 0)) {
      await _switchLevel(asInt(lv));
    }
  }

  Future<void> _pickProduct({bool asGift = false}) async {
    final picked = await Navigator.push<Map<String, Object?>>(
      context,
      MaterialPageRoute(
          builder: (_) => _ProductPickerPage(
                levelId: _isPurchaseSide ? _costLevelId : _levelId,
                levelName: _levelName(_isPurchaseSide ? _costLevelId : _levelId),
              )),
    );
    if (picked == null) return;
    final pid = asInt(picked['id']);
    final cost = await _priceFor(pid, _costLevelId);
    var price = _isPurchaseSide ? cost : await _priceFor(pid, _levelId);
    // 规格：以 product_skus 为准选一个（单规格自动选），规格名匹配到
    // 规格行得到 skuId 与价格覆盖；无规格行时退回商品规格文本拆分
    // （旧数据兜底，此时无 skuId）。选中规格存入明细 sku 快照
    // （原版明细行显示规格），无规格则存货号、specName 为空。
    var spec = '';
    Map<String, Object?>? skuRow;
    final skuRows = await DB.productSkus(pid);
    if (skuRows.isNotEmpty) {
      if (skuRows.length == 1) {
        skuRow = skuRows.first;
      } else {
        if (!mounted) return;
        skuRow = await showModalBottomSheet<Map<String, Object?>>(
          context: context,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  title: Text('选择规格 · ${asStr(picked['name'])}',
                      style: const TextStyle(fontWeight: FontWeight.w600))),
              for (final r in skuRows)
                ListTile(
                  title: Text(asStr(r['name'])),
                  subtitle: Text(
                      '库存 ${fmtQty(asDouble(r['stock']))}${r['price_cents'] == null ? '' : ' · 规格价 ${fmtMoney(asInt(r['price_cents']))}'}'),
                  onTap: () => Navigator.pop(c, r),
                ),
            ]),
          ),
        );
        if (skuRow == null) return;
      }
      final row = skuRow;
      if (row == null) return;
      spec = asStr(row['name']).trim();
    } else {
      spec = asStr(picked['spec']).trim();
      final variants = spec
          .split(RegExp(r'[/、,，;；]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (variants.length > 1) {
        if (!mounted) return;
        final chosen = await showModalBottomSheet<String>(
          context: context,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  title: Text('选择规格 · ${asStr(picked['name'])}',
                      style: const TextStyle(fontWeight: FontWeight.w600))),
              for (final v in variants)
                ListTile(
                    title: Text(v), onTap: () => Navigator.pop(c, v)),
            ]),
          ),
        );
        if (chosen == null) return;
        spec = chosen;
      }
    }
    final skuId = skuRow == null ? null : asInt(skuRow['id']);
    // 价格覆盖：规格价非空时带价。进货侧单价是成本，不用规格售价覆盖。
    if (!_isPurchaseSide && skuRow != null && skuRow['price_cents'] != null) {
      price = asInt(skuRow['price_cents']);
    }
    final lineSku = spec.isNotEmpty ? spec : asStr(picked['sku']);
    if (!mounted) return;
    setState(() {
      OrderItemDraft? exist;
      for (final e in _items) {
        // 赠品与正价同商品同规格分行，不合并（合并会把赠品数量计价）
        if (e.productId == pid &&
            e.isGift == asGift &&
            (e.sku == lineSku || (skuId != null && e.skuId == skuId))) {
          exist = e;
        }
      }
      if (exist != null) {
        exist.qty += 1;
        // 已有行（如编辑旧单时再加同规格）缺规格快照则补上，单价不动
        exist.skuId ??= skuId;
        if (exist.specName.isEmpty) exist.specName = spec;
      } else {
        _items.add(OrderItemDraft(
          productId: pid,
          productName: asStr(picked['name']),
          sku: lineSku,
          imagePath: asStr(picked['image_path']),
          qty: 1,
          priceCents: asGift ? 0 : price,
          costCents: cost,
          skuId: skuId,
          specName: spec,
          isGift: asGift,
        ));
      }
    });
  }

  String _levelName(int? levelId) {
    for (final l in _levels) {
      if (asInt(l['id']) == levelId) return asStr(l['name']);
    }
    return '';
  }

  Future<void> _editItem(int index) async {
    final it = _items[index];
    final qtyCtrl = TextEditingController(text: fmtQty(it.qty));
    final priceCtrl = TextEditingController(
        text: moneyText(it.isGift ? 0 : it.priceCents));
    final specCtrl = TextEditingController(text: it.sku);
    var gift = it.isGift;
    var priceBeforeGift = priceCtrl.text;
    // 本商品各价格档（点档名按该档价填入单价，之后仍可手动改）
    final prices = it.productId == null
        ? const <int, int>{}
        : await DB.productPrices(it.productId!);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialogState) => AlertDialog(
          title: Text(it.productName),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: specCtrl,
                decoration:
                    const InputDecoration(labelText: '规格（如 均码 / 白色-S）'),
              ),
              TextField(
                controller: qtyCtrl,
                keyboardType: moneyKeyboard,
                decoration: const InputDecoration(labelText: '数量'),
              ),
              TextField(
                controller: priceCtrl,
                enabled: !gift,
                keyboardType: moneyKeyboard,
                decoration: InputDecoration(
                    labelText: gift ? '单价（赠品 0 元）' : '单价（元，可手动改价）'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('赠品'),
                subtitle: const Text('0 元行，不计金额，仍按数量扣库存'),
                value: gift,
                onChanged: (v) => setDialogState(() {
                  gift = v;
                  if (v) {
                    priceBeforeGift = priceCtrl.text;
                    priceCtrl.text = '0.00';
                  } else {
                    priceCtrl.text = priceBeforeGift;
                  }
                }),
              ),
              if (prices.isNotEmpty && !gift) ...[
                const SizedBox(height: 12),
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text('按价格档位选价',
                        style: TextStyle(color: kSubInk, fontSize: 13))),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final l in _levels)
                      if (prices.containsKey(asInt(l['id'])))
                        ActionChip(
                          label: Text(
                              '${asStr(l['name'])} ${fmtYuan(prices[asInt(l['id'])] ?? 0)}'),
                          onPressed: () => priceCtrl.text =
                              moneyText(prices[asInt(l['id'])] ?? 0),
                        ),
                  ]),
                ),
              ],
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text('确定', style: TextStyle(color: kOrangeDark))),
          ],
        ),
      ),
    );
    if (ok == true) {
      final newSpec = specCtrl.text.trim();
      // 手改规格名：按名重匹配规格行更新 skuId/specName，匹配不到清 skuId
      // （specName 存手填名快照）；单价以本弹窗填写为准，不再带规格价。
      int? newSkuId = it.skuId;
      var newSpecName = it.specName;
      if (newSpec != it.sku) {
        newSkuId = null;
        newSpecName = newSpec;
        if (it.productId != null && newSpec.isNotEmpty) {
          for (final r in await DB.productSkus(it.productId!)) {
            if (asStr(r['name']).trim() == newSpec) {
              newSkuId = asInt(r['id']);
              break;
            }
          }
        }
      }
      if (mounted) {
        setState(() {
          it.sku = newSpec;
          it.skuId = newSkuId;
          it.specName = newSpecName;
          it.qty = parseQty(qtyCtrl.text);
          it.isGift = gift;
          if (gift) {
            it.priceCents = 0;
          } else {
            final pv = parseMoney(priceCtrl.text);
            if (pv != null && pv >= 0) it.priceCents = pv;
          }
        });
      }
    }
    qtyCtrl.dispose();
    priceCtrl.dispose();
    specCtrl.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_items.isEmpty) {
      toast(context, '请先添加商品');
      return;
    }
    if (_items.any((e) => e.qty <= 0)) {
      toast(context, '商品数量必须大于 0');
      return;
    }
    final discount = parseMoney(_discount.text);
    final freight = parseMoney(_freight.text);
    final paid = parseMoney(_paid.text);
    if (discount == null || freight == null || paid == null ||
        discount < 0 || freight < 0 || paid < 0 ||
        _items.any((e) => e.priceCents < 0)) {
      toast(context, '优惠/运费/收款金额不正确');
      return;
    }
    if (discount > _total) {
      toast(context, '优惠不能超过商品合计');
      return;
    }
    _saving = true;
    try {
    await DB.saveOrder(
      id: widget.order == null ? null : asInt(widget.order!['id']),
      kind: widget.kind,
      partnerId: _partnerId,
      partnerName: _partnerName,
      dateMs: _date.millisecondsSinceEpoch,
      discountCents: discount,
      paidCents: paid,
      remark: _remark.text.trim(),
      items: _items,
      tag: _tag.text.trim(),
      freightCents: freight,
      colorTag: _colorTag,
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

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final discount = parseMoney(_discount.text) ?? 0;
    final freight = parseMoney(_freight.text) ?? 0;
    final paid = parseMoney(_paid.text) ?? 0;
    final net = _total - discount + freight;
    final unpaid = net - paid;
    return Scaffold(
      appBar: orangeAppBar(
          '${widget.order == null ? '新建' : '编辑'}${widget.order == null && widget.initialTag.isNotEmpty ? widget.initialTag : ''}${OrderKind.label(widget.kind)}'),
      body: ListView(children: [
        formRow(
          _isCust ? '客户' : '供应商',
          InkWell(
            onTap: _pickPartner,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(children: [
                Text(_partnerName.isEmpty
                    ? (_isCust ? '散客（点选客户）' : '点选供应商')
                    : _partnerName),
                const Spacer(),
                const Icon(Icons.chevron_right, color: Colors.black38),
              ]),
            ),
          ),
        ),
        DateRow(
            label: '日期',
            date: _date,
            onChanged: (d) => setState(() => _date = d)),
        if (_isCust)
          formRow(
            '价格档位',
            DropdownButton<int?>(
              // 档位未加载完/无售价档时 value 必须为 null 且要有占位项，
              // 否则下拉断言崩页；选客户带入失效默认档时同样兜底。
              value: _levels.any((e) =>
                      asInt(e['id']) == _levelId &&
                      asInt(e['is_cost']) == 0)
                  ? _levelId
                  : null,
              hint: const Text('请选择价格档位'),
              isExpanded: true,
              underline: const SizedBox(),
              items: [
                for (final l in _levels.where((e) => asInt(e['is_cost']) == 0))
                  DropdownMenuItem<int?>(
                      value: asInt(l['id']), child: Text(asStr(l['name']))),
              ],
              onChanged: _switchLevel,
            ),
          ),
        greyBand('商品明细'),
        for (var i = 0; i < _items.length; i++)
          ListTile(
            leading: ThumbImage(_items[i].imagePath),
            title: Text(
                '${_items[i].productName}${_items[i].isGift ? ' 【赠品】' : ''}'),
            subtitle: Text(
                '${_items[i].sku.isEmpty ? '' : '${_items[i].sku} · '}${fmtMoney(_items[i].isGift ? 0 : _items[i].priceCents)} × ${fmtQty(_items[i].qty)}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(fmtMoney(_items[i].amountCents)),
              IconButton(
                icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                onPressed: () => setState(() => _items.removeAt(i)),
              ),
            ]),
            onTap: () => _editItem(i),
          ),
        ListTile(
          leading: Icon(Icons.add_circle_outline, color: kOrange),
          title: Text('添加商品', style: TextStyle(color: kOrangeDark)),
          onTap: () => _pickProduct(),
        ),
        ListTile(
          leading: Icon(Icons.card_giftcard_outlined, color: kOrange),
          title: Text('添加赠品（0 元，不计金额，扣库存）',
              style: TextStyle(color: kOrangeDark)),
          onTap: () => _pickProduct(asGift: true),
        ),
        greyBand(),
        formRow('合计',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(_total)))),
        formRow('优惠折扣',
            plainField(_discount, hint: '0.00', keyboard: moneyKeyboard)),
        formRow('运费',
            plainField(_freight, hint: '0.00', keyboard: moneyKeyboard)),
        formRow('应收/应付',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(net),
                    style: TextStyle(
                        color: kOrangeDark, fontWeight: FontWeight.w600)))),
        formRow(_isCust ? '已收款' : '已付款',
            plainField(_paid, hint: '0.00', keyboard: moneyKeyboard)),
        formRow('欠款',
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(fmtMoney(unpaid),
                    style: TextStyle(
                        color: unpaid > 0 ? Colors.red : null,
                        fontWeight: FontWeight.w600)))),
        formRow('订单标签', plainField(_tag, hint: '如：团购（可不填）')),
        formRow(
          '颜色标签',
          DropdownButton<String>(
            value: _colorTag,
            isExpanded: true,
            underline: const SizedBox(),
            items: const [
              DropdownMenuItem(value: '', child: Text('无标签')),
              DropdownMenuItem(value: '红', child: Text('红色标签')),
              DropdownMenuItem(value: '橙', child: Text('橙色标签')),
              DropdownMenuItem(value: '黄', child: Text('黄色标签')),
              DropdownMenuItem(value: '绿', child: Text('绿色标签')),
              DropdownMenuItem(value: '蓝', child: Text('蓝色标签')),
              DropdownMenuItem(value: '紫', child: Text('紫色标签')),
            ],
            onChanged: (v) => setState(() => _colorTag = v ?? ''),
          ),
        ),
        formRow('备注', plainField(_remark, hint: '备注', maxLines: 2)),
        const SizedBox(height: 24),
      ]),
      bottomNavigationBar: bottomSaveButton('保存', _save),
    );
  }
}

class _PartnerPickerPage extends StatefulWidget {
  final String kind;
  final List<Map<String, Object?>> levels;
  const _PartnerPickerPage({required this.kind, this.levels = const []});
  @override
  State<_PartnerPickerPage> createState() => _PartnerPickerPageState();
}

class _PartnerPickerPageState extends State<_PartnerPickerPage> {
  List<Map<String, Object?>> _items = [];
  Map<int, int> _debts = {};
  String _keyword = '';

  bool get _isCust => widget.kind == 'customer';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await DB.partners(widget.kind, keyword: _keyword);
    final debts = <int, int>{};
    for (final it in items) {
      debts[asInt(it['id'])] =
          await DB.partnerDebt(asInt(it['id']), widget.kind);
    }
    if (mounted) {
      setState(() {
        _items = items;
        _debts = debts;
      });
    }
  }

  String _levelName(Object? levelId) {
    if (levelId == null) return '';
    for (final l in widget.levels) {
      if (asInt(l['id']) == asInt(levelId)) return asStr(l['name']);
    }
    return '';
  }

  Future<void> _addPartner() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    int? levelId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: Text(_isCust ? '新增客户' : '新增供应商'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: '名称')),
            TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: '电话（可不填）')),
            if (_isCust)
              DropdownButtonFormField<int?>(
                value: levelId,
                decoration: const InputDecoration(labelText: '默认价格档位'),
                items: [
                  const DropdownMenuItem<int?>(
                      value: null, child: Text('不设（开单时选）')),
                  for (final l in widget.levels
                      .where((e) => asInt(e['is_cost']) == 0))
                    DropdownMenuItem<int?>(
                        value: asInt(l['id']), child: Text(asStr(l['name']))),
                ],
                onChanged: (v) => setLocal(() => levelId = v),
              ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child:
                    Text('保存', style: TextStyle(color: kOrangeDark))),
          ],
        ),
      ),
    );
    if (ok == true) {
      final name = nameCtrl.text.trim();
      if (name.isEmpty) {
        if (mounted) toast(context, '名称不能为空');
      } else {
        final id = await DB.insert('partners', {
          'name': name,
          'kind': widget.kind,
          'phone': phoneCtrl.text.trim(),
          'default_level_id': levelId,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        });
        final rows = await DB.q('partners', where: 'id=?', whereArgs: [id]);
        if (mounted && rows.isNotEmpty) Navigator.pop(context, rows.first);
      }
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar(_isCust ? '选择客户' : '选择供应商', actions: [
        IconButton(
          icon: const Icon(Icons.person_add_alt),
          tooltip: _isCust ? '新增客户' : '新增供应商',
          onPressed: _addPartner,
        ),
      ]),
      body: Column(children: [
        searchBar('搜索名称 / 电话', (v) {
          _keyword = v.trim();
          _load();
        }),
        ListTile(
          leading: Icon(Icons.person_outline, color: kOrange),
          title: Text(_isCust ? '散客（不选客户）' : '不选供应商'),
          onTap: () => Navigator.pop(context, {'_clear': true}),
        ),
        const Divider(height: 1),
        Expanded(
          child: _items.isEmpty
              ? emptyView(_isCust ? '暂无客户，点右上新增' : '暂无供应商，点右上新增',
                  icon: Icons.people_outline)
              : ListView.separated(
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final it = _items[i];
                    final debt = _debts[asInt(it['id'])] ?? 0;
                    final level = _levelName(it['default_level_id']);
                    return ListTile(
                      title: Text(asStr(it['name'])),
                      subtitle: Text([
                        if (asStr(it['phone']).isNotEmpty) asStr(it['phone']),
                        if (level.isNotEmpty) '默认档 $level',
                        if (debt > 0) '欠款 ${fmtYuan(debt)}',
                        if (debt < 0) '余额 ${fmtYuan(-debt)}',
                      ].join(' · ')),
                      trailing: const Icon(Icons.chevron_right,
                          color: Colors.black26),
                      onTap: () => Navigator.pop(context, it),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class _ProductPickerPage extends StatefulWidget {
  final int? levelId; // 当前价格档（销售档/进货成本档），列表显示该档价
  final String levelName;
  const _ProductPickerPage({this.levelId, this.levelName = ''});
  @override
  State<_ProductPickerPage> createState() => _ProductPickerPageState();
}

class _ProductPickerPageState extends State<_ProductPickerPage> {
  List<Map<String, Object?>> _items = [];
  List<Map<String, Object?>> _cats = [];
  Map<int, int> _prices = {};
  String _keyword = '';
  int? _categoryId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cats = await DB.q('categories',
        where: 'kind=?', whereArgs: ['product'], order: 'id ASC');
    final items =
        await DB.products(keyword: _keyword, categoryId: _categoryId);
    final prices = <int, int>{};
    if (widget.levelId != null) {
      final rows = await DB.q('product_prices',
          where: 'level_id=?', whereArgs: [widget.levelId]);
      for (final r in rows) {
        prices[asInt(r['product_id'])] = asInt(r['price_cents']);
      }
    }
    if (mounted) {
      setState(() {
        _cats = cats;
        _items = items;
        _prices = prices;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar('选择商品', actions: [
        IconButton(
          icon: const Icon(Icons.add),
          tooltip: '新增商品',
          onPressed: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const ProductEditPage()));
            _load();
          },
        ),
      ]),
      body: Column(children: [
        searchBar('搜索商品名称 / 货号 / 条码 / 规格 / 仓库', (v) {
          _keyword = v.trim();
          _load();
        }),
        if (_cats.isNotEmpty)
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                ChoiceChip(
                  label: const Text('全部分类'),
                  selected: _categoryId == null,
                  selectedColor: kOrange.withOpacity(0.25),
                  onSelected: (_) {
                    setState(() => _categoryId = null);
                    _load();
                  },
                ),
                for (final cat in _cats) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(asStr(cat['name'])),
                    selected: _categoryId == asInt(cat['id']),
                    selectedColor: kOrange.withOpacity(0.25),
                    onSelected: (_) {
                      setState(() => _categoryId = asInt(cat['id']));
                      _load();
                    },
                  ),
                ],
              ],
            ),
          ),
        Expanded(
          child: _items.isEmpty
              ? emptyView('暂无商品，点右上新增', icon: Icons.shopping_bag_outlined)
              : ListView.separated(
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final it = _items[i];
                    final price = _prices[asInt(it['id'])];
                    return ListTile(
                      leading: ThumbImage(asStr(it['image_path'])),
                      title: Text(asStr(it['name'])),
                      subtitle: Text(
                          '货号 ${asStr(it['sku'])}  库存 ${fmtQty(asDouble(it['stock']))}${asStr(it['spec']).isEmpty ? '' : '  规格 ${asStr(it['spec'])}'}${asStr(it['warehouse']).isEmpty ? '' : '  仓库 ${asStr(it['warehouse'])}'}'),
                      trailing: price == null
                          ? null
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(fmtYuan(price),
                                    style: TextStyle(
                                        color: kOrangeDark,
                                        fontWeight: FontWeight.w700)),
                                Text(widget.levelName,
                                    style: TextStyle(
                                        color: kSubInk, fontSize: 11)),
                              ],
                            ),
                      onTap: () => Navigator.pop(context, it),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
