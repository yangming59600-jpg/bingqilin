import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../services.dart';
import 'common.dart';

/// 激活页：机器码一键复制、激活码输入、立即激活。
/// 到期/时间异常时锁定业务，但仍可导出备份、续期激活。
class ActivationPage extends StatefulWidget {
  final ActivationStatus status;
  final VoidCallback onActivated;
  const ActivationPage(
      {super.key, required this.status, required this.onActivated});
  @override
  State<ActivationPage> createState() => _ActivationPageState();
}

class _ActivationPageState extends State<ActivationPage> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_code.text.trim().isEmpty) {
      toast(context, '请输入激活码');
      return;
    }
    setState(() => _busy = true);
    final err = await Activation.activate(_code.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      toast(context, err);
    } else {
      toast(context, '激活成功');
      widget.onActivated();
    }
  }

  Future<void> _exportBackup() async {
    final f = await Backup.exportToFile();
    await Files.shareFile(f.path, text: '冰淇淋备份');
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    final s = widget.status;
    final String notice;
    if (s.timeRollback) {
      notice = '检测到系统时间异常（倒退超过1天），请校准系统时间后重新打开。';
    } else if (s.expired) {
      notice =
          '授权已于 ${fmtDate(s.exp * 1000)} 到期，业务已锁定。每个激活码只能使用一次，输入新的激活码即可续期；到期期间仍可导出备份。';
    } else {
      notice = '冰淇淋为离线授权软件，一机一码，每个激活码只能使用一次。请把机器码发给授权方获取激活码。';
    }
    return Scaffold(
      appBar: orangeAppBar('冰淇淋 · 激活'),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(height: 24),
          Icon(Icons.eco_outlined, size: 64, color: kOrange),
          const SizedBox(height: 12),
          const Center(
              child: Text('冰淇淋',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
          const SizedBox(height: 16),
          Text(notice, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 24),
          const Text('机器码', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: kGreyBand,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Expanded(
                child: Text(s.machineCode,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: 1)),
              ),
              IconButton(
                icon: Icon(Icons.copy, color: kOrangeDark),
                tooltip: '复制机器码',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: s.machineCode));
                  if (mounted) toast(context, '机器码已复制');
                },
              ),
            ]),
          ),
          const SizedBox(height: 24),
          const Text('激活码', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _code,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: '粘贴激活码',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kOrange,
                foregroundColor: Colors.white,
                shape:
                    RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              onPressed: _busy ? null : _activate,
              child: Text(_busy ? '正在激活…' : '立即激活',
                  style: const TextStyle(fontSize: 16)),
            ),
          ),
          if (s.activated) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              icon: const Icon(Icons.backup_outlined),
              label: const Text('导出备份（到期也可导出）'),
              onPressed: _exportBackup,
            ),
          ],
        ],
      ),
    );
  }
}
