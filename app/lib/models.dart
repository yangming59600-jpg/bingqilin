import 'package:intl/intl.dart';

/// 金额一律整数分，数量用 double（支持小数计量）。
String fmtMoney(int cents) {
  final neg = cents < 0;
  final v = cents.abs();
  final s = '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
  return '${neg ? '-' : ''}¥$s';
}

String moneyText(int cents) {
  final neg = cents < 0;
  final v = cents.abs();
  return '${neg ? '-' : ''}${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
}

/// 解析用户输入的金额（元）为分，非法返回 null。
int? parseMoney(String s) {
  s = s.trim().replaceAll('¥', '').replaceAll(',', '');
  if (s.isEmpty) return 0;
  final neg = s.startsWith('-');
  if (neg) s = s.substring(1);
  final parts = s.split('.');
  if (parts.length > 2) return null;
  if (parts[0].length > 12) return null;
  final intPart = parts[0].isEmpty ? 0 : int.tryParse(parts[0]);
  if (intPart == null) return null;
  var frac = 0;
  if (parts.length == 2) {
    final f = parts[1];
    if (f.length > 2 || int.tryParse(f.padRight(2, '0')) == null) {
      // 超过2位小数时四舍五入
      final d = double.tryParse(s);
      if (d == null || !d.isFinite) return null;
      return (neg ? -1 : 1) * (d * 100).round();
    }
    frac = int.parse(f.padRight(2, '0'));
  }
  final v = intPart * 100 + frac;
  return neg ? -v : v;
}

String fmtQty(double q) {
  if (q == q.roundToDouble()) return q.toInt().toString();
  var s = q.toStringAsFixed(3);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

double parseQty(String s) {
  final v = double.tryParse(s.trim());
  return (v == null || !v.isFinite) ? 0 : v;
}

int asInt(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);
double asDouble(Object? v) =>
    v is double ? v : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String asStr(Object? v) => v == null ? '' : '$v';

final _df = DateFormat('yyyy-MM-dd');
final _dtf = DateFormat('yyyy-MM-dd HH:mm');
String fmtDate(int ms) => _df.format(DateTime.fromMillisecondsSinceEpoch(ms));
String fmtDateTime(int ms) => _dtf.format(DateTime.fromMillisecondsSinceEpoch(ms));

/// 订单商品净额（不含运费）：合计 - 优惠。销售额/进货额统计用此口径。
int orderGoodsCents(Map<String, Object?> o) =>
    asInt(o['total_cents']) - asInt(o['discount_cents']);

/// 订单应收/应付（含运费）：合计 - 优惠 + 运费。欠款/未付/余额用此口径。
/// 旧备份/旧数据缺 freight_cents 时 asInt(null)=0，自动兼容。
int orderDueCents(Map<String, Object?> o) =>
    orderGoodsCents(o) + asInt(o['freight_cents']);

int startOfDay(DateTime d) => DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
int endOfDay(DateTime d) =>
    DateTime(d.year, d.month, d.day, 23, 59, 59, 999).millisecondsSinceEpoch;

/// 订单类型
class OrderKind {
  static const sale = 'sale'; // 销售
  static const purchase = 'purchase'; // 进货
  static const saleReturn = 'sale_return'; // 销售退货
  static const purchaseReturn = 'purchase_return'; // 进货退货

  static String label(String k) {
    switch (k) {
      case sale:
        return '销售单';
      case purchase:
        return '进货单';
      case saleReturn:
        return '销售退货';
      case purchaseReturn:
        return '进货退货';
      default:
        return k;
    }
  }

  /// 库存方向：+1 入库，-1 出库
  static int stockSign(String k) =>
      (k == purchase || k == saleReturn) ? 1 : -1;

  static bool isCustomerSide(String k) => k == sale || k == saleReturn;
}

/// 商品多规格（SKU）编辑草稿：一行 = 一个规格在一个仓库的存量。
/// 同一规格放多个仓库时传多行（name 相同、warehouseId 不同），
/// DB.saveProduct 会合并为一条 product_skus + 多条 sku_stock 分仓记录。
class ProductSkuDraft {
  int? id; // 已有规格 id（product_skus.id），新增为 null；保留 id 使欠货统计不断链
  String name; // 规格名，如「白色-S」
  double qty; // 该规格在该仓库的库存
  int? priceCents; // 价格覆盖（分），null = 跟随商品价格档位
  int? warehouseId; // 所在仓库 id，null = 未分仓

  ProductSkuDraft({
    this.id,
    this.name = '',
    this.qty = 0,
    this.priceCents,
    this.warehouseId,
  });
}

/// 多规格串（原版卡片口径）：白色-S / 蓝色-S / 黑色-S
String specString(Iterable<String> names) =>
    names.where((n) => n.isNotEmpty).join(' / ');

class OrderItemDraft {
  int? productId;
  String productName;
  String sku;
  String imagePath;
  double qty;
  int priceCents; // 本单成交单价（快照）
  int costCents; // 本单成本单价（快照）
  int? skuId; // 规格 id（product_skus.id），未选规格为 null
  String specName; // 规格名快照，如「白色-S」
  int? warehouseId; // 出/入库仓库 id，未指定为 null
  bool isGift; // 赠品行：单价强制 0、不计金额，保存时仍按数量扣/入库存

  OrderItemDraft({
    this.productId,
    this.productName = '',
    this.sku = '',
    this.imagePath = '',
    this.qty = 1,
    this.priceCents = 0,
    this.costCents = 0,
    this.skuId,
    this.specName = '',
    this.warehouseId,
    this.isGift = false,
  });

  /// 行金额：赠品恒为 0（即使 priceCents 残留旧价也不计入合计/应收）。
  int get amountCents => isGift ? 0 : (qty * priceCents).round();
  int get costAmountCents => (qty * costCents).round();
}

/// 粘贴识别结果：姓名 / 电话 / 地址，识别不到的字段为空串。
class ContactAddress {
  final String name;
  final String phone;
  final String address;
  const ContactAddress({this.name = '', this.phone = '', this.address = ''});
  bool get isEmpty => name.isEmpty && phone.isEmpty && address.isEmpty;
}

/// 客户地址粘贴识别：把一整段「姓名 电话 地址」（顺序任意、带不带标签、
/// 换行/逗号/空格分隔）拆成姓名、电话、地址。
/// 支持标签写法（收货人：/电话：/地址：）、手机号带 +86 或空格分组、
/// 座机（区号-号码）；邮编标签及其数字会剔除，不混进地址。
ContactAddress parseContactAddress(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return const ContactAddress();
  text = text.replaceAll('：', ':').replaceAll('，', ',').replaceAll('；', ';');

  String labeled(List<String> labels) {
    for (final label in labels) {
      final m = RegExp('$label\\s*:\\s*([^\\n,;]+)').firstMatch(text);
      if (m != null) return m.group(1)!.trim();
    }
    return '';
  }

  var name = labeled(['收货人', '联系人', '客户姓名', '姓名', '客户', '名称'])
      .split(RegExp(r'\s+'))
      .first;
  // 地址取标签后整行（地址内可含逗号），再剔除其中混入的其他标签段。
  var address = '';
  final addrMatch =
      RegExp(r'(?:收货地址|详细地址|地址|住址)\s*:\s*([^\n]+)').firstMatch(text);
  if (addrMatch != null) {
    address = addrMatch
        .group(1)!
        .replaceAll(
            RegExp(r'(收货人|联系人|客户姓名|姓名|客户|名称|联系电话|手机号码|'
                r'手机号|电话|手机|联系方式|邮编|邮政编码)\s*:[^,;\n]*'),
            ' ')
        .replaceAll(RegExp(r'[,;]'), '')
        .trim();
  }
  var phone = labeled(['联系电话', '手机号码', '手机号', '电话', '手机', '联系方式']);

  // 电话：优先标签值里找，其次全文找手机号，最后座机。
  String extractPhone(String s) {
    final mobile =
        RegExp(r'(?:\+?86[-\s]?)?(1[3-9](?:[-\s]?\d){9})').firstMatch(s);
    if (mobile != null) {
      return mobile.group(1)!.replaceAll(RegExp(r'[-\s]'), '');
    }
    final landline = RegExp(r'(0\d{2,3}[-\s]?\d{7,8})').firstMatch(s);
    if (landline != null) {
      return landline.group(1)!.replaceAll(RegExp(r'[-\s]'), '');
    }
    return '';
  }

  phone = extractPhone(phone.isNotEmpty ? phone : text);
  if (phone.isEmpty) phone = extractPhone(text);

  // 去掉标签段与电话，剩余文本再拆姓名/地址。
  var rest = text;
  rest = rest.replaceAll(
      RegExp(r'(收货人|联系人|客户姓名|姓名|客户|名称|收货地址|详细地址|地址|住址|'
          r'联系电话|手机号码|手机号|电话|手机|联系方式|邮编|邮政编码)\s*:[^,;\n]*'),
      ' ');
  if (phone.isNotEmpty) {
    rest = rest.replaceAll(
        RegExp(r'(?:\+?86[-\s]?)?1[3-9](?:[-\s]?\d){9}'), ' ');
    rest = rest.replaceAll(RegExp(r'0\d{2,3}[-\s]?\d{7,8}'), ' ');
  }
  rest = rest.replaceAll(RegExp(r'邮编\s*:?\s*\d{6}'), ' ');

  // 姓名候选排除：以地址后缀字结尾的词（深圳市/南山区/科技园…）不是姓名；
  // 不能按单字全集判，否则「王小明」会因「小」被误杀。
  bool looksLikeAddress(String t) =>
      RegExp(r'(省|自治区|市|区|县|镇|乡|村|路|街道|街|巷|号|栋|单元|室|'
              r'小区|大厦|广场|苑|园|弄|胡同|里|楼)$')
          .hasMatch(t) ||
      t.contains('省') ||
      RegExp(r'\d').hasMatch(t);

  final tokens = rest
      .split(RegExp(r'[\s,;、|/]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(e))
      .toList();

  if (name.isEmpty && tokens.isNotEmpty) {
    // 姓名通常是 2~4 个汉字、不含地址字眼的词，优先取首/尾词。
    final candidates = <int>[
      0,
      if (tokens.length > 1) tokens.length - 1,
      for (var i = 1; i < tokens.length - 1; i++) i,
    ];
    for (final i in candidates) {
      final t = tokens[i];
      if (RegExp(r'^[\u4e00-\u9fa5]{2,4}$').hasMatch(t) &&
          !looksLikeAddress(t)) {
        name = t;
        tokens.removeAt(i);
        break;
      }
    }
    // 无分隔粘连：「张三广东省深圳市…」开头 2~3 字后紧跟省/市级地址。
    if (name.isEmpty && tokens.isNotEmpty) {
      final m = RegExp(r'^([\u4e00-\u9fa5]{2,3})'
              r'(?=[\u4e00-\u9fa5]{2,}(?:省|自治区|特别行政区))')
          .firstMatch(tokens.first);
      if (m != null && !looksLikeAddress(m.group(1)!)) {
        name = m.group(1)!;
        tokens[0] = tokens.first.substring(name.length);
      }
    }
  } else if (name.isNotEmpty) {
    tokens.remove(name);
  }

  if (address.isEmpty) {
    address = tokens.join('');
  } else {
    // 标签地址里若混着姓名/电话，再清理一次。
    if (name.isNotEmpty) address = address.replaceAll(name, '');
    address = address.replaceAll(RegExp(r'\s+'), '');
  }
  name = name.replaceAll(RegExp(r'\s+'), '');
  // 姓名里若带括号备注（如「张三(公司)」）只取括号前。
  name = name.split(RegExp(r'[((]')).first;
  return ContactAddress(name: name, phone: phone, address: address.trim());
}
