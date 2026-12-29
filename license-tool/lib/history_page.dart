import 'package:flutter/material.dart';

import 'common.dart';
import 'models.dart';
import 'store.dart';

/// 记录页：授权历史、客户搜索、到期查询、复制激活码、续期、删除。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.onRenew});

  final void Function(RenewPrefill prefill) onRenew;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _searchController = TextEditingController();
  String _filter = 'all';
  List<LicenseRecord> _records = const [];
  bool _loading = true;

  static const List<(String, String)> _filters = [
    ('all', '全部'),
    ('active', '未到期'),
    ('expiring30', '30天内到期'),
    ('expired', '已过期'),
    ('permanent', '永久'),
  ];

  @override
  void initState() {
    super.initState();
    _reload();
    LicenseStore.instance.changes.addListener(_reload);
  }

  @override
  void dispose() {
    LicenseStore.instance.changes.removeListener(_reload);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final records = await LicenseStore.instance.queryRecords(
      keyword: _searchController.text,
      filter: _filter,
    );
    if (!mounted) return;
    setState(() {
      _records = records;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // 依赖全局主题：界面风格切换时本页（含已打开的子页）即时重建换色
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _searchController,
            onChanged: (_) => _reload(),
            decoration: InputDecoration(
              hintText: '搜索客户姓名 / 机器码 / 备注',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        _reload();
                      },
                    ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final (value, label) in _filters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _filter == value,
                    onSelected: (_) {
                      setState(() => _filter = value);
                      _reload();
                    },
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '共 ${_records.length} 条',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_records.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            '没有符合条件的记录。\n生成激活码后会自动保存在这里。',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      itemCount: _records.length,
      itemBuilder: (context, index) => _buildRecordCard(_records[index]),
    );
  }

  Widget _buildRecordCard(LicenseRecord record) {
    final status = _statusOf(record);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => _showDetail(record),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      record.customer.isEmpty ? '（未填客户）' : record.customer,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Chip(
                    label: Text(status.$1),
                    backgroundColor: status.$2.withValues(alpha: 0.15),
                    labelStyle: TextStyle(color: status.$2),
                    side: BorderSide.none,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${record.machineCode} · ${record.platform == 'iOS' ? '苹果' : record.platform == 'Android' ? '安卓' : record.platform}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 2),
              Text(
                record.isPermanent
                    ? '永久授权 · 生成于 ${formatDateTime(record.iat)}'
                    : '${record.days} 天 · 到期 ${formatDate(record.exp)} · '
                        '生成于 ${formatDateTime(record.iat)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (record.note.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  '备注：${record.note}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () => copyText(
                      context,
                      record.activationCode,
                      '激活码已复制。',
                    ),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('复制激活码'),
                  ),
                  if (!record.isPermanent)
                    TextButton.icon(
                      onPressed: () {
                        widget.onRenew(
                          RenewPrefill(
                            machineCode: record.machineCode,
                            platform: record.platform,
                            customer: record.customer,
                            note: record.note,
                            originalExp: record.exp,
                          ),
                        );
                      },
                      icon: const Icon(Icons.autorenew, size: 18),
                      label: const Text('续期'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  (String, Color) _statusOf(LicenseRecord record) {
    if (record.isPermanent) return ('永久', kBingQiLinOrangeDark);
    final remaining = record.remainingDays ?? 0;
    if (remaining <= 0) return ('已过期', Colors.red);
    if (remaining <= 30) return ('剩 $remaining 天', Color(0xFFB7791F));
    return ('剩 $remaining 天', Colors.green.shade700);
  }

  Future<void> _showDetail(LicenseRecord record) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  record.customer.isEmpty ? '（未填客户）' : record.customer,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                _detailRow('机器码', record.machineCode),
                _detailRow('平台', record.platform),
                _detailRow(
                  '类型',
                  switch (record.kind) {
                    'renew' => '续期',
                    'permanent' => '永久',
                    _ => '新授权',
                  },
                ),
                _detailRow(
                  '天数',
                  record.isPermanent ? '永久' : '${record.days} 天',
                ),
                _detailRow(
                  '到期',
                  record.isPermanent
                      ? '永久'
                      : formatDateTime(record.exp),
                ),
                _detailRow('生成时间', formatDateTime(record.iat)),
                if (record.note.isNotEmpty) _detailRow('备注', record.note),
                const SizedBox(height: 12),
                const Text(
                  '激活码',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  record.activationCode,
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => copyText(
                          sheetContext,
                          record.activationCode,
                          '激活码已复制。',
                        ),
                        icon: const Icon(Icons.copy),
                        label: const Text('复制'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => shareText(record.activationCode),
                        icon: const Icon(Icons.share),
                        label: const Text('分享'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () async {
                    final id = record.id;
                    if (id == null) return;
                    final ok = await confirmDialog(
                      sheetContext,
                      title: '删除这条记录？',
                      content: '只删除本工具里的记录，不影响客户已激活的授权'
                          '（离线激活无法远程撤销）。',
                      confirmText: '删除',
                      destructive: true,
                    );
                    if (!ok) return;
                    await LicenseStore.instance.deleteRecord(id);
                    if (sheetContext.mounted) {
                      Navigator.of(sheetContext).pop();
                    }
                    if (mounted) showSnack(context, '记录已删除。');
                  },
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  label: const Text(
                    '删除记录',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(color: Colors.black54),
            ),
          ),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }
}
