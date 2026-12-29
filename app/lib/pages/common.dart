import 'dart:io';

import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../services.dart';

// 界面风格主题色（默认原版橙，可在我的→界面风格切换，即时生效）
Color get kOrange => uiPalette.primary;
Color get kOrangeDark => uiPalette.dark;
Color get kGreyBand => uiPalette.greyBand;
Color get kPaleOrange => uiPalette.pale;
Color get kTextGrey => uiPalette.subInk; // 次级灰字随界面风格走
Color get kDivider => uiPalette.divider;
LinearGradient get kOrangeGradient => LinearGradient(
      colors: uiPalette.gradient,
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );

/// 顶栏：所有主题均为主题色底+白字（与原版橙同一形态，只换颜色）
AppBar orangeAppBar(String title,
    {List<Widget>? actions, Widget? leading, Widget? titleWidget}) {
  // 不写死颜色：走全局 appBarTheme，换主题时所有已打开页面顶栏即时跟随。
  return AppBar(
    centerTitle: true,
    elevation: 0,
    leading: leading,
    title: titleWidget ?? Text(title),
    actions: actions,
  );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}

Future<bool> confirm(BuildContext context, String title, String content) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      title: Text(title),
      content: Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
        TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('确定', style: TextStyle(color: kOrangeDark))),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> inputDialog(BuildContext context, String title,
    {String hint = '', String initial = '', bool obscure = false}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      title: Text(title),
      content: TextField(
        controller: ctrl,
        obscureText: obscure,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        TextButton(
            onPressed: () => Navigator.pop(c, ctrl.text),
            child: Text('确定', style: TextStyle(color: kOrangeDark))),
      ],
    ),
  );
}

/// 灰分隔带
Widget greyBand([String? text]) => Container(
      width: double.infinity,
      color: kGreyBand,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: text == null
          ? const SizedBox(height: 2)
          : Text(text, style: TextStyle(color: kTextGrey, fontSize: 13)),
    );

/// 表单行：左标签右输入（原版扁平风格）
Widget formRow(String label, Widget field) => Container(
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kDivider))),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(children: [
        SizedBox(
            width: 104,
            child: Text(label, style: const TextStyle(fontSize: 15, color: Color(0xFF222222)))),
        Expanded(child: field),
      ]),
    );

Widget plainField(TextEditingController ctrl,
    {String hint = '',
    TextInputType? keyboard,
    int maxLines = 1,
    ValueChanged<String>? onChanged}) {
  return TextField(
    controller: ctrl,
    keyboardType: keyboard,
    maxLines: maxLines,
    onChanged: onChanged,
    style: const TextStyle(fontSize: 15, color: Color(0xFF222222)),
    decoration: InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF999999), fontSize: 15),
      border: InputBorder.none,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 10),
    ),
  );
}

const moneyKeyboard = TextInputType.numberWithOptions(decimal: true, signed: true);

/// 商品缩略图（本地图片，无图显示占位）
class ThumbImage extends StatelessWidget {
  final String imageName;
  final double size;
  const ThumbImage(this.imageName, {super.key, this.size = 48});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    if (imageName.isEmpty) {
      return Container(
        width: size,
        height: size,
        color: kGreyBand,
        child: Icon(Icons.image_outlined, color: Colors.black26, size: size * 0.5),
      );
    }
    return FutureBuilder<String>(
      future: Files.imageFullPath(imageName),
      builder: (c, snap) {
        if (!snap.hasData || snap.data!.isEmpty) {
          return Container(width: size, height: size, color: kGreyBand);
        }
        return Image.file(
          File(snap.data!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
              width: size,
              height: size,
              color: kGreyBand,
              child: const Icon(Icons.broken_image_outlined, color: Colors.black26)),
        );
      },
    );
  }
}

/// 底部保存按钮（原版式扁平主题色按钮，小圆角）
Widget bottomSaveButton(String text, VoidCallback onTap) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: kOrange,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            onPressed: onTap,
            child: Text(text, style: const TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );

/// 日期选择行
class DateRow extends StatelessWidget {
  final String label;
  final DateTime date;
  final ValueChanged<DateTime> onChanged;
  const DateRow(
      {super.key, required this.label, required this.date, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return formRow(
      label,
      InkWell(
        onTap: () async {
          final d = await showDatePicker(
            context: context,
            locale: const Locale('zh', 'CN'),
            helpText: '选择日期',
            cancelText: '取消',
            confirmText: '确定',
            initialDate: date,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
          );
          if (d != null) onChanged(d);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Text(fmtDate(date.millisecondsSinceEpoch)),
            const Spacer(),
            const Icon(Icons.chevron_right, color: Colors.black38),
          ]),
        ),
      ),
    );
  }
}


/// 搜索框：浅灰扁平条（小圆角）+ 放大镜
Widget searchBar(String hint, ValueChanged<String> onChanged) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Container(
        height: 38,
        decoration: BoxDecoration(
          color: kGreyBand,
          borderRadius: BorderRadius.circular(4),
        ),
        child: TextField(
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF999999), fontSize: 14),
            prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF999999)),
            border: InputBorder.none,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
          onChanged: onChanged,
        ),
      ),
    );

/// 分类页签：文字 + 选中主题色字主题色下划线，横向滚动
Widget tabRow(List<String> labels, int selected, ValueChanged<int> onTap) =>
    Container(
      height: 42,
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kDivider))),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: labels.length,
        separatorBuilder: (_, __) => const SizedBox(width: 4),
        itemBuilder: (c, i) {
          final sel = i == selected;
          return InkWell(
            onTap: () => onTap(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: sel ? kOrange : Colors.transparent, width: 2.5)),
              ),
              child: Text(labels[i],
                  style: TextStyle(
                      fontSize: 15,
                      color: sel ? kOrangeDark : Color(0xFF444444),
                      fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
            ),
          );
        },
      ),
    );

/// 浅色小圆角图标块（统计/我的入口）
Widget paleIcon(IconData icon, {double size = 40}) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: kPaleOrange, borderRadius: BorderRadius.circular(4)),
      child: Icon(icon, color: kOrange, size: size * 0.55),
    );

/// 主题色描边小标签（如订单类型）
Widget tagChip(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: kOrange),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text,
          style: TextStyle(color: kOrangeDark, fontSize: 11)),
    );

/// 空状态：灰图标 + 灰字
Widget emptyView(String text, {IconData icon = Icons.inbox_outlined}) => Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 56, color: const Color(0xFFCCCCCC)),
        const SizedBox(height: 10),
        Text(text, style: TextStyle(color: kTextGrey, fontSize: 14)),
      ]),
    );


Color get kPageBg => uiPalette.pageBg;
Color get kInk => uiPalette.ink;
Color get kSubInk => uiPalette.subInk;

/// 金额原版卡片口径：整数元不带小数（¥800），有分显示两位。
String fmtYuan(int cents) {
  final neg = cents < 0;
  final v = cents.abs();
  final body = v % 100 == 0
      ? '${v ~/ 100}'
      : '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
  return '${neg ? '-' : ''}¥$body';
}

/// 不带 ¥ 的整数元（客户标签 欠款:800）
String yuanText(int cents) => fmtYuan(cents).replaceAll('¥', '');

/// 顶栏下方三格统计条（商品/客户，布局同原版），浅色底、选中主题色，扁平小圆角。
Widget orangeStatStrip(List<(String, String)> cells, int selected,
    ValueChanged<int> onTap) {
  return Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
    child: Row(children: [
      for (var i = 0; i < cells.length; i++)
        Expanded(
          child: InkWell(
            onTap: () => onTap(i),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(vertical: 5),
              decoration: BoxDecoration(
                color: i == selected
                    ? kOrange
                    : kPaleOrange,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(children: [
                Text(cells[i].$1,
                    style: TextStyle(
                        color: i == selected ? Colors.white : kSubInk,
                        fontSize: 14)),
                Text(cells[i].$2,
                    style: TextStyle(
                        color: i == selected ? Colors.white : kInk,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
    ]),
  );
}

/// 浅灰扁平搜索框（小圆角，可带右侧搜索图标）
Widget greySearchBox(String hint, ValueChanged<String> onChanged,
    {bool searchIconRight = false}) {
  return Container(
    height: 40,
    decoration: BoxDecoration(
        color: kGreyBand, borderRadius: BorderRadius.circular(4)),
    child: TextField(
      style: TextStyle(fontSize: 14, color: kInk),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: kSubInk, fontSize: 14),
        prefixIcon: searchIconRight
            ? null
            : Icon(Icons.search, size: 19, color: kSubInk),
        suffixIcon: searchIconRight
            ? const Icon(Icons.search, size: 19, color: Color(0xFF555555))
            : null,
        border: InputBorder.none,
        isDense: true,
        contentPadding:
            EdgeInsets.fromLTRB(searchIconRight ? 10 : 0, 11, 4, 11),
      ),
      onChanged: onChanged,
    ),
  );
}

/// 原版排序行一项：文字 + ⇅/▼，选中深色加粗
Widget sortHeaderItem(String label, bool active, VoidCallback onTap,
    {String arrow = '⇅'}) {
  return InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(label,
            style: TextStyle(
                fontSize: 15,
                color: active ? kInk : kSubInk,
                fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
        const SizedBox(width: 3),
        Text(arrow,
            style: TextStyle(
                fontSize: 12, color: active ? kInk : kSubInk)),
      ]),
    ),
  );
}

/// 白色扁平卡片（小圆角，细边框，原版式列表卡）
Widget whiteCard({required Widget child, VoidCallback? onTap}) {
  return Container(
    margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
    decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: kDivider)),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    ),
  );
}
