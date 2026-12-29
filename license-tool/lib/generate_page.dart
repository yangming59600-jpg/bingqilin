import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import 'license_service.dart';
import 'models.dart';
import 'store.dart';

/// 生成页：粘贴机器码 → 选天数/永久/续期 → 一键生成 → 复制/分享。
class GeneratePage extends StatefulWidget {
  const GeneratePage({
    super.key,
    this.prefill,
    required this.onGoSettings,
  });

  final RenewPrefill? prefill;
  final VoidCallback onGoSettings;

  @override
  State<GeneratePage> createState() => _GeneratePageState();
}

enum _Mode { normal, permanent, renew }

class _GeneratePageState extends State<GeneratePage> {
  final _machineController = TextEditingController();
  final _customerController = TextEditingController();
  final _noteController = TextEditingController();
  final _customDaysController = TextEditingController();
  final _originalExpController = TextEditingController();

  static const List<int> _presetDays = [7, 15, 30, 60, 90, 180, 365];

  String _platform = 'iOS';
  bool _platformAutoDetected = false;
  bool _platformManuallyChosen = false;
  _Mode _mode = _Mode.normal;
  int? _selectedDays = 30;
  bool _customDays = false;
  bool _renewFromTodayIfExpired = true;

  bool _hasKey = false;
  bool _generating = false;
  String? _resultCode;
  String? _resultSummary;

  @override
  void initState() {
    super.initState();
    _refreshKeyState();
    LicenseStore.instance.changes.addListener(_refreshKeyState);
    final prefill = widget.prefill;
    if (prefill != null) {
      _machineController.text = prefill.machineCode;
      _customerController.text = prefill.customer;
      _noteController.text = prefill.note;
      if (prefill.platform == 'iOS' || prefill.platform == 'Android') {
        _platform = prefill.platform;
      }
      _mode = _Mode.renew;
      if (prefill.originalExp != 0) {
        _originalExpController.text = formatDate(prefill.originalExp);
      }
    }
  }

  @override
  void dispose() {
    LicenseStore.instance.changes.removeListener(_refreshKeyState);
    _machineController.dispose();
    _customerController.dispose();
    _noteController.dispose();
    _customDaysController.dispose();
    _originalExpController.dispose();
    super.dispose();
  }

  Future<void> _refreshKeyState() async {
    final has = await LicenseStore.instance.hasPrivateKey();
    if (mounted) setState(() => _hasKey = has);
  }

  void _onMachineCodeChanged(String value) {
    if (_platformManuallyChosen) return;
    final detected = LicenseService.detectPlatform(value);
    setState(() {
      if (detected != null) {
        _platform = detected;
        _platformAutoDetected = true;
      } else {
        _platformAutoDetected = false;
      }
    });
  }

  Future<void> _pasteMachineCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      showSnack(context, '剪贴板是空的，先复制客户发来的机器码。');
      return;
    }
    _machineController.text = LicenseService.normalizeMachineCode(text);
    _platformManuallyChosen = false;
    _onMachineCodeChanged(_machineController.text);
  }

  Future<void> _pickOriginalExpDate() async {
    final now = DateTime.now();
    final initial = _parseOriginalExp() ?? now;
    final picked = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      cancelText: '取消',
      confirmText: '确定',
      initialDate: initial,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 30),
      helpText: '选择原到期日',
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    setState(() {
      _originalExpController.text =
          '${picked.year}-${two(picked.month)}-${two(picked.day)}';
    });
  }

  /// 原到期日按当天 23:59:59（本地时间）计算。
  DateTime? _parseOriginalExp() {
    final text = _originalExpController.text.trim();
    final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(text);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime(year, month, day, 23, 59, 59);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return date;
  }

  int? _effectiveDays() {
    if (_mode == _Mode.permanent) return 0;
    if (_customDays) {
      final days = int.tryParse(_customDaysController.text.trim());
      if (days == null || days <= 0) return null;
      return days;
    }
    return _selectedDays;
  }

  Future<void> _generate() async {
    // 签发与记录都用去掉平台段的规范机器码，与主 App 显示一致。
    final machineCode =
        LicenseService.canonicalMachineCode(_machineController.text);
    final machineError = LicenseService.validateMachineCode(machineCode);
    if (machineError != null) {
      showSnack(context, machineError);
      return;
    }
    final days = _effectiveDays();
    if (days == null) {
      showSnack(context, '请选择天数，或填写大于 0 的自定义天数。');
      return;
    }

    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    int exp;
    String kind;
    if (_mode == _Mode.permanent) {
      exp = 0;
      kind = 'permanent';
    } else if (_mode == _Mode.renew) {
      final original = _parseOriginalExp();
      if (original == null) {
        showSnack(context, '续期需要填写原到期日（格式 2026-12-31），或点日历选择。');
        return;
      }
      var baseSec = original.millisecondsSinceEpoch ~/ 1000;
      if (_renewFromTodayIfExpired && baseSec < nowSec) {
        baseSec = nowSec;
      }
      exp = baseSec + days * 86400;
      kind = 'renew';
    } else {
      exp = nowSec + days * 86400;
      kind = 'new';
    }

    setState(() => _generating = true);
    try {
      final privateKeyHex =
          await LicenseStore.instance.readPrivateKeyHex();
      if (privateKeyHex == null) {
        if (mounted) {
          showSnack(context, '尚未导入私钥，先到「设置」页导入后再生成。');
          widget.onGoSettings();
        }
        return;
      }
      final code = await LicenseService.issueActivationCode(
        privateKeyHex: privateKeyHex,
        machineCode: machineCode,
        days: days,
        exp: exp,
        iat: nowSec,
      );
      await LicenseStore.instance.insertRecord(
        LicenseRecord(
          machineCode: machineCode,
          platform: _platform,
          customer: _customerController.text.trim(),
          note: _noteController.text.trim(),
          days: days,
          exp: exp,
          iat: nowSec,
          activationCode: code,
          kind: kind,
        ),
      );
      if (!mounted) return;
      final codeId =
          '${LicenseService.decodePayload(code)?['jti'] ?? ''}';
      final codeIdText = codeId.length >= 8
          ? ' · 编号 ${codeId.substring(0, 8).toUpperCase()} · 每台只能用一次'
          : '';
      setState(() {
        _resultCode = code;
        _resultSummary = exp == 0
            ? '$machineCode · ${_platform == 'iOS' ? '苹果' : '安卓'} · 永久授权$codeIdText'
            : '$machineCode · ${_platform == 'iOS' ? '苹果' : '安卓'} · $days 天 · '
                '到期 ${formatDateTime(exp)}$codeIdText';
      });
      showSnack(context, '激活码已生成并保存到记录。');
    } catch (e) {
      if (mounted) showSnack(context, '生成失败，请检查机器码和私钥后重试。');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (!_hasKey) _buildNoKeyBanner(),
        _sectionTitle('机器码'),
        TextField(
          controller: _machineController,
          onChanged: _onMachineCodeChanged,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: 'BQL-XXXX-XXXX-XXXX-XXXX',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: '粘贴',
              icon: const Icon(Icons.content_paste),
              onPressed: _pasteMachineCode,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('平台：'),
            const SizedBox(width: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'iOS', label: Text('苹果')),
                ButtonSegment(value: 'Android', label: Text('安卓')),
              ],
              selected: {_platform},
              onSelectionChanged: (selection) {
                setState(() {
                  _platform = selection.first;
                  _platformManuallyChosen = true;
                  _platformAutoDetected = false;
                });
              },
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _platformAutoDetected
                    ? '已按机器码自动识别'
                    : '机器码无平台段时请手动选',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _sectionTitle('客户'),
        TextField(
          controller: _customerController,
          decoration: const InputDecoration(
            labelText: '客户姓名',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _noteController,
          decoration: const InputDecoration(
            labelText: '备注（可选）',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle('授权时长'),
        SegmentedButton<_Mode>(
          segments: const [
            ButtonSegment(value: _Mode.normal, label: Text('新授权')),
            ButtonSegment(value: _Mode.renew, label: Text('续期')),
            ButtonSegment(value: _Mode.permanent, label: Text('永久')),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) {
            setState(() => _mode = selection.first);
          },
        ),
        if (_mode != _Mode.permanent) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final days in _presetDays)
                ChoiceChip(
                  label: Text('$days 天'),
                  selected: !_customDays && _selectedDays == days,
                  onSelected: (_) {
                    setState(() {
                      _customDays = false;
                      _selectedDays = days;
                    });
                  },
                ),
              ChoiceChip(
                label: const Text('自定义'),
                selected: _customDays,
                onSelected: (_) => setState(() => _customDays = true),
              ),
            ],
          ),
          if (_customDays) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _customDaysController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '自定义天数',
                suffixText: '天',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ],
        if (_mode == _Mode.renew) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _originalExpController,
            keyboardType: TextInputType.datetime,
            decoration: InputDecoration(
              labelText: '原到期日（在此基础上加天数）',
              hintText: '2026-12-31',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: '选择日期',
                icon: const Icon(Icons.calendar_month),
                onPressed: _pickOriginalExpDate,
              ),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('原到期已过期时从今天起算'),
            subtitle: const Text('关闭则严格在原到期日基础上加天数'),
            value: _renewFromTodayIfExpired,
            onChanged: (value) {
              setState(() => _renewFromTodayIfExpired = value);
            },
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _generating ? null : _generate,
          icon: _generating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.vpn_key),
          label: Text(_generating ? '生成中…' : '一键生成激活码'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            textStyle: const TextStyle(fontSize: 17),
          ),
        ),
        if (_resultCode != null) ...[
          const SizedBox(height: 20),
          _buildResultCard(),
        ],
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

  Widget _buildNoKeyBanner() {
    return Card(
      color: kBingQiLinOrangeLight,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        leading: Icon(Icons.key_off, color: kBingQiLinOrangeDark),
        title: const Text('尚未导入私钥'),
        subtitle: const Text('首次使用需在「设置」页粘贴导入私钥后才能生成激活码。'),
        trailing: TextButton(
          onPressed: widget.onGoSettings,
          child: const Text('去导入'),
        ),
      ),
    );
  }

  Widget _buildResultCard() {
    final code = _resultCode!;
    return Card(
      color: kBingQiLinOrangeLight,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '激活码',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            if (_resultSummary != null) ...[
              const SizedBox(height: 4),
              Text(_resultSummary!),
            ],
            const SizedBox(height: 12),
            SelectableText(
              code,
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () =>
                        copyText(context, code, '激活码已复制，发给客户即可。'),
                    icon: const Icon(Icons.copy),
                    label: const Text('一键复制'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => shareText(code),
                    icon: const Icon(Icons.share),
                    label: const Text('分享'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
