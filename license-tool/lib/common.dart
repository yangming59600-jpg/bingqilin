import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'theme.dart';

/// 界面风格主题色（默认原版橙，设置→界面风格可切换）。
Color get kBingQiLinOrange => uiPalette.primary;
Color get kBingQiLinOrangeDark => uiPalette.dark;
Color get kBingQiLinOrangeLight => uiPalette.pale;

String formatDateTime(int unixSec) {
  if (unixSec == 0) return '永久';
  final t = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}';
}

String formatDate(int unixSec) {
  if (unixSec == 0) return '永久';
  final t = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}';
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<void> copyText(
  BuildContext context,
  String text,
  String doneMessage,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showSnack(context, doneMessage);
}

Future<void> shareText(String text) async {
  await Share.share(text);
}

/// 确认对话框，返回 true 表示确认。
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String content,
  String confirmText = '确定',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(content),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: Colors.red)
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmText),
        ),
      ],
    ),
  );
  return result ?? false;
}
