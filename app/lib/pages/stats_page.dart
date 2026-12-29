import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme.dart';

import '../db.dart';
import '../models.dart';
import 'common.dart';
import 'orders_page.dart';

/// 统计页金额：原版口径，整数元、无 ¥（四舍五入到元）。
String _fmtInt(int cents) {
  final v = (cents.abs() + 50) ~/ 100;
  return cents < 0 && v != 0 ? '-$v' : '$v';
}

String _moneyFmt(double yuan) => '${yuan.round()}';
String _countFmt(double v) => '${v.round()}';

// 按指定日期/区间选中色随界面风格走（原版为绿，现全 App 统一主题色）
Color get _kGreen => kOrange;
const _kGreyBlue = Color(0xFF90A4AE);

/// 统计首页日期筛选（左下绿胶囊选范围），只决定进入子页的初始区间。
class _DateRange {
  final DateTime from;
  final DateTime to;
  final String label; // today/month/year/custom
  const _DateRange(this.from, this.to, this.label);
  int get fromMs => startOfDay(from);
  int get toMs => endOfDay(to);
}

_DateRange _presetRange(String label) {
  final now = DateTime.now();
  switch (label) {
    case 'today':
      return _DateRange(DateTime(now.year, now.month, now.day), now, 'today');
    case 'year':
      return _DateRange(DateTime(now.year, 1, 1), now, 'year');
    default:
      return _DateRange(DateTime(now.year, now.month, 1), now, 'month');
  }
}

/// 统计子页区间：当月/上月/今年/去年页签，或按指定日期的自定义区间。
/// tab: 0当月 1上月 2今年 3去年 -1指定日期。
class _PeriodRange {
  final DateTime from;
  final DateTime to;
  final int tab;
  const _PeriodRange(this.from, this.to, this.tab);

  factory _PeriodRange.forTab(int tab) {
    final now = DateTime.now();
    switch (tab) {
      case 1:
        return _PeriodRange(DateTime(now.year, now.month - 1, 1),
            DateTime(now.year, now.month, 0), 1);
      case 2:
        return _PeriodRange(
            DateTime(now.year, 1, 1), DateTime(now.year, 12, 31), 2);
      case 3:
        return _PeriodRange(DateTime(now.year - 1, 1, 1),
            DateTime(now.year - 1, 12, 31), 3);
      default:
        return _PeriodRange(DateTime(now.year, now.month, 1),
            DateTime(now.year, now.month + 1, 0), 0);
    }
  }

  factory _PeriodRange.custom(DateTime from, DateTime to) => _PeriodRange(
      DateTime(from.year, from.month, from.day),
      DateTime(to.year, to.month, to.day),
      -1);

  factory _PeriodRange.fromHome(_DateRange r) {
    if (r.label == 'month') return _PeriodRange.forTab(0);
    if (r.label == 'year') return _PeriodRange.forTab(2);
    return _PeriodRange.custom(r.from, r.to);
  }

  // 今年/去年按月；指定日期超过 62 天也按月，避免选多年区间时
  // 按日生成上万根柱子把图表撑爆/卡死。
  bool get isMonthly =>
      tab == 2 || tab == 3 || (tab == -1 && to.difference(from).inDays > 62);
  int get fromMs => startOfDay(from);
  int get toMs => endOfDay(to);
  String get text =>
      '${fmtDate(from.millisecondsSinceEpoch)} 至 ${fmtDate(to.millisecondsSinceEpoch)}';
}

/// 柱状图一个点：当月/上月/指定日期按日，今年/去年按月。
class _ChartPoint {
  final String label;
  final String fullLabel;
  final double value;
  const _ChartPoint(this.label, this.fullLabel, this.value);
}

int _bucketCount(_PeriodRange p) {
  if (p.isMonthly) {
    return (p.to.year - p.from.year) * 12 + p.to.month - p.from.month + 1;
  }
  return DateTime(p.to.year, p.to.month, p.to.day)
          .difference(DateTime(p.from.year, p.from.month, p.from.day))
          .inDays +
      1;
}

List<double> _zeros(_PeriodRange p) =>
    List<double>.filled(_bucketCount(p), 0);

int _bucketIndex(_PeriodRange p, int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  if (p.isMonthly) {
    final idx = (d.year - p.from.year) * 12 + d.month - p.from.month;
    return (idx >= 0 && idx < _bucketCount(p)) ? idx : -1;
  }
  final idx = DateTime(d.year, d.month, d.day)
      .difference(DateTime(p.from.year, p.from.month, p.from.day))
      .inDays;
  return (idx >= 0 && idx < _bucketCount(p)) ? idx : -1;
}

void _addBucket(_PeriodRange p, List<double> values, int ms, double v) {
  final i = _bucketIndex(p, ms);
  if (i >= 0) values[i] += v;
}

List<_ChartPoint> _points(_PeriodRange p, List<double> values) {
  if (p.isMonthly) {
    final multiYear = p.from.year != p.to.year;
    return [
      for (var i = 0; i < values.length; i++)
        () {
          final d = DateTime(p.from.year, p.from.month + i, 1);
          return _ChartPoint(
            multiYear ? '${d.year}/${d.month}月' : '${d.month}月',
            '${d.year}年${d.month}月',
            values[i],
          );
        }(),
    ];
  }
  final sameMonth = p.from.year == p.to.year && p.from.month == p.to.month;
  final out = <_ChartPoint>[];
  for (var i = 0; i < values.length; i++) {
    final d = DateTime(p.from.year, p.from.month, p.from.day + i);
    out.add(_ChartPoint(
      sameMonth ? '${d.day}' : '${d.month}/${d.day}',
      '${d.year}年${d.month}月${d.day}日',
      values[i],
    ));
  }
  return out;
}

List<List<_ChartPoint>> _zeroSeries(_PeriodRange p, int count) =>
    [for (var i = 0; i < count; i++) _points(p, _zeros(p))];

/// 子页顶栏（原版）：主题色底（默认原版橙）、左返回、
/// 当月/上月/今年/去年下划线页签。
PreferredSizeWidget _statsAppBar(BuildContext context, _PeriodRange period,
    ValueChanged<_PeriodRange> onPeriod) {
  const tabs = ['当月', '上月', '今年', '去年'];
  return AppBar(
    // 颜色走全局 appBarTheme，换主题即时跟随
    elevation: 0,
    toolbarHeight: 48,
    titleSpacing: 0,
    leading: IconButton(
      icon: const Icon(Icons.arrow_back_ios_new, size: 20),
      tooltip: '返回',
      onPressed: () => Navigator.pop(context),
    ),
    title: Row(children: [
      for (var i = 0; i < tabs.length; i++)
        Expanded(
          child: InkWell(
            onTap: () => onPeriod(_PeriodRange.forTab(i)),
            child: Container(
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: period.tab == i ? Colors.white : Colors.transparent,
                    width: 3,
                  ),
                ),
              ),
              child: Text(tabs[i],
                  style: TextStyle(
                    color: period.tab == i ? Colors.white : Colors.white70,
                    fontSize: 16,
                    fontWeight:
                        period.tab == i ? FontWeight.w600 : FontWeight.normal,
                  )),
            ),
          ),
        ),
    ]),
  );
}

/// 「按指定日期」绿色描边按钮：选日期范围，真实生效；已选时右侧显示区间。
Widget _specifiedDateRow(BuildContext context, _PeriodRange period,
    ValueChanged<_PeriodRange> onPeriod) {
  final isCustom = period.tab == -1;
  return Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Row(children: [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: _kGreen,
          backgroundColor:
              isCustom ? _kGreen.withOpacity(0.12) : Colors.white,
          side: BorderSide(color: _kGreen, width: 1.2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        ),
        onPressed: () async {
          final picked = await showDateRangePicker(
            context: context,
            locale: const Locale('zh', 'CN'),
            helpText: '选择日期范围',
            cancelText: '取消',
            confirmText: '确定',
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
            initialDateRange: DateTimeRange(start: period.from, end: period.to),
            builder: (c, child) => Theme(
              data: Theme.of(c).copyWith(
                colorScheme: ColorScheme.light(primary: kOrange),
              ),
              child: child!,
            ),
          );
          if (picked != null) {
            onPeriod(_PeriodRange.custom(picked.start, picked.end));
          }
        },
        child: const Text('按指定日期', style: TextStyle(fontSize: 15)),
      ),
      if (isCustom)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text(period.text,
                textAlign: TextAlign.right,
                style: TextStyle(color: kSubInk, fontSize: 13)),
          ),
        ),
    ]),
  );
}

/// 两列核心指标：标签灰字、数字主题色整数。奇数个时最后一项独占一行。
Widget _metricGrid(List<(String, String)> cells) {
  Widget cell((String, String) c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(c.$1, style: TextStyle(color: kSubInk, fontSize: 14)),
          const SizedBox(height: 4),
          Text(c.$2,
              style: TextStyle(
                  color: kOrange, fontSize: 24, fontWeight: FontWeight.w600)),
        ]),
      );
  final rows = <Widget>[];
  for (var i = 0; i < cells.length; i += 2) {
    if (rows.isNotEmpty) rows.add(Divider(height: 1, color: kDivider));
    if (i + 1 < cells.length) {
      rows.add(IntrinsicHeight(
        child: Row(children: [
          Expanded(child: cell(cells[i])),
          VerticalDivider(width: 1, color: kDivider),
          const SizedBox(width: 16),
          Expanded(child: cell(cells[i + 1])),
        ]),
      ));
    } else {
      rows.add(cell(cells[i]));
    }
  }
  return Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Column(children: rows),
  );
}

/// 指标切换按钮：选中主题色、未选灰蓝。
Widget _switchRow(
    List<String> labels, int selected, ValueChanged<int> onTap) {
  return Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
    child: Row(children: [
      for (var i = 0; i < labels.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(
          child: InkWell(
            onTap: () => onTap(i),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == selected ? kOrange : _kGreyBlue,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(labels[i],
                  style: const TextStyle(color: Colors.white, fontSize: 15)),
            ),
          ),
        ),
      ],
    ]),
  );
}

const _chartLeft = 46.0;
const _chartRight = 10.0;
const _chartTop = 12.0;
const _chartBottom = 26.0;

/// 真实数据柱状图：坐标刻度、网格线、点柱子看数值。
class _BarChart extends StatefulWidget {
  final List<_ChartPoint> points;
  final String Function(double) format;
  const _BarChart({required this.points, required this.format});
  @override
  State<_BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<_BarChart> {
  int? _selected;

  @override
  void didUpdateWidget(_BarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points.length != widget.points.length ||
        (widget.points.isNotEmpty &&
            oldWidget.points.isNotEmpty &&
            oldWidget.points.first.fullLabel !=
                widget.points.first.fullLabel)) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final points = widget.points;
    final sel = (_selected != null && _selected! < points.length)
        ? points[_selected!]
        : null;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 20,
          child: Text(
            sel == null
                ? '点柱子看数值'
                : '${sel.fullLabel}：${widget.format(sel.value)}',
            textAlign: TextAlign.right,
            style: TextStyle(
                color: sel == null ? kSubInk : kInk,
                fontSize: 13,
                fontWeight: sel == null ? FontWeight.normal : FontWeight.w600),
          ),
        ),
        LayoutBuilder(builder: (context, constraints) {
          final width = points.length > 45
              ? points.length * 14.0 + _chartLeft + _chartRight
              : constraints.maxWidth;
          final chart = GestureDetector(
            onTapDown: (d) {
              if (points.isEmpty) return;
              final plotW = width - _chartLeft - _chartRight;
              final slot = plotW / points.length;
              final idx = ((d.localPosition.dx - _chartLeft) / slot).floor();
              if (idx >= 0 && idx < points.length) {
                setState(() => _selected = idx);
              }
            },
            child: CustomPaint(
              size: Size(width, 220),
              painter: _BarChartPainter(points, kOrange, kOrangeDark, _selected),
            ),
          );
          return width > constraints.maxWidth
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal, child: chart)
              : chart;
        }),
      ]),
    );
  }
}

class _BarChartPainter extends CustomPainter {
  final List<_ChartPoint> points;
  final Color color;
  final Color darkColor;
  final int? selected;
  const _BarChartPainter(this.points, this.color, this.darkColor, this.selected);

  double _niceStep(double raw) {
    if (raw <= 0 || !raw.isFinite) return 1;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final norm = raw / mag;
    if (norm <= 1) return mag;
    if (norm <= 2) return 2 * mag;
    if (norm <= 5) return 5 * mag;
    return 10 * mag;
  }

  String _axisLabel(double v) {
    if (v.abs() >= 10000) {
      final w = v / 10000;
      return '${w == w.roundToDouble() ? w.round() : w.toStringAsFixed(1)}万';
    }
    if (v != v.roundToDouble() && v.abs() < 10) return v.toStringAsFixed(1);
    return '${v.round()}';
  }

  void _drawText(Canvas canvas, String text, Offset topLeft,
      {double maxWidth = 60, TextAlign align = TextAlign.left}) {
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: const TextStyle(color: Color(0xFF888888), fontSize: 10)),
      textDirection: TextDirection.ltr,
      textAlign: align,
      maxLines: 1,
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, topLeft);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    var minV = 0.0, maxV = 0.0;
    for (final p in points) {
      minV = math.min(minV, p.value);
      maxV = math.max(maxV, p.value);
    }
    final step = _niceStep((maxV - minV) / 4);
    var axisMin = (minV / step).floor() * step;
    var axisMax = (maxV / step).ceil() * step;
    if (axisMax == axisMin) axisMax += step * 4;
    final plotW = size.width - _chartLeft - _chartRight;
    final plotH = size.height - _chartTop - _chartBottom;
    double y(double v) =>
        _chartTop + (axisMax - v) / (axisMax - axisMin) * plotH;

    final gridPaint = Paint()
      ..color = const Color(0xFFE5E5E5)
      ..strokeWidth = 0.7;
    for (var v = axisMin; v <= axisMax + step * 0.001; v += step) {
      final yy = y(v);
      canvas.drawLine(
          Offset(_chartLeft, yy), Offset(size.width - _chartRight, yy), gridPaint);
      _drawText(canvas, _axisLabel(v), Offset(0, yy - 6),
          maxWidth: _chartLeft - 6, align: TextAlign.right);
    }
    // 零基线
    canvas.drawLine(
      Offset(_chartLeft, y(0)),
      Offset(size.width - _chartRight, y(0)),
      Paint()
        ..color = const Color(0xFFBBBBBB)
        ..strokeWidth = 1,
    );

    final slot = plotW / points.length;
    final barW = math.max(2.0, math.min(26.0, slot * 0.62));
    for (var i = 0; i < points.length; i++) {
      final v = points[i].value;
      if (v != 0) {
        final cx = _chartLeft + slot * i + slot / 2;
        final rect = Rect.fromLTRB(
            cx - barW / 2, y(math.max(v, 0)), cx + barW / 2, y(math.min(v, 0)));
        canvas.drawRect(
          rect,
          Paint()
            ..color = i == selected
                ? darkColor
                : (v < 0 ? const Color(0xFFE53935) : color),
        );
      }
    }
    // 横轴标签：按月全显，按日抽显
    final labelStep =
        points.length <= 12 ? 1 : (points.length / 8).ceil();
    for (var i = 0; i < points.length; i += labelStep) {
      final cx = _chartLeft + slot * i + slot / 2;
      final w = slot * labelStep;
      _drawText(canvas, points[i].label,
          Offset(cx - w / 2, size.height - _chartBottom + 6),
          maxWidth: w, align: TextAlign.center);
    }
  }

  @override
  bool shouldRepaint(_BarChartPainter old) => true;
}

/// 子页主体：按指定日期 + 两列指标 + 切换按钮 + 柱状图 + 排行列表。
Widget _statsBody({
  required BuildContext context,
  required _PeriodRange period,
  required ValueChanged<_PeriodRange> onPeriod,
  required Future<void> Function() onRefresh,
  required List<(String, String)> metrics,
  required List<String> switchLabels,
  required int metricIndex,
  required ValueChanged<int> onMetric,
  required List<_ChartPoint> points,
  required String Function(double) chartFormat,
  List<Widget> below = const [],
}) {
  return RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        _specifiedDateRow(context, period, onPeriod),
        _metricGrid(metrics),
        _switchRow(switchLabels, metricIndex, onMetric),
        _BarChart(points: points, format: chartFormat),
        ...below,
        const SizedBox(height: 24),
      ],
    ),
  );
}

Widget _emptyHint(String text) => Container(
      color: Colors.white,
      padding: const EdgeInsets.all(24),
      child: Center(
          child: Text(text,
              style: const TextStyle(color: Colors.black45),
              textAlign: TextAlign.center)),
    );

/// 排行行：点行下钻真实订单/记录。
Widget _rankTile({
  required String title,
  String? subtitle,
  required String trailing,
  String? trailingSub,
  Widget? leading,
  VoidCallback? onTap,
}) {
  return Container(
    color: Colors.white,
    child: ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: leading,
      title: Text(title, style: TextStyle(fontSize: 15, color: kInk)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: TextStyle(fontSize: 13, color: kSubInk)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(
            trailingSub == null ? trailing : '$trailing\n$trailingSub',
            textAlign: TextAlign.right,
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600, color: kInk)),
        if (onTap != null)
          const Icon(Icons.chevron_right, size: 18, color: Colors.black26),
      ]),
      onTap: onTap,
    ),
  );
}

Widget _rankDivider() =>
    Container(color: Colors.white, child: Divider(height: 1, indent: 16, color: kDivider));

/// 通用聚合行（商品/客户/分类/供应商/标签排行共用），金额单位分。
class _Agg {
  final String name;
  double qty = 0;
  double amount = 0;
  double profit = 0;
  double paid = 0;
  double unpaid = 0;
  int cnt = 0;
  int retCnt = 0;
  final Set<int> orderIds = {};
  _Agg(this.name);
}

/// 整单优惠分摊系数：商品/分类统计的销售额、利润须与销售统计一致
/// （销售额=合计-优惠），故每行金额按 (合计-优惠)/合计 比例分摊，
/// 不能直接用单价×数量，否则有优惠时各页数字对不上。
double _discountFactor(Map<String, Object?> o) {
  final total = asInt(o['total_cents']);
  if (total <= 0) return 1;
  final f = orderGoodsCents(o) / total;
  return f < 0 ? 0 : f;
}

/// 统计下钻：订单列表（按调用方给的查询条件），点单进订单详情，返回后刷新。
class _OrderDrillPage extends StatefulWidget {
  final String title;
  final Future<List<Map<String, Object?>>> Function() loader;
  const _OrderDrillPage({required this.title, required this.loader});
  @override
  State<_OrderDrillPage> createState() => _OrderDrillPageState();
}

class _OrderDrillPageState extends State<_OrderDrillPage> {
  List<Map<String, Object?>> _orders = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final orders = await widget.loader();
    if (mounted) {
      setState(() {
        _orders = orders;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    var due = 0, unpaid = 0;
    for (final o in _orders) {
      final sign = (o['kind'] == OrderKind.saleReturn ||
              o['kind'] == OrderKind.purchaseReturn)
          ? -1
          : 1;
      due += sign * orderDueCents(o);
      unpaid += sign * (orderDueCents(o) - asInt(o['paid_cents']));
    }
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar(widget.title),
      body: !_loaded
          ? Center(child: CircularProgressIndicator(color: kOrange))
          : _orders.isEmpty
              ? emptyView('该区间暂无订单', icon: Icons.description_outlined)
              : Column(children: [
                  Container(
                    width: double.infinity,
                    color: kPaleOrange,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                        '共 ${_orders.length} 单 · 合计 ${_fmtInt(due)} · 未结清 ${_fmtInt(unpaid)}',
                        style: TextStyle(fontSize: 13, color: kOrangeDark)),
                  ),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: _orders.length,
                      itemBuilder: (c, i) {
                        final o = _orders[i];
                        final un = orderDueCents(o) - asInt(o['paid_cents']);
                        return whiteCard(
                          onTap: () async {
                            await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        OrderDetailPage(order: o)));
                            _load();
                          },
                          child: Row(children: [
                            Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        '${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])} · ${asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name'])}${asStr(o['tag']).isEmpty ? '' : ' · ${asStr(o['tag'])}'}',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: kInk)),
                                    const SizedBox(height: 3),
                                    Text(
                                        '${fmtDate(asInt(o['date']))}${un > 0 ? ' · 未结清 ${_fmtInt(un)}' : ' · 已结清'}',
                                        style: TextStyle(
                                            color: kSubInk, fontSize: 13)),
                                  ]),
                            ),
                            Text(_fmtInt(orderDueCents(o)),
                                style: TextStyle(
                                    color: kOrangeDark,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)),
                            const Icon(Icons.chevron_right,
                                color: Colors.black26),
                          ]),
                        );
                      },
                    ),
                  ),
                ]),
    );
  }
}

/// 按区间+类型查订单（下钻用）；extra 可再按客户/商品/标签过滤。
Future<List<Map<String, Object?>>> _drillOrders(
    _PeriodRange range, List<String> kinds,
    {bool Function(Map<String, Object?> o)? where,
    String? productName}) async {
  var orders = await DB.orders(
      kinds: kinds, fromMs: range.fromMs, toMs: range.toMs);
  if (productName != null) {
    final details =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    orders = orders
        .where((o) => (details[asInt(o['id'])] ?? const [])
            .any((it) => asStr(it['product_name']) == productName))
        .toList();
  }
  if (where != null) orders = orders.where(where).toList();
  return orders;
}

void _openDrill(BuildContext context, String title,
    Future<List<Map<String, Object?>>> Function() loader) {
  Navigator.push(context,
      MaterialPageRoute(builder: (_) => _OrderDrillPage(title: title, loader: loader)));
}

/// 统计首页金额：原版 ¥0.00 格式（带 ¥、两位小数）。
String _fmtYen(int cents) {
  final sign = cents < 0 ? '-' : '';
  final a = cents.abs();
  return '$sign¥${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
}

/// 统计头拉丝纹理：原版橙红渐变上有细密斜向刷痕，
/// 用半透明白/深色细线斜画模拟，不用图片资源（纯离线）。
class _HeaderTexturePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 1.1;
    // 斜线从左上往右下刷，间距不均、浓淡交替，贴近原版刷痕。
    var x = -size.height;
    var i = 0;
    while (x < size.width + size.height) {
      paint.color = (i % 3 == 0
              ? Colors.white.withOpacity(0.10)
              : const Color(0xFFB71C1C).withOpacity(0.07));
      canvas.drawLine(
          Offset(x, 0), Offset(x + size.height * 0.55, size.height), paint);
      x += (i % 4 == 0) ? 7 : 4;
      i++;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 统计首页（原版截图 1:1）：橙红渐变纹理头铺满状态栏，
/// 当天/当月销售额利润 ¥0.00 格式，左下「日期筛选」绿胶囊，
/// 白卡圆角上盖头部下沿，8 个方形浅橙图标入口。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  Map<String, int> _today = {};
  Map<String, int> _month = {};
  _DateRange _range = _presetRange('month');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final today = _presetRange('today');
    final month = _presetRange('month');
    final t = await DB.summary(today.fromMs, today.toMs);
    final m = await DB.summary(month.fromMs, month.toMs);
    if (!mounted) return;
    setState(() {
      _today = t;
      _month = m;
    });
  }

  Future<void> _pickCustomRange() async {
    final r = await showDateRangePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      helpText: '选择日期范围',
      cancelText: '取消',
      confirmText: '确定',
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _range.from, end: _range.to),
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: ColorScheme.light(primary: kOrange),
        ),
        child: child!,
      ),
    );
    if (r != null && mounted) {
      setState(() => _range = _DateRange(r.start, r.end, 'custom'));
    }
  }

  void _open(Widget page) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page))
        .then((_) => _load());
  }

  Widget _headerValue(String label, int cents, {bool big = false}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label,
          style: const TextStyle(color: Colors.white, fontSize: 15)),
      const SizedBox(height: 5),
      Text(_fmtYen(cents),
          style: TextStyle(
              color: Colors.white,
              fontSize: big ? 30 : 19,
              fontWeight: FontWeight.w700)),
    ]);
  }

  Widget _entry(IconData icon, String label, Widget page) {
    return InkWell(
      onTap: () => _open(page),
      borderRadius: BorderRadius.circular(12),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: kPaleOrange,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: kOrange, size: 32),
        ),
        const SizedBox(height: 9),
        Text(label,
            style: const TextStyle(
                fontSize: 15, color: Color(0xFF5B6B7F)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final r = _range;
    // 原版橙：橙→橙红渐变；其他界面风格用该主题主色→深色渐变，
    // 形态一致只换颜色。
    final isOrange = uiPalette.id == 'orange';
    final headerColors = isOrange
        ? const [Color(0xFFF57C00), Color(0xFFF96D1B), Color(0xFFF4431F)]
        : [kOrange, kOrange, kOrangeDark];
    return Scaffold(
      backgroundColor: Colors.white,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          // 必须显式清零：ListView 默认顶部内边距=状态栏高度，
          // 会把渐变头顶下去、状态栏露出一块白色（用户截图）。
          // 清零后渐变头铺满状态栏，SafeArea 只负责内容避让。
          padding: EdgeInsets.zero,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: headerColors,
                  stops: const [0, 0.55, 1],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Stack(children: [
                Positioned.fill(
                    child: CustomPaint(painter: _HeaderTexturePainter())),
                SafeArea(
                  bottom: false,
                  child: Padding(
                    // 底部多留一截给白卡圆角上盖
                    padding: const EdgeInsets.fromLTRB(24, 10, 24, 42),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Center(
                            child: Text('数据统计',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w600)),
                          ),
                          const SizedBox(height: 26),
                          Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                    child: _headerValue('当天销售额',
                                        _today['netSales'] ?? 0,
                                        big: true)),
                                IconButton(
                                  icon: const Icon(Icons.refresh,
                                      color: Colors.white, size: 28),
                                  tooltip: '刷新',
                                  onPressed: _load,
                                ),
                              ]),
                          const SizedBox(height: 24),
                          Row(children: [
                            Expanded(
                                child: _headerValue(
                                    '当天利润', _today['gross'] ?? 0)),
                            Expanded(
                                child: _headerValue(
                                    '当月销售额', _month['netSales'] ?? 0)),
                            Expanded(
                                child: _headerValue(
                                    '当月利润', _month['gross'] ?? 0)),
                          ]),
                          const SizedBox(height: 20),
                          // 日期筛选：原版左下绿胶囊（浅绿底+绿字绿边），
                          // 点开选日期范围，决定进入子页的初始区间。
                          InkWell(
                            onTap: _pickCustomRange,
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 24, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDFF7E7),
                                border: Border.all(
                                    color: const Color(0xFF8FD8AC)),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text('日期筛选',
                                  style: TextStyle(
                                      color: Color(0xFF00A651),
                                      fontSize: 15)),
                            ),
                          ),
                        ]),
                  ),
                ),
              ]),
            ),
            // 白卡圆角上盖：上移盖住渐变头下沿，顶部两角圆角（原版）。
            Transform.translate(
              offset: const Offset(0, -20),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(18)),
                ),
                padding: const EdgeInsets.fromLTRB(8, 26, 8, 8),
                child: GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 22,
                  childAspectRatio: 0.80,
                  children: [
                    _entry(Icons.pie_chart, '销售统计',
                        _SalesStatsPage(range: r)),
                    _entry(Icons.grid_view_rounded, '商品统计',
                        _ProductStatsPage(range: r)),
                    _entry(Icons.person, '客户统计',
                        _CustomerStatsPage(range: r)),
                    _entry(Icons.list_alt, '库存统计',
                        _InventoryStatsPage(range: r)),
                    _entry(Icons.shopping_bag, '商品分类统计',
                        _CategoryStatsPage(range: r)),
                    _entry(Icons.move_to_inbox, '入库统计',
                        _InboundStatsPage(range: r)),
                    _entry(Icons.local_offer, '订单标签统计',
                        _TagStatsPage(range: r)),
                    _entry(Icons.local_shipping, '运费统计',
                        _FreightStatsPage(range: r)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 销售统计（原版 1:1）：主题色顶栏返回+当月/上月/今年/去年下划线页签、
/// 按指定日期绿色描边按钮、销售额/利润、订单数/未收款两列、总成本一行
/// （数字主题色整数无 ¥）、销售额/利润/订单数/未收款切换按钮、
/// 下方柱状图（当月/上月按日，今年/去年按月，指定日期按日）。
/// 销售额=销售-退货（商品净额），利润=销售额-总成本，
/// 未收款=区间订单应收-已收（退货冲减），均为真实账目。
class _SalesStatsPage extends StatefulWidget {
  final _DateRange range;
  const _SalesStatsPage({required this.range});
  @override
  State<_SalesStatsPage> createState() => _SalesStatsPageState();
}

class _SalesStatsPageState extends State<_SalesStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  int _sales = 0, _profit = 0, _unpaid = 0, _cost = 0, _count = 0;
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['销售额', '利润', '订单数', '未收款'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final items =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    if (!mounted || token != _loadToken) return;
    var sales = 0, unpaid = 0, count = 0;
    var cost = 0.0;
    final salesV = _zeros(period),
        profitV = _zeros(period),
        countV = _zeros(period),
        unpaidV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final goods = sign * orderGoodsCents(o);
      var orderCost = 0.0;
      for (final it in items[asInt(o['id'])] ?? const []) {
        orderCost += asDouble(it['qty']) * asInt(it['cost_cents']);
      }
      orderCost *= sign;
      final un = sign * (orderDueCents(o) - asInt(o['paid_cents']));
      sales += goods;
      cost += orderCost;
      unpaid += un;
      if (sign > 0) count++;
      final ms = asInt(o['date']);
      _addBucket(period, salesV, ms, goods / 100);
      _addBucket(period, profitV, ms, (goods - orderCost) / 100);
      if (sign > 0) _addBucket(period, countV, ms, 1);
      _addBucket(period, unpaidV, ms, un / 100);
    }
    final costCents = cost.round();
    setState(() {
      _sales = sales;
      _cost = costCents;
      _profit = sales - costCents;
      _unpaid = unpaid;
      _count = count;
      _series = [
        _points(period, salesV),
        _points(period, profitV),
        _points(period, countV),
        _points(period, unpaidV),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('销售额', _fmtInt(_sales)),
          ('利润', _fmtInt(_profit)),
          ('订单数', '$_count'),
          ('未收款', _fmtInt(_unpaid)),
          ('总成本', _fmtInt(_cost)),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _metric == 2 ? _countFmt : _moneyFmt,
      ),
    );
  }
}

/// 商品统计：同销售页风格，排行按所选指标排序，点行看该商品订单。
class _ProductStatsPage extends StatefulWidget {
  final _DateRange range;
  const _ProductStatsPage({required this.range});
  @override
  State<_ProductStatsPage> createState() => _ProductStatsPageState();
}

class _ProductStatsPageState extends State<_ProductStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<_Agg> _rows = [];
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['销售额', '利润', '销量', '订单数'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final items =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    if (!mounted || token != _loadToken) return;
    final map = <String, _Agg>{};
    final amountV = _zeros(period),
        profitV = _zeros(period),
        qtyV = _zeros(period),
        countV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final ms = asInt(o['date']);
      if (sign > 0) _addBucket(period, countV, ms, 1);
      for (final it in items[asInt(o['id'])] ?? const []) {
        final name = asStr(it['product_name']);
        final agg = map.putIfAbsent(name, () => _Agg(name));
        final qty = sign * asDouble(it['qty']);
        final amount =
            qty * asInt(it['price_cents']) * _discountFactor(o);
        final profit = amount - qty * asInt(it['cost_cents']);
        agg.qty += qty;
        agg.amount += amount;
        agg.profit += profit;
        agg.orderIds.add(asInt(o['id']));
        _addBucket(period, amountV, ms, amount / 100);
        _addBucket(period, profitV, ms, profit / 100);
        _addBucket(period, qtyV, ms, qty);
      }
    }
    setState(() {
      _rows = map.values.toList();
      _series = [
        _points(period, amountV),
        _points(period, profitV),
        _points(period, qtyV),
        _points(period, countV),
      ];
    });
  }

  double _sortKey(_Agg a) => switch (_metric) {
        1 => a.profit,
        2 => a.qty,
        3 => a.orderIds.length.toDouble(),
        _ => a.amount,
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final rows = [..._rows]..sort((a, b) => _sortKey(b).compareTo(_sortKey(a)));
    final totalAmount = _rows.fold(0.0, (s, a) => s + a.amount);
    final totalProfit = _rows.fold(0.0, (s, a) => s + a.profit);
    final totalQty = _rows.fold(0.0, (s, a) => s + a.qty);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('销售额', _fmtInt(totalAmount.round())),
          ('利润', _fmtInt(totalProfit.round())),
          ('销量', fmtQty(totalQty)),
          ('商品种类', '${_rows.length}'),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat:
            _metric == 2 ? fmtQty : (_metric == 3 ? _countFmt : _moneyFmt),
        below: [
          const SizedBox(height: 8),
          greyBand('商品排行'),
          if (rows.isEmpty) _emptyHint('该区间暂无数据'),
          for (final a in rows) ...[
            _rankTile(
              title: a.name,
              subtitle: '销量 ${fmtQty(a.qty)} · ${a.orderIds.length} 单',
              trailing: _fmtInt(a.amount.round()),
              trailingSub: '利润 ${_fmtInt(a.profit.round())}',
              onTap: () => _openDrill(
                  context,
                  '${a.name} · 订单',
                  () => _drillOrders(
                      _period, [OrderKind.sale, OrderKind.saleReturn],
                      productName: a.name)),
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 客户统计：同销售页风格，排行按所选指标排序，点行看该客户订单。
class _CustomerStatsPage extends StatefulWidget {
  final _DateRange range;
  const _CustomerStatsPage({required this.range});
  @override
  State<_CustomerStatsPage> createState() => _CustomerStatsPageState();
}

class _CustomerStatsPageState extends State<_CustomerStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<_Agg> _rows = [];
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['销售额', '订单数', '未收款', '已收款'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    if (!mounted || token != _loadToken) return;
    final map = <String, _Agg>{};
    final amountV = _zeros(period),
        countV = _zeros(period),
        unpaidV = _zeros(period),
        paidV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final name = asStr(o['partner_name']);
      final agg = map.putIfAbsent(name, () => _Agg(name));
      final amount = sign * orderGoodsCents(o);
      final unpaid = sign * (orderDueCents(o) - asInt(o['paid_cents']));
      final paid = sign * asInt(o['paid_cents']);
      agg.amount += amount;
      agg.unpaid += unpaid;
      agg.paid += paid;
      if (sign > 0) {
        agg.cnt++;
      } else {
        agg.retCnt++;
      }
      final ms = asInt(o['date']);
      _addBucket(period, amountV, ms, amount / 100);
      if (sign > 0) _addBucket(period, countV, ms, 1);
      _addBucket(period, unpaidV, ms, unpaid / 100);
      _addBucket(period, paidV, ms, paid / 100);
    }
    setState(() {
      _rows = map.values.toList();
      _series = [
        _points(period, amountV),
        _points(period, countV),
        _points(period, unpaidV),
        _points(period, paidV),
      ];
    });
  }

  double _sortKey(_Agg a) => switch (_metric) {
        1 => a.cnt.toDouble(),
        2 => a.unpaid,
        3 => a.paid,
        _ => a.amount,
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final rows = [..._rows]..sort((a, b) => _sortKey(b).compareTo(_sortKey(a)));
    final totalAmount = _rows.fold(0.0, (s, a) => s + a.amount);
    final totalUnpaid = _rows.fold(0.0, (s, a) => s + a.unpaid);
    final totalCount = _rows.fold(0, (s, a) => s + a.cnt);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('销售额', _fmtInt(totalAmount.round())),
          ('未收款', _fmtInt(totalUnpaid.round())),
          ('订单数', '$totalCount'),
          ('客户数', '${_rows.length}'),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _metric == 1 ? _countFmt : _moneyFmt,
        below: [
          const SizedBox(height: 8),
          greyBand('客户排行'),
          if (rows.isEmpty) _emptyHint('该区间暂无数据'),
          for (final a in rows) ...[
            _rankTile(
              title: a.name.isEmpty ? '散客' : a.name,
              subtitle:
                  '${a.cnt} 单${a.retCnt > 0 ? ' · 退货 ${a.retCnt} 单' : ''} · 已收 ${_fmtInt(a.paid.round())} · 未收 ${_fmtInt(a.unpaid.round())}',
              trailing: _fmtInt(a.amount.round()),
              onTap: () => _openDrill(
                  context,
                  '${a.name.isEmpty ? '散客' : a.name} · 订单',
                  () => _drillOrders(
                      _period, [OrderKind.sale, OrderKind.saleReturn],
                      where: (o) => asStr(o['partner_name']) == a.name)),
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 商品分类统计：同销售页风格，按商品所属分类汇总（无分类/商品已删归入未分类），
/// 点行看该分类商品排行，再点商品看订单。
class _CategoryStatsPage extends StatefulWidget {
  final _DateRange range;
  const _CategoryStatsPage({required this.range});
  @override
  State<_CategoryStatsPage> createState() => _CategoryStatsPageState();
}

class _CategoryStatsPageState extends State<_CategoryStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<_Agg> _rows = [];
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 3);

  static const _labels = ['销售额', '利润', '销量'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 3);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final items =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    final products = await DB.q('products');
    final categories = await DB.q('categories', where: "kind='product'");
    if (!mounted || token != _loadToken) return;
    final catName = {for (final c in categories) asInt(c['id']): asStr(c['name'])};
    final productCat = <int, String>{
      for (final p in products)
        asInt(p['id']): (catName[asInt(p['category_id'])] ?? '').isEmpty
            ? '未分类'
            : catName[asInt(p['category_id'])]!,
    };
    final map = <String, _Agg>{};
    final amountV = _zeros(period), profitV = _zeros(period), qtyV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final ms = asInt(o['date']);
      for (final it in items[asInt(o['id'])] ?? const []) {
        final name = productCat[asInt(it['product_id'])] ?? '未分类';
        final agg = map.putIfAbsent(name, () => _Agg(name));
        final qty = sign * asDouble(it['qty']);
        final amount =
            qty * asInt(it['price_cents']) * _discountFactor(o);
        final profit = amount - qty * asInt(it['cost_cents']);
        agg.qty += qty;
        agg.amount += amount;
        agg.profit += profit;
        _addBucket(period, amountV, ms, amount / 100);
        _addBucket(period, profitV, ms, profit / 100);
        _addBucket(period, qtyV, ms, qty);
      }
    }
    setState(() {
      _rows = map.values.toList();
      _series = [
        _points(period, amountV),
        _points(period, profitV),
        _points(period, qtyV),
      ];
    });
  }

  double _sortKey(_Agg a) => switch (_metric) {
        1 => a.profit,
        2 => a.qty,
        _ => a.amount,
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final rows = [..._rows]..sort((a, b) => _sortKey(b).compareTo(_sortKey(a)));
    final totalAmount = _rows.fold(0.0, (s, a) => s + a.amount);
    final totalProfit = _rows.fold(0.0, (s, a) => s + a.profit);
    final totalQty = _rows.fold(0.0, (s, a) => s + a.qty);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('销售额', _fmtInt(totalAmount.round())),
          ('利润', _fmtInt(totalProfit.round())),
          ('销量', fmtQty(totalQty)),
          ('分类数', '${_rows.length}'),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _metric == 2 ? fmtQty : _moneyFmt,
        below: [
          const SizedBox(height: 8),
          greyBand('分类排行'),
          if (rows.isEmpty) _emptyHint('该区间暂无数据'),
          for (final a in rows) ...[
            _rankTile(
              title: a.name,
              subtitle: '销量 ${fmtQty(a.qty)}',
              trailing: _fmtInt(a.amount.round()),
              trailingSub: '利润 ${_fmtInt(a.profit.round())}',
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => _CategoryProductsPage(
                          categoryName: a.name, period: _period))),
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 分类下钻：该分类内商品销量排行，点商品再看订单。
class _CategoryProductsPage extends StatefulWidget {
  final String categoryName;
  final _PeriodRange period;
  const _CategoryProductsPage(
      {required this.categoryName, required this.period});
  @override
  State<_CategoryProductsPage> createState() => _CategoryProductsPageState();
}

class _CategoryProductsPageState extends State<_CategoryProductsPage> {
  List<_Agg> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final period = widget.period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final items =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    final products = await DB.q('products');
    final categories = await DB.q('categories', where: "kind='product'");
    final catName = {for (final c in categories) asInt(c['id']): asStr(c['name'])};
    final productCat = <int, String>{
      for (final p in products)
        asInt(p['id']): (catName[asInt(p['category_id'])] ?? '').isEmpty
            ? '未分类'
            : catName[asInt(p['category_id'])]!,
    };
    final map = <String, _Agg>{};
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      for (final it in items[asInt(o['id'])] ?? const []) {
        if ((productCat[asInt(it['product_id'])] ?? '未分类') !=
            widget.categoryName) {
          continue;
        }
        final name = asStr(it['product_name']);
        final agg = map.putIfAbsent(name, () => _Agg(name));
        final qty = sign * asDouble(it['qty']);
        agg.qty += qty;
        final amount =
            qty * asInt(it['price_cents']) * _discountFactor(o);
        agg.amount += amount;
        agg.profit += amount - qty * asInt(it['cost_cents']);
      }
    }
    if (mounted) {
      setState(() => _rows = map.values.toList()
        ..sort((a, b) => b.amount.compareTo(a.amount)));
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: orangeAppBar('${widget.categoryName} · 商品'),
      body: _rows.isEmpty
          ? _emptyHint('该区间暂无数据')
          : ListView(children: [
              greyBand(widget.period.text),
              for (final a in _rows) ...[
                _rankTile(
                  title: a.name,
                  subtitle: '销量 ${fmtQty(a.qty)}',
                  trailing: _fmtInt(a.amount.round()),
                  trailingSub: '利润 ${_fmtInt(a.profit.round())}',
                  onTap: () => _openDrill(
                      context,
                      '${a.name} · 订单',
                      () => _drillOrders(widget.period,
                          [OrderKind.sale, OrderKind.saleReturn],
                          productName: a.name)),
                ),
                _rankDivider(),
              ],
              const SizedBox(height: 24),
            ]),
    );
  }
}

/// 入库统计：同销售页风格，进货减进货退货；
/// 供应商/入库商品排行点行看进货单，手工入库点行看变动记录。
class _InboundStatsPage extends StatefulWidget {
  final _DateRange range;
  const _InboundStatsPage({required this.range});
  @override
  State<_InboundStatsPage> createState() => _InboundStatsPageState();
}

class _InboundStatsPageState extends State<_InboundStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  int _netAmount = 0, _returnAmount = 0, _paidOut = 0, _orderCount = 0;
  List<_Agg> _suppliers = [];
  List<_Agg> _products = [];
  List<_Agg> _manualIn = [];
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['入库金额', '入库数量', '订单数', '付款金额'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.purchase, OrderKind.purchaseReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final items =
        await DB.orderItemsFor(orders.map((o) => asInt(o['id'])).toList());
    // 独立供应商付款（非订单内付款），与财务口径一致
    final payments = await DB.q('payments',
        where: "kind='pay' AND order_id IS NULL AND date>=? AND date<=?",
        whereArgs: [period.fromMs, period.toMs]);
    final manual = await DB.raw(
        "SELECT product_name AS name, SUM(delta) AS qty, COUNT(*) AS cnt "
        "FROM stock_logs WHERE delta>0 AND ref='adjust' AND date>=? AND date<=? "
        "GROUP BY product_name ORDER BY qty DESC LIMIT 100",
        [period.fromMs, period.toMs]);
    if (!mounted || token != _loadToken) return;
    var netAmount = 0, returnAmount = 0, paidOut = 0, orderCount = 0;
    final supplierMap = <String, _Agg>{};
    final productMap = <String, _Agg>{};
    final amountV = _zeros(period),
        qtyV = _zeros(period),
        countV = _zeros(period),
        paidV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.purchaseReturn ? -1 : 1;
      final goods = orderGoodsCents(o);
      final ms = asInt(o['date']);
      netAmount += sign * goods;
      if (sign < 0) returnAmount += goods;
      paidOut += sign * asInt(o['paid_cents']);
      if (sign > 0) {
        orderCount++;
        _addBucket(period, countV, ms, 1);
      }
      _addBucket(period, amountV, ms, sign * goods / 100);
      _addBucket(period, paidV, ms, sign * asInt(o['paid_cents']) / 100);
      final sName = asStr(o['partner_name']);
      final sAgg = supplierMap.putIfAbsent(sName, () => _Agg(sName));
      sAgg.amount += sign * goods;
      if (sign > 0) sAgg.cnt++;
      for (final it in items[asInt(o['id'])] ?? const []) {
        final qty = sign * asDouble(it['qty']);
        _addBucket(period, qtyV, ms, qty);
        final pName = asStr(it['product_name']);
        final pAgg = productMap.putIfAbsent(pName, () => _Agg(pName));
        pAgg.qty += qty;
        pAgg.amount += qty * asInt(it['price_cents']);
      }
    }
    for (final p in payments) {
      paidOut += asInt(p['amount_cents']);
      _addBucket(period, paidV, asInt(p['date']), asInt(p['amount_cents']) / 100);
    }
    setState(() {
      _netAmount = netAmount;
      _returnAmount = returnAmount;
      _paidOut = paidOut;
      _orderCount = orderCount;
      _suppliers = supplierMap.values.toList()
        ..sort((a, b) => b.amount.compareTo(a.amount));
      _products = productMap.values.toList()
        ..sort((a, b) => b.amount.compareTo(a.amount));
      _manualIn = [
        for (final r in manual)
          _Agg(asStr(r['name']))
            ..qty = asDouble(r['qty'])
            ..cnt = asInt(r['cnt']),
      ];
      _series = [
        _points(period, amountV),
        _points(period, qtyV),
        _points(period, countV),
        _points(period, paidV),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('入库金额', _fmtInt(_netAmount)),
          ('入库单数', '$_orderCount'),
          ('进货退货', _fmtInt(_returnAmount)),
          ('供应商付款', _fmtInt(_paidOut)),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat:
            _metric == 1 ? fmtQty : (_metric == 2 ? _countFmt : _moneyFmt),
        below: [
          const SizedBox(height: 8),
          greyBand('供应商排行'),
          if (_suppliers.isEmpty) _emptyHint('该区间暂无入库'),
          for (final a in _suppliers) ...[
            _rankTile(
              title: a.name.isEmpty ? '未填供应商' : a.name,
              subtitle: '${a.cnt} 单',
              trailing: _fmtInt(a.amount.round()),
              onTap: () => _openDrill(
                  context,
                  '${a.name.isEmpty ? '未填供应商' : a.name} · 进货单',
                  () => _drillOrders(_period,
                      [OrderKind.purchase, OrderKind.purchaseReturn],
                      where: (o) => asStr(o['partner_name']) == a.name)),
            ),
            _rankDivider(),
          ],
          greyBand('入库商品排行'),
          if (_products.isEmpty) _emptyHint('该区间暂无入库商品'),
          for (final a in _products) ...[
            _rankTile(
              title: a.name,
              subtitle: '入库数量 ${fmtQty(a.qty)}',
              trailing: _fmtInt(a.amount.round()),
              onTap: () => _openDrill(
                  context,
                  '${a.name} · 进货单',
                  () => _drillOrders(_period,
                      [OrderKind.purchase, OrderKind.purchaseReturn],
                      productName: a.name)),
            ),
            _rankDivider(),
          ],
          greyBand('手工入库/盘点调增（库存调整，不计入入库金额）'),
          if (_manualIn.isEmpty) _emptyHint('该区间暂无手工入库'),
          for (final a in _manualIn) ...[
            _rankTile(
              title: a.name,
              subtitle: '${a.cnt} 次调整',
              trailing: '+${fmtQty(a.qty)}',
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const StockLogsPage())),
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 订单标签统计：同销售页风格，按订单标签分组（空标签归入未标签），
/// 金额为销售额口径不含运费、已减优惠与退货；下方颜色标签统计点行看订单。
class _TagStatsPage extends StatefulWidget {
  final _DateRange range;
  const _TagStatsPage({required this.range});
  @override
  State<_TagStatsPage> createState() => _TagStatsPageState();
}

class _TagStatsPageState extends State<_TagStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<_Agg> _rows = [];
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 3);

  static const _labels = ['销售额', '订单数', '未收款'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 3);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    if (!mounted || token != _loadToken) return;
    final map = <String, _Agg>{};
    final amountV = _zeros(period), countV = _zeros(period), unpaidV = _zeros(period);
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final tag = asStr(o['tag']).trim();
      final name = tag.isEmpty ? '未标签' : tag;
      final agg = map.putIfAbsent(name, () => _Agg(name));
      final amount = sign * orderGoodsCents(o); // 销售额不含运费，与销售统计一致
      final unpaid = sign * (orderDueCents(o) - asInt(o['paid_cents']));
      agg.amount += amount;
      agg.unpaid += unpaid;
      if (sign > 0) {
        agg.cnt++;
      } else {
        agg.retCnt++;
      }
      final ms = asInt(o['date']);
      _addBucket(period, amountV, ms, amount / 100);
      if (sign > 0) _addBucket(period, countV, ms, 1);
      _addBucket(period, unpaidV, ms, unpaid / 100);
    }
    setState(() {
      _rows = map.values.toList();
      _series = [
        _points(period, amountV),
        _points(period, countV),
        _points(period, unpaidV),
      ];
    });
  }

  double _sortKey(_Agg a) => switch (_metric) {
        1 => a.cnt.toDouble(),
        2 => a.unpaid,
        _ => a.amount,
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final rows = [..._rows]..sort((a, b) => _sortKey(b).compareTo(_sortKey(a)));
    final totalAmount = _rows.fold(0.0, (s, a) => s + a.amount);
    final totalUnpaid = _rows.fold(0.0, (s, a) => s + a.unpaid);
    final totalCount = _rows.fold(0, (s, a) => s + a.cnt);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('销售额', _fmtInt(totalAmount.round())),
          ('订单数', '$totalCount'),
          ('未收款', _fmtInt(totalUnpaid.round())),
          ('标签数', '${_rows.length}'),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _metric == 1 ? _countFmt : _moneyFmt,
        below: [
          const SizedBox(height: 8),
          greyBand('标签排行'),
          if (rows.isEmpty) _emptyHint('该区间暂无数据'),
          for (final a in rows) ...[
            _rankTile(
              title: a.name,
              subtitle:
                  '${a.cnt} 单${a.retCnt > 0 ? ' · 退货 ${a.retCnt} 单' : ''}',
              trailing: _fmtInt(a.amount.round()),
              onTap: () => _openDrill(
                  context,
                  '${a.name} · 订单',
                  () => _drillOrders(
                      _period, [OrderKind.sale, OrderKind.saleReturn],
                      where: (o) => a.name == '未标签'
                          ? asStr(o['tag']).trim().isEmpty
                          : asStr(o['tag']).trim() == a.name)),
            ),
            _rankDivider(),
          ],
          greyBand('颜色标签统计'),
          _ColorTagStats(period: _period),
        ],
      ),
    );
  }
}

/// 颜色标签统计：按订单颜色标签分组（销售减退货，销售额口径不含运费），点行下钻。
class _ColorTagStats extends StatefulWidget {
  final _PeriodRange period;
  const _ColorTagStats({required this.period});
  @override
  State<_ColorTagStats> createState() => _ColorTagStatsState();
}

class _ColorTagStatsState extends State<_ColorTagStats> {
  List<_Agg> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_ColorTagStats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period.fromMs != widget.period.fromMs ||
        oldWidget.period.toMs != widget.period.toMs) {
      _load();
    }
  }

  Future<void> _load() async {
    final period = widget.period;
    final orders = await DB.orders(
        kinds: [OrderKind.sale, OrderKind.saleReturn],
        fromMs: period.fromMs,
        toMs: period.toMs);
    final map = <String, _Agg>{};
    for (final o in orders) {
      final sign = o['kind'] == OrderKind.saleReturn ? -1 : 1;
      final tag = asStr(o['color_tag']).trim();
      final name = tag.isEmpty ? '无颜色标签' : tag;
      final agg = map.putIfAbsent(name, () => _Agg(name));
      agg.amount += sign * orderGoodsCents(o); // 同上，不含运费
      if (sign > 0) agg.cnt++;
    }
    if (mounted) {
      setState(() => _rows = map.values.toList()
        ..sort((a, b) => b.amount.compareTo(a.amount)));
    }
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

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    if (_rows.isEmpty) return _emptyHint('该区间暂无数据');
    return Column(children: [
      for (final a in _rows) ...[
        _rankTile(
          leading: Icon(Icons.circle, size: 14, color: _colorOf(a.name)),
          title: a.name == '无颜色标签' ? '无颜色标签' : '${a.name}色标签',
          subtitle: '${a.cnt} 单',
          trailing: _fmtInt(a.amount.round()),
          onTap: () => _openDrill(
              context,
              '${a.name} · 订单',
              () => _drillOrders(
                  widget.period, [OrderKind.sale, OrderKind.saleReturn],
                  where: (o) => a.name == '无颜色标签'
                      ? asStr(o['color_tag']).trim().isEmpty
                      : asStr(o['color_tag']).trim() == a.name)),
        ),
        _rankDivider(),
      ],
    ]);
  }
}

/// 运费统计：同销售页风格。以订单运费汇总+明细为主，
/// 财务收支中分类/备注含「运费」的手工记录并列显示（两者不要相加，防重复）。
class _FreightStatsPage extends StatefulWidget {
  final _DateRange range;
  const _FreightStatsPage({required this.range});
  @override
  State<_FreightStatsPage> createState() => _FreightStatsPageState();
}

class _FreightStatsPageState extends State<_FreightStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<Map<String, Object?>> _records = [];
  List<Map<String, Object?>> _orderFreights = [];
  int _total = 0, _sale = 0, _purchase = 0, _returns = 0;
  int _financeExpense = 0, _financeIncome = 0;
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['订单运费', '销售运费', '进货运费', '财务运费'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final orders = await DB.orders(fromMs: period.fromMs, toMs: period.toMs);
    final records = await DB.raw(
        "SELECT * FROM finance WHERE date>=? AND date<=? "
        "AND (category LIKE '%运费%' OR remark LIKE '%运费%') "
        "ORDER BY date DESC, id DESC",
        [period.fromMs, period.toMs]);
    if (!mounted || token != _loadToken) return;
    var total = 0, sale = 0, purchase = 0, returns = 0;
    final totalV = _zeros(period),
        saleV = _zeros(period),
        purchaseV = _zeros(period),
        financeV = _zeros(period);
    final orderFreights = <Map<String, Object?>>[];
    for (final o in orders) {
      final f = asInt(o['freight_cents']);
      if (f == 0) continue;
      orderFreights.add(o);
      total += f;
      final ms = asInt(o['date']);
      _addBucket(period, totalV, ms, f / 100);
      if (o['kind'] == OrderKind.sale) {
        sale += f;
        _addBucket(period, saleV, ms, f / 100);
      } else if (o['kind'] == OrderKind.purchase) {
        purchase += f;
        _addBucket(period, purchaseV, ms, f / 100);
      } else {
        returns += f;
      }
    }
    var expense = 0, income = 0;
    for (final f in records) {
      final amount = asInt(f['amount_cents']);
      if (f['kind'] == 'income') {
        income += amount;
        _addBucket(period, financeV, asInt(f['date']), -amount / 100);
      } else {
        expense += amount;
        _addBucket(period, financeV, asInt(f['date']), amount / 100);
      }
    }
    setState(() {
      _orderFreights = orderFreights;
      _records = records;
      _total = total;
      _sale = sale;
      _purchase = purchase;
      _returns = returns;
      _financeExpense = expense;
      _financeIncome = income;
      _series = [
        _points(period, totalV),
        _points(period, saleV),
        _points(period, purchaseV),
        _points(period, financeV),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('订单运费', _fmtInt(_total)),
          ('销售运费', _fmtInt(_sale)),
          ('进货运费', _fmtInt(_purchase)),
          ('退货运费', _fmtInt(_returns)),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _moneyFmt,
        below: [
          const SizedBox(height: 8),
          greyBand('订单运费明细'),
          if (_orderFreights.isEmpty) _emptyHint('该区间暂无订单运费'),
          for (final o in _orderFreights) ...[
            _rankTile(
              title:
                  '${OrderKind.label(asStr(o['kind']))} #${asInt(o['id'])} · ${asStr(o['partner_name']).isEmpty ? '散客' : asStr(o['partner_name'])}${asStr(o['tag']).isEmpty ? '' : ' · ${asStr(o['tag'])}'}',
              subtitle: fmtDate(asInt(o['date'])),
              trailing: _fmtInt(asInt(o['freight_cents'])),
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => OrderDetailPage(order: o)));
                _load();
              },
            ),
            _rankDivider(),
          ],
          greyBand(
              '财务运费记录（净支出 ${_fmtInt(_financeExpense - _financeIncome)}，与订单运费并列勿相加）'),
          if (_records.isEmpty) _emptyHint('该区间暂无运费记录'),
          for (final f in _records) ...[
            _rankTile(
              title:
                  '${f['kind'] == 'income' ? '收入' : '支出'} · ${asStr(f['category']).isEmpty ? '未分类' : asStr(f['category'])}',
              subtitle:
                  '${fmtDate(asInt(f['date']))}${asStr(f['remark']).isEmpty ? '' : '  ${asStr(f['remark'])}'}',
              trailing: _fmtInt(asInt(f['amount_cents'])),
              onTap: () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const FinancePage()));
                _load();
              },
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 库存统计：同销售页风格。两列为当前库存核心指标，
/// 切换按钮+柱状图为区间库存变动（入库/出库/净变动/变动次数，真实流水），
/// 下方库存排行由低到高，点行看该商品变动记录。
class _InventoryStatsPage extends StatefulWidget {
  final _DateRange range;
  const _InventoryStatsPage({required this.range});
  @override
  State<_InventoryStatsPage> createState() => _InventoryStatsPageState();
}

class _InventoryStatsPageState extends State<_InventoryStatsPage> {
  late _PeriodRange _period = _PeriodRange.fromHome(widget.range);
  int _metric = 0;
  int _loadToken = 0;
  List<Map<String, Object?>> _products = [];
  Map<int, double> _owed = {};
  int _stockValue = 0;
  double _threshold = 5;
  late List<List<_ChartPoint>> _series = _zeroSeries(_period, 4);

  static const _labels = ['入库数量', '出库数量', '净变动', '变动次数'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _setPeriod(_PeriodRange p) {
    setState(() {
      _period = p;
      _series = _zeroSeries(p, 4);
    });
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final period = _period;
    final products = await DB.products(order: 'stock ASC');
    final value = await DB.stockCostValue();
    final owed = await DB.productOwedQty();
    final threshold =
        double.tryParse(await DB.setting('low_stock_threshold') ?? '5') ?? 5;
    final logs = await DB.q('stock_logs',
        where: 'date>=? AND date<=?',
        whereArgs: [period.fromMs, period.toMs]);
    if (!mounted || token != _loadToken) return;
    final inV = _zeros(period),
        outV = _zeros(period),
        netV = _zeros(period),
        countV = _zeros(period);
    for (final l in logs) {
      final delta = asDouble(l['delta']);
      final ms = asInt(l['date']);
      if (delta > 0) _addBucket(period, inV, ms, delta);
      if (delta < 0) _addBucket(period, outV, ms, -delta);
      _addBucket(period, netV, ms, delta);
      _addBucket(period, countV, ms, 1);
    }
    setState(() {
      _products = products;
      _stockValue = value;
      _owed = owed;
      _threshold = threshold;
      _series = [
        _points(period, inV),
        _points(period, outV),
        _points(period, netV),
        _points(period, countV),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final totalQty =
        _products.fold<double>(0, (s, e) => s + asDouble(e['stock']));
    final zeroCount =
        _products.where((e) => asDouble(e['stock']) <= 0).length;
    final lowCount = _products
        .where((e) =>
            asDouble(e['stock']) > 0 && asDouble(e['stock']) <= _threshold)
        .length;
    final owedTotal = _owed.values.fold<double>(0, (s, v) => s + v);
    return Scaffold(
      backgroundColor: kPageBg,
      appBar: _statsAppBar(context, _period, _setPeriod),
      body: _statsBody(
        context: context,
        period: _period,
        onPeriod: _setPeriod,
        onRefresh: _load,
        metrics: [
          ('库存成本总值', _fmtInt(_stockValue)),
          ('库存总数量', fmtQty(totalQty)),
          ('商品种类', '${_products.length}'),
          ('库存预警', '$lowCount'),
        ],
        switchLabels: _labels,
        metricIndex: _metric,
        onMetric: (i) => setState(() => _metric = i),
        points: _series[_metric],
        chartFormat: _metric == 3 ? _countFmt : fmtQty,
        below: [
          const SizedBox(height: 8),
          greyBand(
              '库存排行（由低到高）· 无库存 $zeroCount 种 · 欠货 ${fmtQty(owedTotal)}'),
          if (_products.isEmpty) _emptyHint('暂无商品'),
          for (final pr in _products) ...[
            _rankTile(
              leading: ThumbImage(asStr(pr['image_path']), size: 40),
              title: asStr(pr['name']),
              subtitle:
                  '货号 ${asStr(pr['sku'])}${asStr(pr['spec']).isEmpty ? '' : '  ${asStr(pr['spec'])}'}${asStr(pr['warehouse']).isEmpty ? '' : '  仓库 ${asStr(pr['warehouse'])}'}${(_owed[asInt(pr['id'])] ?? 0) > 0 ? '  欠货 ${fmtQty(_owed[asInt(pr['id'])] ?? 0)}' : ''}',
              trailing:
                  '${fmtQty(asDouble(pr['stock']))}${asStr(pr['unit']).isEmpty ? '' : ' ${asStr(pr['unit'])}'}',
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => StockLogsPage(
                            productId: asInt(pr['id']),
                            title: asStr(pr['name']))));
                _load();
              },
            ),
            _rankDivider(),
          ],
        ],
      ),
    );
  }
}

/// 库存：当前/入库/出库/调整/盘点/变动记录/成本统计
class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});
  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  List<Map<String, Object?>> _products = [];
  Map<int, int> _costs = {};
  int _stockValue = 0;
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final products = await DB.products(keyword: _keyword, order: 'stock ASC');
    final cid = await DB.costLevelId();
    final costs = <int, int>{};
    for (final pr in products) {
      final prices = await DB.productPrices(asInt(pr['id']));
      costs[asInt(pr['id'])] = cid == null ? 0 : (prices[cid] ?? 0);
    }
    final value = await DB.stockCostValue();
    if (!mounted) return;
    setState(() {
      _products = products;
      _costs = costs;
      _stockValue = value;
    });
  }

  Future<void> _adjust(Map<String, Object?> pr, {required bool check}) async {
    final input = await inputDialog(
      context,
      check ? '盘点「${asStr(pr['name'])}」' : '调整库存「${asStr(pr['name'])}」',
      hint: check
          ? '实际库存数量（当前 ${fmtQty(asDouble(pr['stock']))}）'
          : '调整后库存数量（当前 ${fmtQty(asDouble(pr['stock']))}）',
      initial: fmtQty(asDouble(pr['stock'])),
    );
    if (input == null) return;
    final qty = double.tryParse(input.trim());
    if (qty == null) {
      if (mounted) toast(context, '数量不正确');
      return;
    }
    await DB.adjustStock(asInt(pr['id']), qty, check ? '盘点' : '库存调整');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final totalQty =
        _products.fold<double>(0, (s, e) => s + asDouble(e['stock']));
    return Scaffold(
      appBar: orangeAppBar('库存管理', actions: [
        IconButton(
          icon: const Icon(Icons.history),
          tooltip: '变动记录',
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const StockLogsPage())),
        ),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: const InputDecoration(
              hintText: '搜索商品名称 / 规格 / 仓库',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) {
              _keyword = v.trim();
              _load();
            },
          ),
        ),
        greyBand(
            '共 ${_products.length} 种商品，总数量 ${fmtQty(totalQty)}，库存成本总值 ${_fmtInt(_stockValue)}'),
        Expanded(
          child: ListView.separated(
            itemCount: _products.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (c, i) {
              final pr = _products[i];
              final stock = asDouble(pr['stock']);
              final cost = _costs[asInt(pr['id'])] ?? 0;
              return ListTile(
                leading: ThumbImage(asStr(pr['image_path'])),
                title: Text(asStr(pr['name'])),
                subtitle: Text(
                    '货号 ${asStr(pr['sku'])}${asStr(pr['spec']).isEmpty ? '' : '  ${asStr(pr['spec'])}'}${asStr(pr['warehouse']).isEmpty ? '' : '  仓库 ${asStr(pr['warehouse'])}'}  成本 ${_fmtInt(cost)}  金额 ${_fmtInt((stock * cost).round())}'),
                trailing: Text(
                    '${fmtQty(stock)}${asStr(pr['unit']).isEmpty ? '' : ' ${asStr(pr['unit'])}'}',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: stock <= 0 ? Colors.red : kOrangeDark)),
                onTap: () async {
                  final action = await showModalBottomSheet<String>(
                    context: context,
                    builder: (c) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        ListTile(
                            title: const Text('库存调整'),
                            onTap: () => Navigator.pop(c, 'adjust')),
                        ListTile(
                            title: const Text('盘点'),
                            onTap: () => Navigator.pop(c, 'check')),
                        ListTile(
                            title: const Text('变动记录'),
                            onTap: () => Navigator.pop(c, 'logs')),
                      ]),
                    ),
                  );
                  if (!mounted || action == null) return;
                  if (action == 'adjust') _adjust(pr, check: false);
                  if (action == 'check') _adjust(pr, check: true);
                  if (action == 'logs') {
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => StockLogsPage(
                                productId: asInt(pr['id']),
                                title: asStr(pr['name']))));
                  }
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

class StockLogsPage extends StatefulWidget {
  final int? productId;
  final String? title;
  const StockLogsPage({super.key, this.productId, this.title});
  @override
  State<StockLogsPage> createState() => _StockLogsPageState();
}

class _StockLogsPageState extends State<StockLogsPage> {
  List<Map<String, Object?>> _logs = [];
  String _filter = 'all'; // all/in/out

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final where = <String>[];
    final args = <Object?>[];
    if (widget.productId != null) {
      where.add('product_id=?');
      args.add(widget.productId);
    }
    if (_filter == 'in') where.add('delta>0');
    if (_filter == 'out') where.add('delta<0');
    final logs = await DB.q('stock_logs',
        where: where.isEmpty ? null : where.join(' AND '),
        whereArgs: args,
        order: 'date DESC, id DESC',
        limit: 500);
    if (mounted) setState(() => _logs = logs);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Scaffold(
      appBar: orangeAppBar(widget.title == null ? '库存变动记录' : '${widget.title} · 变动'),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 8, children: [
            for (final e in const [('all', '全部'), ('in', '入库'), ('out', '出库')])
              ChoiceChip(
                label: Text(e.$2),
                selected: _filter == e.$1,
                selectedColor: kOrange.withOpacity(0.25),
                onSelected: (_) {
                  setState(() => _filter = e.$1);
                  _load();
                },
              ),
          ]),
        ),
        Expanded(
          child: _logs.isEmpty
              ? const Center(child: Text('暂无变动记录'))
              : ListView.separated(
                  itemCount: _logs.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final l = _logs[i];
                    final delta = asDouble(l['delta']);
                    return ListTile(
                      title: Text(asStr(l['product_name'])),
                      subtitle: Text(
                          '${fmtDateTime(asInt(l['date']))}  ${asStr(l['reason'])}'),
                      trailing: Text(
                        '${delta > 0 ? '+' : ''}${fmtQty(delta)}\n余 ${fmtQty(asDouble(l['stock_after']))}',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            color: delta >= 0 ? Colors.green : Colors.red),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// 财务：收入/支出费用、销售收入/采购支出、客户收款/供应商付款、应收应付、分类统计
class FinancePage extends StatefulWidget {
  const FinancePage({super.key});
  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> {
  List<Map<String, Object?>> _finance = [];
  List<Map<String, Object?>> _payments = [];
  Map<String, int> _month = {};
  Map<String, int> _debts = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final month = await DB.summary(
        startOfDay(DateTime(now.year, now.month, 1)), endOfDay(now));
    final debts = await DB.totalDebts();
    final finance = await DB.q('finance', order: 'date DESC, id DESC');
    final payments = await DB.q('payments', order: 'date DESC, id DESC', limit: 200);
    if (!mounted) return;
    setState(() {
      _month = month;
      _debts = debts;
      _finance = finance;
      _payments = payments;
    });
  }

  Future<void> _addFinance(String kind) async {
    final catCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final remarkCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(kind == 'income' ? '新增收入' : '新增支出费用'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: catCtrl,
              decoration: const InputDecoration(labelText: '分类（如 房租/运费/其他）')),
          TextField(
              controller: amountCtrl,
              keyboardType: moneyKeyboard,
              decoration: const InputDecoration(labelText: '金额（元）')),
          TextField(
              controller: remarkCtrl,
              decoration: const InputDecoration(labelText: '备注')),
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
      final amount = parseMoney(amountCtrl.text);
      if (amount == null || amount <= 0) {
        if (mounted) toast(context, '金额不正确');
      } else {
        await DB.insert('finance', {
          'kind': kind,
          'category': catCtrl.text.trim(),
          'amount_cents': amount,
          'date': DateTime.now().millisecondsSinceEpoch,
          'remark': remarkCtrl.text.trim(),
        });
        _load();
      }
    }
    catCtrl.dispose();
    amountCtrl.dispose();
    remarkCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    // 分类统计
    final catStats = <String, int>{};
    for (final f in _finance) {
      final key =
          '${f['kind'] == 'income' ? '收入' : '支出'} · ${asStr(f['category']).isEmpty ? '未分类' : asStr(f['category'])}';
      catStats[key] = (catStats[key] ?? 0) + asInt(f['amount_cents']);
    }
    return Scaffold(
      appBar: orangeAppBar('财务收支'),
      body: ListView(children: [
        greyBand('本月'),
        ListTile(dense: true, title: const Text('销售收入（净）'),
            trailing: Text(_fmtInt(_month['netSales'] ?? 0))),
        ListTile(dense: true, title: const Text('采购支出（净）'),
            trailing: Text(_fmtInt(
                (_month['purchase'] ?? 0) - (_month['purchaseReturn'] ?? 0)))),
        ListTile(dense: true, title: const Text('客户收款'),
            trailing: Text(_fmtInt(_month['received'] ?? 0))),
        ListTile(dense: true, title: const Text('供应商付款'),
            trailing: Text(_fmtInt(_month['paidOut'] ?? 0))),
        ListTile(dense: true, title: const Text('其他收入'),
            trailing: Text(_fmtInt(_month['income'] ?? 0))),
        ListTile(dense: true, title: const Text('费用支出'),
            trailing: Text(_fmtInt(_month['expense'] ?? 0))),
        greyBand('应收应付（当前欠款）'),
        ListTile(dense: true, title: const Text('应收欠款'),
            trailing: Text(_fmtInt(_debts['receivable'] ?? 0),
                style: const TextStyle(color: Colors.red))),
        ListTile(dense: true, title: const Text('应付欠款'),
            trailing: Text(_fmtInt(_debts['payable'] ?? 0),
                style: const TextStyle(color: Colors.red))),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: kOrange, foregroundColor: Colors.white),
                onPressed: () => _addFinance('income'),
                child: const Text('新增收入'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _addFinance('expense'),
                child: const Text('新增支出'),
              ),
            ),
          ]),
        ),
        greyBand('收支分类统计'),
        for (final e in catStats.entries)
          ListTile(dense: true, title: Text(e.key), trailing: Text(_fmtInt(e.value))),
        greyBand('收入支出记录'),
        for (final f in _finance)
          ListTile(
            title: Text(
                '${f['kind'] == 'income' ? '收入' : '支出'} · ${asStr(f['category'])}'),
            subtitle: Text(
                '${fmtDate(asInt(f['date']))}  ${asStr(f['remark'])}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_fmtInt(asInt(f['amount_cents'])),
                  style: TextStyle(
                      color: f['kind'] == 'income' ? Colors.green : Colors.red)),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () async {
                  if (await confirm(context, '删除记录', '确定删除这条收支记录吗？')) {
                    await DB.delete('finance', asInt(f['id']));
                    _load();
                  }
                },
              ),
            ]),
          ),
        greyBand('收款 / 付款记录'),
        for (final p in _payments)
          ListTile(
            dense: true,
            title: Text(
                '${p['kind'] == 'receive' ? '客户收款' : '供应商付款'} · ${asStr(p['partner_name'])}'),
            subtitle: Text(fmtDate(asInt(p['date']))),
            trailing: Text(_fmtInt(asInt(p['amount_cents']))),
          ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
