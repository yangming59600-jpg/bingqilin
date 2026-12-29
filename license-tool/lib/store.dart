import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import 'license_service.dart';
import 'models.dart';

/// 本地存储：授权记录 + 设置（私钥）。
///
/// 安全说明：私钥以 hex 明文存放在应用沙盒内的 SQLite 数据库
/// （settings 表），靠 iOS/Android 应用沙盒与手机锁屏保护。
/// 这不是硬件级密钥保管：手机被解锁、被 root/越狱、或整机备份被
/// 提取时，私钥可能被读出。因此：
/// - 授权工具只装在授权方本人手机上，不要把工具连同私钥发给客户；
/// - 手机务必设锁屏密码；
/// - 记录备份（JSON）不含私钥，可以放心在双端之间互通；
/// - 私钥备份文件含私钥原文，只存放在自己可控的安全位置。
class LicenseStore {
  LicenseStore._();

  static final LicenseStore instance = LicenseStore._();

  static const String _dbName = 'zhihe_license.db';
  static const String _keyPrivateKeyHex = 'private_key_hex';

  Database? _db;

  /// 数据变化通知（记录增删、私钥导入/清除后 +1），各页面监听刷新。
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  void _notify() => changes.value++;

  Future<Database> get _database async {
    final existing = _db;
    if (existing != null) return existing;
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      p.join(dir, _dbName),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE records (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            machine_code TEXT NOT NULL,
            platform TEXT NOT NULL DEFAULT '',
            customer TEXT NOT NULL DEFAULT '',
            note TEXT NOT NULL DEFAULT '',
            days INTEGER NOT NULL DEFAULT 0,
            exp INTEGER NOT NULL DEFAULT 0,
            iat INTEGER NOT NULL DEFAULT 0,
            activation_code TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL DEFAULT 'new'
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_records_customer ON records(customer)',
        );
        await db.execute(
          'CREATE INDEX idx_records_machine ON records(machine_code)',
        );
        await db.execute('CREATE INDEX idx_records_exp ON records(exp)');
      },
    );
    _db = db;
    return db;
  }

  // ---------------------------------------------------------------- 私钥

  Future<String?> readPrivateKeyHex() async {
    final db = await _database;
    final rows = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [_keyPrivateKeyHex],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['value'] as String?;
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<String?> readSetting(String key) async {
    final db = await _database;
    final rows = await db.query('settings',
        where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> writeSetting(String key, String value) async {
    final db = await _database;
    await db.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> hasPrivateKey() async => (await readPrivateKeyHex()) != null;

  /// 校验并保存私钥。校验不通过（格式错/与公钥不匹配）抛 FormatException，
  /// 且不会覆盖已有私钥。
  Future<void> savePrivateKey(String input) async {
    final hex = await LicenseService.validatePrivateKeyHex(input);
    final db = await _database;
    await db.insert(
      'settings',
      {'key': _keyPrivateKeyHex, 'value': hex},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notify();
  }

  Future<void> clearPrivateKey() async {
    final db = await _database;
    await db.delete(
      'settings',
      where: 'key = ?',
      whereArgs: [_keyPrivateKeyHex],
    );
    _notify();
  }

  /// 导出私钥备份文件并调起系统分享。文件含私钥原文，调用前界面须警告。
  Future<void> exportPrivateKeyBackup() async {
    final hex = await readPrivateKeyHex();
    if (hex == null) {
      throw StateError('尚未导入私钥，没有可备份的内容。');
    }
    final content = const JsonEncoder.withIndent('  ').convert({
      'type': 'bingqilin-license-private-key-backup',
      'version': 1,
      'warning': '本文件含冰淇淋授权私钥原文，拿到它的人可以任意生成激活码。'
          '请只存放在自己可控的安全位置，不要发给任何客户。',
      'publicKeyHex': LicenseService.expectedPublicKeyHex,
      'privateKeyHex': hex,
      'exportedAt': DateTime.now().toIso8601String(),
    });
    await _shareTextFile(
      fileName: '冰淇淋授权私钥备份.json',
      content: content,
      shareText: '冰淇淋授权私钥备份（含私钥原文，务必妥善保管）',
    );
  }

  // ---------------------------------------------------------------- 记录

  Future<int> insertRecord(LicenseRecord record) async {
    final db = await _database;
    final id = await db.insert(
      'records',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    _notify();
    return id;
  }

  /// 查询记录。[keyword] 匹配客户/机器码/备注；[filter] 取值：
  /// all 全部 / active 未到期 / expiring30 30天内到期 / expired 已过期 /
  /// permanent 永久。按签发时间倒序。
  Future<List<LicenseRecord>> queryRecords({
    String keyword = '',
    String filter = 'all',
  }) async {
    final db = await _database;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final where = <String>[];
    final args = <Object?>[];

    final kw = keyword.trim();
    if (kw.isNotEmpty) {
      where.add(
        '(customer LIKE ? OR machine_code LIKE ? OR note LIKE ?)',
      );
      final like = '%$kw%';
      args.addAll([like, like, like]);
    }
    switch (filter) {
      case 'active':
        where.add('(exp = 0 OR exp > ?)');
        args.add(nowSec);
        break;
      case 'expiring30':
        where.add('(exp > ? AND exp <= ?)');
        args.addAll([nowSec, nowSec + 30 * 86400]);
        break;
      case 'expired':
        where.add('(exp != 0 AND exp <= ?)');
        args.add(nowSec);
        break;
      case 'permanent':
        where.add('exp = 0');
        break;
      default:
        break;
    }

    final rows = await db.query(
      'records',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'iat DESC, id DESC',
    );
    return rows.map(LicenseRecord.fromMap).toList();
  }

  Future<void> deleteRecord(int id) async {
    final db = await _database;
    await db.delete('records', where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  Future<int> recordCount() async {
    final db = await _database;
    final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM records');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  // ------------------------------------------------------- 记录备份互通

  /// 导出全部记录为 JSON 并分享。备份不含私钥，双端（iOS/安卓）互通。
  Future<void> exportRecordsBackup() async {
    final records = await queryRecords();
    final recordJson = records.map((r) => r.toBackupJson()).toList();
    final checksum =
        sha256.convert(utf8.encode(jsonEncode(recordJson))).toString();
    final content = const JsonEncoder.withIndent('  ').convert({
      'type': 'bingqilin-license-records-backup',
      'version': 1,
      'app': '冰淇淋授权管理',
      'exportedAt': DateTime.now().toIso8601String(),
      'count': recordJson.length,
      'sha256': checksum,
      'records': recordJson,
    });
    final stamp = _fileStamp(DateTime.now());
    await _shareTextFile(
      fileName: '冰淇淋授权记录-$stamp.json',
      content: content,
      shareText: '冰淇淋授权记录备份（不含私钥）',
    );
  }

  /// 从备份 JSON 文本导入记录（合并导入，按激活码去重，不覆盖已有）。
  /// 返回 (新增条数, 跳过条数)。格式/校验和不对抛 FormatException。
  Future<(int, int)> importRecordsBackup(String text) async {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份文件格式不对。');
    }
    if (decoded['type'] != 'bingqilin-license-records-backup' &&
        decoded['type'] != 'zhihe-license-records-backup') {
      throw const FormatException(
        '这不是冰淇淋授权记录备份文件。'
        '私钥备份请在「设置」里用私钥恢复导入。',
      );
    }
    final list = decoded['records'];
    if (list is! List) {
      throw const FormatException('备份文件缺少记录列表。');
    }
    final expectedChecksum = decoded['sha256'];
    if (expectedChecksum is String && expectedChecksum.isNotEmpty) {
      final actual =
          sha256.convert(utf8.encode(jsonEncode(list))).toString();
      if (actual != expectedChecksum) {
        throw const FormatException(
          '备份文件校验和不匹配，文件可能损坏或被改动，已拒绝导入。',
        );
      }
    }

    final db = await _database;
    var added = 0;
    var skipped = 0;
    await db.transaction((txn) async {
      for (final item in list) {
        if (item is! Map) {
          skipped++;
          continue;
        }
        final record =
            LicenseRecord.fromBackupJson(Map<String, dynamic>.from(item));
        if (record.machineCode.isEmpty || record.activationCode.isEmpty) {
          skipped++;
          continue;
        }
        final id = await txn.insert(
          'records',
          record.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        // 冲突忽略时不同平台返回 0 或 -1，都视为跳过（重复记录）。
        if (id <= 0) {
          skipped++;
        } else {
          added++;
        }
      }
    });
    _notify();
    return (added, skipped);
  }

  // ---------------------------------------------------------------- 文件

  /// 让用户选一个文件并读出文本内容。取消选择返回 null。
  Future<String?> pickTextFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择要导入的文件',
      type: FileType.custom,
      allowedExtensions: const ['json', 'txt'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes != null) return utf8.decode(bytes);
    final path = file.path;
    if (path != null) return File(path).readAsString();
    throw const FormatException('读不到所选文件的内容，请换一个文件重试。');
  }

  Future<void> _shareTextFile({
    required String fileName,
    required String content,
    required String shareText,
  }) async {
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString(content, flush: true);
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/json')],
      text: shareText,
    );
  }

  static String _fileStamp(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}'
        '-${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }
}
