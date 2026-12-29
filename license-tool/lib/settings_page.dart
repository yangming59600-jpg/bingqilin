import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import 'license_service.dart';
import 'store.dart';
import 'theme.dart';

/// 设置页：首项界面风格（与冰淇淋「我的/设置」首项位置一致，6 套只换颜色），
/// 其后私钥导入/备份/恢复/清除，记录备份导出/导入。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _privateKeyController = TextEditingController();
  bool _hasKey = false;
  bool _busy = false;
  int _recordCount = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    LicenseStore.instance.changes.addListener(_refresh);
  }

  @override
  void dispose() {
    LicenseStore.instance.changes.removeListener(_refresh);
    _privateKeyController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final has = await LicenseStore.instance.hasPrivateKey();
    final count = await LicenseStore.instance.recordCount();
    if (!mounted) return;
    setState(() {
      _hasKey = has;
      _recordCount = count;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) showSnack(context, e.message);
    } catch (e) {
      if (mounted) showSnack(context, '操作失败，请检查文件后重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importPrivateKeyFromPaste() async {
    final input = _privateKeyController.text.trim();
    if (input.isEmpty) {
      showSnack(context, '请先粘贴私钥（64 位十六进制）再导入。');
      return;
    }
    if (_hasKey) {
      final ok = await confirmDialog(
        context,
        title: '覆盖已有私钥？',
        content: '本机已经导入过私钥。继续导入会覆盖它，'
            '请确认粘贴的是正确的冰淇淋授权私钥。',
        confirmText: '覆盖导入',
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      await LicenseStore.instance.savePrivateKey(input);
      _privateKeyController.clear();
      if (mounted) {
        showSnack(context, '私钥导入成功，已与冰淇淋软件公钥校验一致，可以生成激活码了。');
      }
    });
  }

  Future<void> _pastePrivateKey() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      showSnack(context, '剪贴板是空的。');
      return;
    }
    setState(() => _privateKeyController.text = text);
  }

  Future<void> _importPrivateKeyFromFile() async {
    if (_hasKey) {
      final ok = await confirmDialog(
        context,
        title: '覆盖已有私钥？',
        content: '本机已经导入过私钥。从备份文件恢复会覆盖它。',
        confirmText: '继续恢复',
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      final text = await LicenseStore.instance.pickTextFile();
      if (text == null) return;
      await LicenseStore.instance.savePrivateKey(text);
      if (mounted) showSnack(context, '私钥已从备份文件恢复，并校验通过。');
    });
  }

  Future<void> _exportPrivateKey() async {
    final ok = await confirmDialog(
      context,
      title: '导出私钥备份？',
      content: '备份文件包含私钥原文，拿到它的人可以任意生成激活码。\n'
          '请只保存到自己可控的安全位置（如加密盘/密码管理器），'
          '不要发给客户，不要存到公开网盘。',
      confirmText: '我明白，导出',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      await LicenseStore.instance.exportPrivateKeyBackup();
    });
  }

  Future<void> _clearPrivateKey() async {
    final ok = await confirmDialog(
      context,
      title: '清除本机私钥？',
      content: '清除后本机将无法生成激活码，直到重新导入私钥。\n'
          '授权记录不受影响。请确认你另有私钥备份。',
      confirmText: '清除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      await LicenseStore.instance.clearPrivateKey();
      if (mounted) showSnack(context, '本机私钥已清除。');
    });
  }

  Future<void> _exportRecords() async {
    await _run(() async {
      await LicenseStore.instance.exportRecordsBackup();
    });
  }

  Future<void> _importRecords() async {
    await _run(() async {
      final text = await LicenseStore.instance.pickTextFile();
      if (text == null) return;
      final (added, skipped) =
          await LicenseStore.instance.importRecordsBackup(text);
      if (mounted) {
        showSnack(
          context,
          '记录导入完成：新增 $added 条，跳过 $skipped 条（重复或无效）。',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        // 首项：界面风格（原版式扁平列表行，与冰淇淋「我的」首项一致）
        Container(
          color: Colors.white,
          child: ListTile(
            leading: Icon(Icons.palette_outlined, color: kBingQiLinOrange),
            title: const Text('界面风格'),
            subtitle: Text('当前：${uiPalette.name}，只换颜色不换样子'),
            trailing: const Icon(Icons.chevron_right, color: Colors.black38),
            onTap: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => UiThemePage(
                          onSelect: (id) => LicenseStore.instance
                              .writeSetting('ui_theme', id))));
              if (mounted) setState(() {});
            },
          ),
        ),
        const SizedBox(height: 20),
        _buildKeyStatusCard(),
        const SizedBox(height: 20),
        _sectionTitle(_hasKey ? '重新导入私钥' : '导入私钥（首次使用）'),
        const Text(
          '粘贴冰淇淋授权私钥种子（32 字节，64 位十六进制）。'
          '导入时会校验它派生的公钥必须与冰淇淋软件内置公钥一致，不符拒绝。'
          '私钥只保存在本机应用沙盒内，不会上传（本工具纯离线）。',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _privateKeyController,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: '粘贴 64 位私钥（十六进制）',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: '粘贴',
              icon: const Icon(Icons.content_paste),
              onPressed: _pastePrivateKey,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _importPrivateKeyFromPaste,
          icon: const Icon(Icons.key),
          label: const Text('校验并导入私钥'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle('私钥备份与恢复'),
        const Text(
          '换手机或重装工具前，先导出私钥备份并妥善保管；'
          '新手机上用「从备份文件恢复私钥」导入。'
          '私钥丢了将无法再生成任何激活码，请务必留一份安全备份。',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: (_busy || !_hasKey) ? null : _exportPrivateKey,
          icon: const Icon(Icons.ios_share),
          label: const Text('导出备份私钥（文件分享）'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _importPrivateKeyFromFile,
          icon: const Icon(Icons.file_open),
          label: const Text('从备份文件恢复私钥'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: (_busy || !_hasKey) ? null : _clearPrivateKey,
          icon: const Icon(Icons.key_off, color: Colors.red),
          label: const Text(
            '清除本机私钥',
            style: TextStyle(color: Colors.red),
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle('授权记录备份（双端互通）'),
        Text(
          '当前共 $_recordCount 条记录。导出备份文件后可在苹果/安卓之间互通导入，'
          '合并导入按激活码去重。记录备份不含私钥。',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _exportRecords,
          icon: const Icon(Icons.ios_share),
          label: const Text('导出记录备份'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _importRecords,
          icon: const Icon(Icons.file_open),
          label: const Text('导入记录备份'),
        ),
        const SizedBox(height: 20),
        _sectionTitle('安全说明'),
        const Text(
          '· 本工具仅供授权方本人使用，不要把装有私钥的工具发给客户。\n'
          '· 私钥明文保存在本机应用沙盒数据库里，靠系统沙盒和手机锁屏保护；'
          '手机被解锁、刷机/越狱或整机备份被提取时私钥可能泄露，请设锁屏密码。\n'
          '· 纯离线激活无法远程撤销已发出的激活码，也不能绝对防破解；'
          '到期与机器码校验在冰淇淋软件本地完成。\n'
          '· 冰淇淋软件内置公钥：',
        ),
        const SizedBox(height: 6),
        const SelectableText(
          LicenseService.expectedPublicKeyHex,
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildKeyStatusCard() {
    return Card(
      color: _hasKey ? null : kBingQiLinOrangeLight,
      child: ListTile(
        leading: Icon(
          _hasKey ? Icons.verified_user : Icons.key_off,
          color: kBingQiLinOrangeDark,
        ),
        title: Text(_hasKey ? '私钥已导入' : '私钥未导入'),
        subtitle: Text(
          _hasKey
              ? '已与冰淇淋软件公钥校验一致，可以离线生成激活码。'
              : '导入私钥后才能生成激活码。',
        ),
      ),
    );
  }
}
