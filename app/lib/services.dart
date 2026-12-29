import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as cr;
import 'package:csv/csv.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'models.dart';
import 'xlsx.dart';

// ================= 激活（Ed25519 只验签，私钥只在授权工具） =================

/// Ed25519 公钥（hex，32 字节）。只用于验签。
const kPublicKeyHex =
    '86e382315126ea56856199447bb8bce1036c89bc34e702c630481db9f6aa11b7';

List<int> _hexDecode(String hex) {
  final out = <int>[];
  for (var i = 0; i + 1 < hex.length; i += 2) {
    out.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return out;
}

String _base32(List<int> bytes) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var bits = 0, value = 0;
  final sb = StringBuffer();
  for (final b in bytes) {
    value = (value << 8) | b;
    bits += 8;
    while (bits >= 5) {
      sb.write(alphabet[(value >> (bits - 5)) & 31]);
      bits -= 5;
    }
  }
  if (bits > 0) sb.write(alphabet[(value << (5 - bits)) & 31]);
  return sb.toString();
}

List<int> _b64urlDecode(String s) {
  var t = s.trim().replaceAll('-', '+').replaceAll('_', '/');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return base64Decode(t);
}

class ActivationStatus {
  final bool activated;
  final bool expired;
  final bool timeRollback;
  final int exp; // unix 秒，0=永久
  final int iat;
  final int days;
  final String machineCode;
  const ActivationStatus({
    required this.activated,
    required this.expired,
    required this.timeRollback,
    required this.exp,
    required this.iat,
    required this.days,
    required this.machineCode,
  });
  bool get usable => activated && !expired && !timeRollback;
  int get remainingDays {
    if (exp == 0) return -1; // 永久
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final d = (exp - now) / 86400;
    return d <= 0 ? 0 : d.ceil();
  }
}

class Activation {
  /// 机器码：BQL- + base32(sha256(设备标识+随机种子)前10字节) 分组。种子存本地。
  static Future<String> machineCode() async {
    final existing = await DB.setting('machine_code');
    if (existing != null && existing.isNotEmpty) {
      // 改名迁移：旧机器码 ZH-XXXX… 显示为 BQL-XXXX…（后缀不变，
      // 已激活状态在 settings 里不受影响，旧激活码校验时也兼容 ZH-）。
      if (existing.startsWith('ZH-')) {
        final migrated = 'BQL-${existing.substring(3)}';
        await DB.setSetting('machine_code', migrated);
        return migrated;
      }
      return existing;
    }
    var seed = await DB.setting('activation_seed');
    if (seed == null || seed.isEmpty) {
      final rnd = Random.secure();
      seed = base64Encode(List<int>.generate(24, (_) => rnd.nextInt(256)));
      await DB.setSetting('activation_seed', seed);
    }
    final deviceId = '${Platform.operatingSystem}-${Platform.operatingSystemVersion}';
    final digest = cr.sha256.convert(utf8.encode('$deviceId|$seed')).bytes;
    final code32 = _base32(digest.sublist(0, 10)); // 16 字符
    final grouped = [
      code32.substring(0, 4),
      code32.substring(4, 8),
      code32.substring(8, 12),
      code32.substring(12, 16),
    ].join('-');
    final code = 'BQL-$grouped';
    await DB.setSetting('machine_code', code);
    return code;
  }

  /// 防改系统时间：记录最大见过时间，倒退超 1 天判定异常。
  static Future<bool> checkTimeRollback() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final maxSeen = int.tryParse(await DB.setting('max_seen_time') ?? '') ?? 0;
    if (now > maxSeen) await DB.setSetting('max_seen_time', '$now');
    return maxSeen - now > 86400;
  }

  static Future<ActivationStatus> status() async {
    final code = await machineCode();
    final rollback = await checkTimeRollback();
    final expStr = await DB.setting('activation_exp');
    final iat = int.tryParse(await DB.setting('activation_iat') ?? '') ?? 0;
    final days = int.tryParse(await DB.setting('activation_days') ?? '') ?? 0;
    if (expStr == null) {
      return ActivationStatus(
          activated: false,
          expired: false,
          timeRollback: rollback,
          exp: 0,
          iat: 0,
          days: 0,
          machineCode: code);
    }
    final exp = int.tryParse(expStr);
    if (exp == null) {
      // 到期记录损坏绝不能当永久授权（0=永久），按未激活处理，
      // 用户可用新激活码重新激活。
      return ActivationStatus(
          activated: false,
          expired: false,
          timeRollback: rollback,
          exp: 0,
          iat: 0,
          days: 0,
          machineCode: code);
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expired = exp != 0 && now > exp;
    return ActivationStatus(
        activated: true,
        expired: expired,
        timeRollback: rollback,
        exp: exp,
        iat: iat,
        days: days,
        machineCode: code);
  }

  /// 已用激活码指纹的 settings 键。备份不含此键、恢复不覆盖此键，
  /// 防止用旧备份把「已用记录」洗掉后重复使用同一激活码续费。
  static const usedCodesKey = 'activation_used_codes';

  /// 读已用指纹列表。无记录返回空列表；记录损坏返回 null（调用方拒绝
  /// 新激活、保留现有授权，避免损坏时放行重复使用）。
  static Future<List<String>?> _usedFingerprints() async {
    final raw = await DB.setting(usedCodesKey);
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded.map((e) => '$e').toList();
    } catch (_) {
      return null;
    }
  }

  /// 验签并激活。成功返回 null，失败返回错误提示。
  ///
  /// 一次性规则：每个激活码在每台设备只能使用一次。新码（v2）带唯一
  /// 编号 jti，旧码（v1，无 jti）按整码指纹识别；成功激活后把编号
  /// 指纹与整码指纹记入本机，再次输入同一码直接拒绝、不增加有效期。
  /// 续期必须使用授权方新生成的激活码。不会延长当前有效期的码
  /// （如已是永久、或到期不晚于当前授权）拒绝且不消耗。
  static Future<String?> activate(String codeText) async {
    final text = codeText.trim().replaceAll(RegExp(r'\s+'), '');
    final parts = text.split('.');
    if (parts.length != 2) return '激活码格式不正确';
    List<int> payloadBytes, sigBytes;
    try {
      payloadBytes = _b64urlDecode(parts[0]);
      sigBytes = _b64urlDecode(parts[1]);
    } catch (_) {
      return '激活码无法解析';
    }
    if (sigBytes.length != 64) return '激活码签名长度不正确';
    // Ed25519 验签（cryptography 包）
    final algorithm = Ed25519();
    final publicKey =
        SimplePublicKey(_hexDecode(kPublicKeyHex), type: KeyPairType.ed25519);
    final ok = await algorithm.verify(
      payloadBytes,
      signature: Signature(sigBytes, publicKey: publicKey),
    );
    if (!ok) return '激活码验签失败，请确认激活码完整无误';
    Map<String, dynamic> payload;
    try {
      payload = jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;
    } catch (_) {
      return '激活码内容无法解析';
    }
    final version = asInt(payload['v']);
    if (version != 1 && version != 2) return '激活码版本不支持';
    final mid = '${payload['mid'] ?? ''}';
    final myCode = await machineCode();
    // 兼容带平台段的机器码（如 BQL-IOS-XXXX-…）及改名前旧码 ZH-…：去掉平台段、统一前缀后与本机
    // 机器码比对。平台段都不是 4 位分组，不会误伤正常机器码分组。
    const platformTokens = {
      'IOS', 'IPHONE', 'APPLE', 'I', 'ANDROID', 'AND', 'A'
    };
    var coreMid = mid
        .toUpperCase()
        .split('-')
        .where((s) => !platformTokens.contains(s))
        .join('-');
    if (coreMid.startsWith('ZH-')) coreMid = 'BQL-${coreMid.substring(3)}';
    if (coreMid != myCode) return '激活码与本机机器码不匹配';
    // v2 必须带唯一编号；v1 旧码无编号，靠整码指纹做一次性识别。
    final jti = '${payload['jti'] ?? ''}'.trim();
    if (version == 2 && jti.length < 16) {
      return '激活码缺少唯一编号，请向授权方索取新激活码';
    }
    final exp = asInt(payload['exp']);
    final iat = asInt(payload['iat']);
    final days = asInt(payload['days']);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (exp != 0 && exp < now) return '该激活码已过期';
    // 一次性检查：整码指纹 + 编号指纹，任一已记录即拒绝。
    final codeFingerprint =
        'c:${cr.sha256.convert([...payloadBytes, 0x2e, ...sigBytes])}';
    final fingerprints = <String>[
      codeFingerprint,
      if (jti.isNotEmpty)
        'j:${cr.sha256.convert(utf8.encode('jti:$mid:$jti'))}',
    ];
    final used = await _usedFingerprints();
    if (used == null) {
      return '本机授权记录异常，已拒绝本次激活，现有授权不受影响，请联系授权方';
    }
    if (fingerprints.any(used.contains)) {
      return '该激活码已在本机使用过，每个激活码只能使用一次，续期请使用新的激活码';
    }
    final oldExpStr = await DB.setting('activation_exp');
    final oldExp = oldExpStr == null ? null : int.tryParse(oldExpStr);
    // 不会延长有效期的码不消耗，避免误输入烧掉付费码；
    // 这类码之后也不可能带来增益（永久不变 / 到期只会更早过期）。
    if (oldExp == 0) {
      return '本机已是永久授权，无需再激活，该激活码未使用';
    }
    if (oldExp != null && exp != 0 && exp <= oldExp) {
      return '该激活码的到期时间不晚于当前授权，不会延长有效期，未使用；续期请使用新的激活码';
    }
    final finalExp = exp; // 永久(0)或晚于旧到期，直接采用，不叠加
    await DB.setSetting('activation_exp', '$finalExp');
    await DB.setSetting('activation_iat', '$iat');
    await DB.setSetting('activation_days', '$days');
    // 最后记已用指纹：中途异常时码未消耗可重试，且到期已写入，
    // 同一码再输入也会被上面的不延长规则挡住，不会重复续费。
    used.addAll(fingerprints.where((f) => !used.contains(f)));
    await DB.setSetting(usedCodesKey, jsonEncode(used));
    await checkTimeRollback();
    return null;
  }
}

// ================= 文件 / 图片 =================

class Files {
  static Future<Directory> docsDir() => getApplicationDocumentsDirectory();

  static Future<Directory> imagesDir() async {
    final d = Directory(p.join((await docsDir()).path, 'images'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// 把相册/拍照图片（已由 image_picker 压缩）拷入本地 images/，返回相对文件名。
  static Future<String> saveImage(String srcPath) async {
    final dir = await imagesDir();
    final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
    final name = '${DateTime.now().millisecondsSinceEpoch}$ext';
    await File(srcPath).copy(p.join(dir.path, name));
    return name;
  }

  static Future<String> imageFullPath(String name) async {
    if (name.isEmpty) return '';
    if (p.isAbsolute(name)) return name;
    return p.join((await imagesDir()).path, name);
  }

  static Future<void> shareFile(String path, {String? text}) async {
    await Share.shareXFiles([XFile(path)], text: text);
  }
}

// ================= 备份 .bql（兼容旧 .zhb） =================
// 结构：zip(manifest.json, data.json, images/*)
// manifest: {app, version, created_at, counts, sha256(data.json)}
// 可选密码：整个 zip 以 AES-256-CBC 加密，文件头 BQLE1 + salt16（兼容旧 ZHBE1） + iv16，
// 密钥 = PBKDF2-HMAC-SHA256(password, salt, 100000, 32)。

class BackupInfo {
  final Map<String, dynamic> manifest;
  final Map<String, List<Map<String, Object?>>> data;
  final Map<String, List<int>> images;
  BackupInfo(this.manifest, this.data, this.images);
}

class Backup {
  static const _magic = 'BQLE1';
  static const _legacyMagic = 'ZHBE1';
  static const _authKeys = {
    'machine_code',
    'activation_seed',
    'activation_exp',
    'activation_iat',
    'activation_days',
    'activation_used_codes',
    'max_seen_time',
  };

  static List<int> _pbkdf2(String password, List<int> salt, int iterations, int len) {
    final hmac = cr.Hmac(cr.sha256, utf8.encode(password));
    final out = <int>[];
    var block = 1;
    while (out.length < len) {
      var u = hmac.convert([...salt, 0, 0, 0, block]).bytes;
      final t = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.addAll(t);
      block++;
    }
    return out.sublist(0, len);
  }

  static Future<Uint8List> buildBytes({String? password}) async {
    final data = await DB.dumpAll();
    // 备份不含授权
    data['settings'] = (data['settings'] ?? [])
        .where((r) => !_authKeys.contains('${r['key']}'))
        .toList();
    final dataJson = utf8.encode(jsonEncode(data));
    final counts = {for (final e in data.entries) e.key: e.value.length};
    final manifest = {
      'app': 'bingqilin',
      // v2：data 含 warehouses/product_skus/sku_stock（DB.tables 同步）；
      // 旧备份无此三表，恢复时 DB.restoreAll 按旧文本回填。
      'version': 2,
      'created_at': DateTime.now().toIso8601String(),
      'counts': counts,
      'sha256': cr.sha256.convert(dataJson).toString(),
    };
    final archive = Archive();
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    archive.addFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
    archive.addFile(ArchiveFile('data.json', dataJson.length, dataJson));
    final imgDir = await Files.imagesDir();
    await for (final f in imgDir.list()) {
      if (f is File) {
        final bytes = await f.readAsBytes();
        archive.addFile(
            ArchiveFile('images/${p.basename(f.path)}', bytes.length, bytes));
      }
    }
    final zip = ZipEncoder().encode(archive) ?? <int>[];
    if (password == null || password.isEmpty) return Uint8List.fromList(zip);
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    final ivBytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    final key = _pbkdf2(password, salt, 100000, 32);
    final encrypter = enc.Encrypter(
        enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.cbc));
    final encrypted =
        encrypter.encryptBytes(zip, iv: enc.IV(Uint8List.fromList(ivBytes)));
    return Uint8List.fromList(
        [...utf8.encode(_magic), ...salt, ...ivBytes, ...encrypted.bytes]);
  }

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length <= 5) return false;
    try {
      final head = utf8.decode(bytes.sublist(0, 5));
      return head == _magic || head == _legacyMagic;
    } catch (_) {
      return false;
    }
  }

  /// 解析备份并校验完整性。失败抛 FormatException（中文提示）。
  static BackupInfo parse(List<int> bytes, {String? password}) {
    var zipBytes = bytes;
    if (isEncrypted(bytes)) {
      if (password == null || password.isEmpty) {
        throw const FormatException('该备份已加密，请输入备份密码');
      }
      final salt = bytes.sublist(5, 21);
      final ivBytes = bytes.sublist(21, 37);
      final cipher = bytes.sublist(37);
      final key = _pbkdf2(password, salt, 100000, 32);
      final encrypter = enc.Encrypter(
          enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.cbc));
      try {
        zipBytes = encrypter.decryptBytes(
            enc.Encrypted(Uint8List.fromList(cipher)),
            iv: enc.IV(Uint8List.fromList(ivBytes)));
      } catch (_) {
        throw const FormatException('备份密码错误或文件损坏');
      }
    }
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const FormatException('备份文件损坏，无法解压');
    }
    Map<String, dynamic>? manifest;
    List<int>? dataBytes;
    final images = <String, List<int>>{};
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final content = f.content as List<int>;
      if (f.name == 'manifest.json') {
        manifest = jsonDecode(utf8.decode(content)) as Map<String, dynamic>;
      } else if (f.name == 'data.json') {
        dataBytes = content;
      } else if (f.name.startsWith('images/')) {
        images[p.basename(f.name)] = content;
      }
    }
    if (manifest == null || dataBytes == null) {
      throw const FormatException('备份文件不完整，缺少清单或数据。');
    }
    if (manifest['app'] != 'bingqilin' && manifest['app'] != 'zhihe') {
      throw const FormatException('不是冰淇淋备份文件');
    }
    final hash = cr.sha256.convert(dataBytes).toString();
    if (hash != manifest['sha256']) {
      throw const FormatException('备份完整性校验失败，文件可能已损坏。');
    }
    final raw = jsonDecode(utf8.decode(dataBytes)) as Map<String, dynamic>;
    final data = <String, List<Map<String, Object?>>>{};
    for (final t in DB.tables) {
      final list = raw[t] as List? ?? const [];
      data[t] = list
          .map((e) => Map<String, Object?>.from(e as Map))
          .toList();
    }
    return BackupInfo(manifest, data, images);
  }

  static Future<File> exportToFile({String? password, String? prefix}) async {
    final bytes = await buildBytes(password: password);
    final dir = await getTemporaryDirectory();
    final ts = DateTime.now();
    final name =
        '${prefix ?? '冰淇淋备份'}-${ts.year}${ts.month.toString().padLeft(2, '0')}${ts.day.toString().padLeft(2, '0')}-${ts.hour.toString().padLeft(2, '0')}${ts.minute.toString().padLeft(2, '0')}${ts.second.toString().padLeft(2, '0')}.bql';
    final f = File(p.join(dir.path, name));
    await f.writeAsBytes(bytes);
    return f;
  }

  /// 每天首次打开自动备份，保留最近 7 份（documents/backups/）。
  static Future<void> autoBackupIfNeeded() async {
    try {
      final today = fmtDate(DateTime.now().millisecondsSinceEpoch);
      final last = await DB.setting('last_auto_backup');
      if (last == today) return;
      final dir = Directory(p.join((await Files.docsDir()).path, 'backups'));
      if (!await dir.exists()) await dir.create(recursive: true);
      final bytes = await buildBytes();
      await File(p.join(dir.path, 'auto-$today.bql')).writeAsBytes(bytes);
      await DB.setSetting('last_auto_backup', today);
      final files = await dir
          .list()
          .where((e) => e is File && p.basename(e.path).startsWith('auto-'))
          .cast<File>()
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path));
      for (final f in files.skip(7)) {
        await f.delete();
      }
    } catch (_) {
      // 自动备份失败不阻塞使用
    }
  }

  /// 恢复：先自动备份当前账本，再覆盖写入并还原图片。
  static Future<void> restore(BackupInfo info) async {
    // 恢复前自动备份当前账本
    final dir = Directory(p.join((await Files.docsDir()).path, 'backups'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    await File(p.join(dir.path, 'before-restore-$ts.bql'))
        .writeAsBytes(await buildBytes());
    await DB.restoreAll(info.data);
    final imgDir = await Files.imagesDir();
    for (final e in info.images.entries) {
      await File(p.join(imgDir.path, e.key)).writeAsBytes(e.value);
    }
  }
}

// ================= Excel（真 .xlsx）导出 / 导入 =================
// 导出：商品/客户/供应商/订单/库存/财务/欠款/报表，均为 .xlsx 数值单元格。
// 导入：商品/客户/供应商/订单/库存/财务（xlsx，兼容旧 csv/txt）；
// 欠款与报表是汇总派生数据、无法反推账本，只导出不导入（界面已注明）。
// 导入一律查重/校验，坏行跳过计数，不破坏现有账本。

class Exporter {
  /// 多规格导出辅助：每商品的规格串、仓库串、规格库存明细、规格合计库存。
  /// 明细格式「规格名|仓库名|数量|价格覆盖」多条以 ; 分隔（价格覆盖可空），
  /// 与 Importer 的「规格库存」列互为往返。
  static Future<
      ({
        Map<int, String> specText,
        Map<int, String> warehouseText,
        Map<int, String> detail,
        Map<int, double> skuStock,
      })> _skuExportInfo() async {
    final skusByProduct = await DB.allProductSkus();
    final priceBySku = <int, int?>{};
    final specText = <int, String>{};
    final skuStock = <int, double>{};
    skusByProduct.forEach((pid, skus) {
      specText[pid] = specString(skus.map((e) => asStr(e['name'])));
      skuStock[pid] =
          skus.fold<double>(0, (sum, e) => sum + asDouble(e['stock']));
      for (final e in skus) {
        priceBySku[asInt(e['id'])] =
            e['price_cents'] == null ? null : asInt(e['price_cents']);
      }
    });
    final warehouseNames = <int, List<String>>{};
    final detailParts = <int, List<String>>{};
    for (final r in await DB.skuStockRows()) {
      final pid = asInt(r['product_id']);
      final wName = asStr(r['warehouse_name']);
      if (wName.isNotEmpty) {
        final list = warehouseNames.putIfAbsent(pid, () => []);
        if (!list.contains(wName)) list.add(wName);
      }
      if (asInt(r['sku_id']) != 0) {
        final price = priceBySku[asInt(r['sku_id'])];
        detailParts.putIfAbsent(pid, () => []).add(
            '${asStr(r['spec_name'])}|$wName|${fmtQty(asDouble(r['qty']))}|${price == null ? '' : moneyText(price)}');
      }
    }
    return (
      specText: specText,
      warehouseText: {
        for (final e in warehouseNames.entries) e.key: e.value.join('、')
      },
      detail: {
        for (final e in detailParts.entries) e.key: e.value.join(';')
      },
      skuStock: skuStock,
    );
  }

  static Future<File> _writeXlsx(
      String name, String sheet, List<List<Object?>> rows) async {
    final dir = await getTemporaryDirectory();
    final f = File(p.join(dir.path, name));
    await f.writeAsBytes(Xlsx.encode(rows, sheetName: sheet));
    return f;
  }

  static Future<File> products() async {
    final levels = await DB.priceLevels();
    final cats = await DB.q('categories', where: 'kind=?', whereArgs: ['product']);
    final catName = {for (final c in cats) asInt(c['id']): asStr(c['name'])};
    final info = await _skuExportInfo();
    final rows = <List<Object?>>[
      [
        '商品名称', '商品货号', '商品类别', '商品条码', '规格', '单位', '仓库', '库存',
        ...levels.map((l) => asStr(l['name'])),
        '规格库存',
      ]
    ];
    for (final pr in await DB.products(order: 'id ASC')) {
      final pid = asInt(pr['id']);
      final prices = await DB.productPrices(pid);
      rows.add([
        asStr(pr['name']),
        asStr(pr['sku']),
        catName[asInt(pr['category_id'])] ?? '',
        asStr(pr['barcode']),
        info.specText[pid] ?? asStr(pr['spec']),
        asStr(pr['unit']),
        info.warehouseText[pid] ?? asStr(pr['warehouse']),
        Xlsx.qty(info.skuStock[pid] ?? asDouble(pr['stock'])),
        ...levels.map((l) => Xlsx.money(prices[asInt(l['id'])] ?? 0)),
        info.detail[pid] ?? '',
      ]);
    }
    return _writeXlsx('冰淇淋-商品.xlsx', '商品', rows);
  }

  static Future<File> partners(String kind) async {
    final isCust = kind == 'customer';
    final levels = await DB.priceLevels();
    final levelName = {for (final l in levels) asInt(l['id']): asStr(l['name'])};
    final rows = <List<Object?>>[
      [
        isCust ? '客户名称' : '供应商名称', '分类', '电话', '地址', '备注',
        if (isCust) '默认价格档位',
        isCust ? '欠款' : '应付款',
      ]
    ];
    for (final pt in await DB.partners(kind)) {
      final debt = await DB.partnerDebt(asInt(pt['id']), kind);
      rows.add([
        asStr(pt['name']),
        asStr(pt['category']),
        asStr(pt['phone']),
        asStr(pt['address']),
        asStr(pt['remark']),
        if (isCust) levelName[asInt(pt['default_level_id'])] ?? '',
        Xlsx.money(debt),
      ]);
    }
    return _writeXlsx(
        isCust ? '冰淇淋-客户.xlsx' : '冰淇淋-供应商.xlsx', isCust ? '客户' : '供应商', rows);
  }

  static Future<File> orders() async {
    final rows = <List<Object?>>[
      ['单号', '类型', '订单标签', '日期', '往来单位', '商品', '规格', '货号', '数量', '单价', '金额', '成本单价', '是否赠品', '优惠', '运费', '已收/已付', '备注']
    ];
    for (final o in await DB.orders(order: 'date ASC, id ASC')) {
      final items = await DB.orderItems(asInt(o['id']));
      for (final it in items) {
        final gift = asInt(it['is_gift']) != 0;
        rows.add([
          asInt(o['id']),
          OrderKind.label(asStr(o['kind'])),
          asStr(o['tag']),
          fmtDate(asInt(o['date'])),
          asStr(o['partner_name']),
          asStr(it['product_name']),
          asStr(it['spec_name']),
          asStr(it['sku']),
          Xlsx.qty(asDouble(it['qty'])),
          Xlsx.money(gift ? 0 : asInt(it['price_cents'])),
          Xlsx.money(gift
              ? 0
              : (asDouble(it['qty']) * asInt(it['price_cents'])).round()),
          Xlsx.money(asInt(it['cost_cents'])),
          gift ? '是' : '否',
          Xlsx.money(asInt(o['discount_cents'])),
          Xlsx.money(asInt(o['freight_cents'])),
          Xlsx.money(asInt(o['paid_cents'])),
          asStr(o['remark']),
        ]);
      }
    }
    return _writeXlsx('冰淇淋-订单.xlsx', '订单', rows);
  }

  static Future<File> stock() async {
    final info = await _skuExportInfo();
    final rows = <List<Object?>>[
      ['商品名称', '商品货号', '规格', '单位', '仓库', '库存', '进货成本', '库存成本金额', '规格库存']
    ];
    final cid = await DB.costLevelId();
    for (final pr in await DB.products(order: 'id ASC')) {
      final pid = asInt(pr['id']);
      final prices = await DB.productPrices(pid);
      final cost = cid == null ? 0 : (prices[cid] ?? 0);
      final stock = info.skuStock[pid] ?? asDouble(pr['stock']);
      rows.add([
        asStr(pr['name']),
        asStr(pr['sku']),
        info.specText[pid] ?? asStr(pr['spec']),
        asStr(pr['unit']),
        info.warehouseText[pid] ?? asStr(pr['warehouse']),
        Xlsx.qty(stock),
        Xlsx.money(cost),
        Xlsx.money((stock * cost).round()),
        info.detail[pid] ?? '',
      ]);
    }
    return _writeXlsx('冰淇淋-库存.xlsx', '库存', rows);
  }

  static Future<File> finance() async {
    final rows = <List<Object?>>[
      ['日期', '类型', '分类/往来单位', '金额', '备注', '来源']
    ];
    for (final f in await DB.q('finance', order: 'date ASC')) {
      rows.add([
        fmtDate(asInt(f['date'])),
        f['kind'] == 'income' ? '收入' : '支出',
        asStr(f['category']),
        Xlsx.money(asInt(f['amount_cents'])),
        asStr(f['remark']),
        '手工收支',
      ]);
    }
    for (final pay in await DB.q('payments', order: 'date ASC')) {
      rows.add([
        fmtDate(asInt(pay['date'])),
        pay['kind'] == 'receive' ? '客户收款' : '供应商付款',
        asStr(pay['partner_name']),
        Xlsx.money(asInt(pay['amount_cents'])),
        asStr(pay['remark']),
        // 订单关联收付款照常导出展示，导入时按来源跳过，避免与订单已收重复计
        pay['order_id'] == null ? '独立收付款' : '订单#${asInt(pay['order_id'])}',
      ]);
    }
    return _writeXlsx('冰淇淋-财务.xlsx', '财务', rows);
  }

  static Future<File> debts() async {
    final rows = <List<Object?>>[
      ['类型', '名称', '电话', '欠款金额']
    ];
    for (final kind in ['customer', 'supplier']) {
      for (final pt in await DB.partners(kind)) {
        final debt = await DB.partnerDebt(asInt(pt['id']), kind);
        if (debt != 0) {
          rows.add([
            kind == 'customer' ? '客户欠款' : '供应商应付',
            asStr(pt['name']),
            asStr(pt['phone']),
            Xlsx.money(debt),
          ]);
        }
      }
    }
    return _writeXlsx('冰淇淋-欠款.xlsx', '欠款', rows);
  }

  static Future<File> report(int fromMs, int toMs) async {
    final s = await DB.summary(fromMs, toMs);
    final d = await DB.totalDebts();
    final rows = <List<Object?>>[
      ['冰淇淋报表', '${fmtDate(fromMs)} 至 ${fmtDate(toMs)}'],
      ['销售额', Xlsx.money(s['sales']!)],
      ['销售退货', Xlsx.money(s['saleReturn']!)],
      ['净销售额', Xlsx.money(s['netSales']!)],
      ['销售成本', Xlsx.money(s['cost']!)],
      ['毛利', Xlsx.money(s['gross']!)],
      ['其他收入', Xlsx.money(s['income']!)],
      ['费用支出', Xlsx.money(s['expense']!)],
      ['净利', Xlsx.money(s['netProfit']!)],
      ['进货额', Xlsx.money(s['purchase']!)],
      ['进货退货', Xlsx.money(s['purchaseReturn']!)],
      ['客户收款', Xlsx.money(s['received']!)],
      ['供应商付款', Xlsx.money(s['paidOut']!)],
      ['应收欠款合计', Xlsx.money(d['receivable']!)],
      ['应付欠款合计', Xlsx.money(d['payable']!)],
      ['库存成本总值', Xlsx.money(await DB.stockCostValue())],
    ];
    return _writeXlsx('冰淇淋-报表.xlsx', '报表', rows);
  }
}

class Importer {
  /// 文件字节 -> 行：xlsx（PK 头）走 Xlsx.decode，其余按 CSV/TXT 文本兼容旧文件。
  static List<List<String>> parseBytes(List<int> bytes) {
    if (bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      return Xlsx.decode(bytes);
    }
    final text = utf8.decode(bytes, allowMalformed: true)
        .replaceFirst('\uFEFF', '');
    return const CsvToListConverter(eol: '\n')
        .convert(text)
        .map((r) => r.map((e) => '$e').toList())
        .toList();
  }

  static int _col(List<dynamic> header, List<String> names) {
    for (var i = 0; i < header.length; i++) {
      if (names.contains('${header[i]}'.trim())) return i;
    }
    return -1;
  }

  static String _cell(List<dynamic> row, int idx) =>
      idx < 0 || idx >= row.length ? '' : '${row[idx]}'.trim();

  /// 日期解析：yyyy-MM-dd / yyyy/MM/dd / 带时间 / Excel 日期序列号 / 时间戳。
  static int? _parseDate(String s) {
    s = s.trim();
    if (s.isEmpty) return null;
    final num = double.tryParse(s);
    if (num != null && !s.contains('-') && !s.contains('/')) {
      if (num > 20000 && num < 80000) {
        // Excel 序列号（1900 日期系统，含其闰年 bug 的 1 天偏移）
        final base = DateTime.utc(1899, 12, 30);
        return base.add(Duration(days: num.floor())).millisecondsSinceEpoch;
      }
      if (num > 1e12) return num.toInt(); // 毫秒时间戳
      if (num > 1e9) return (num * 1000).toInt(); // 秒时间戳
      return null;
    }
    final m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})'
            r'(?:[ T](\d{1,2}):(\d{1,2})(?::(\d{1,2}))?)?')
        .firstMatch(s);
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4) ?? '0'),
      int.parse(m.group(5) ?? '0'),
      int.parse(m.group(6) ?? '0'),
    ).millisecondsSinceEpoch;
  }

  static bool _truthy(String s) =>
      ['是', '赠品', 'true', 'TRUE', '1', 'y', 'Y', 'yes'].contains(s.trim());

  /// 「规格库存」明细解析：规格名|仓库名|数量|价格覆盖，多条以 ; 分隔。
  static Future<List<ProductSkuDraft>> _specDrafts(String detail) async {
    final drafts = <ProductSkuDraft>[];
    for (final part in detail.split(RegExp(r'[;；]'))) {
      final seg = part.split('|').map((e) => e.trim()).toList();
      if (seg.isEmpty || seg.first.isEmpty) continue;
      int? wid;
      if (seg.length > 1 && seg[1].isNotEmpty) {
        wid = await DB.addWarehouse(seg[1]);
      }
      drafts.add(ProductSkuDraft(
        name: seg.first,
        warehouseId: wid,
        qty: seg.length > 2 ? parseQty(seg[2]) : 0,
        priceCents: seg.length > 3 && seg[3].isNotEmpty
            ? (parseMoney(seg[3]) == null || parseMoney(seg[3])! < 0
                ? null
                : parseMoney(seg[3]))
            : null,
      ));
    }
    return drafts;
  }

  /// 导入商品：表头 商品名称,商品货号,商品类别,商品条码,规格,单位,仓库,库存,各价格档位名,规格库存。
  /// 查重：货号相同或名称相同则跳过（改库存请用库存导入）；坏行跳过计数。
  static Future<String> products(List<List<String>> rows) async {
    if (rows.length < 2) return '文件没有数据行';
    final header = rows.first;
    final cName = _col(header, ['商品名称', '名称', 'name']);
    if (cName < 0) return '表头缺少「商品名称」列';
    final cSku = _col(header, ['商品货号', '货号', 'sku']);
    final cCat = _col(header, ['商品类别', '类别', '分类']);
    final cBar = _col(header, ['商品条码', '条码', 'barcode']);
    final cSpec = _col(header, ['规格']);
    final cUnit = _col(header, ['单位']);
    final cWarehouse = _col(header, ['仓库']);
    final cStock = _col(header, ['库存', '初始化库存']);
    final cDetail = _col(header, ['规格库存']);
    final levels = await DB.priceLevels();
    final levelCols = <int, int>{}; // levelId -> col
    for (final l in levels) {
      final idx = _col(header, [asStr(l['name'])]);
      if (idx >= 0) levelCols[asInt(l['id'])] = idx;
    }
    final existing = await DB.products();
    final existNames = existing.map((e) => asStr(e['name'])).toSet();
    final existSkus =
        existing.map((e) => asStr(e['sku'])).where((s) => s.isNotEmpty).toSet();
    var added = 0, skipped = 0;
    for (final row in rows.skip(1)) {
      final name = _cell(row, cName);
      final sku = _cell(row, cSku);
      if (name.isEmpty || existNames.contains(name) ||
          (sku.isNotEmpty && existSkus.contains(sku))) {
        skipped++;
        continue;
      }
      int? catId;
      final catName = _cell(row, cCat);
      if (catName.isNotEmpty) {
        final cats = await DB.q('categories',
            where: 'kind=? AND name=?', whereArgs: ['product', catName]);
        catId = cats.isEmpty
            ? await DB.insert('categories', {'name': catName, 'kind': 'product'})
            : asInt(cats.first['id']);
      }
      final stock = parseQty(_cell(row, cStock));
      int? warehouseId;
      final warehouseText = _cell(row, cWarehouse).split('、').first.trim();
      if (warehouseText.isNotEmpty) {
        warehouseId = await DB.addWarehouse(warehouseText);
      }
      var drafts = <ProductSkuDraft>[];
      final detail = _cell(row, cDetail);
      if (detail.isNotEmpty) {
        drafts = await _specDrafts(detail);
      } else {
        final specNames = _cell(row, cSpec)
            .split(' / ')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        for (var i = 0; i < specNames.length; i++) {
          drafts.add(ProductSkuDraft(
            name: specNames[i],
            warehouseId: warehouseId,
            qty: i == 0 ? stock : 0,
          ));
        }
      }
      final prices = <int, int>{};
      levelCols.forEach((levelId, col) {
        final pv = parseMoney(_cell(row, col)) ?? 0;
        prices[levelId] = pv < 0 ? 0 : pv;
      });
      await DB.saveProduct(
        name: name,
        sku: sku,
        categoryId: catId,
        barcode: _cell(row, cBar),
        unit: _cell(row, cUnit),
        warehouseId: warehouseId,
        stockQty: stock,
        prices: prices,
        skus: drafts,
        reason: '导入初始化库存',
      );
      existNames.add(name);
      if (sku.isNotEmpty) existSkus.add(sku);
      added++;
    }
    return '导入完成：新增 $added 个商品，跳过 $skipped 行（重复或无效）';
  }

  /// 导入客户/供应商：表头 名称,分类,电话,地址,备注[,默认价格档位]。
  /// 按名称+电话查重；欠款/应付款列为派生数据，不导入（防造账）。
  static Future<String> partners(
      String kind, List<List<String>> rows) async {
    final isCust = kind == 'customer';
    final label = isCust ? '客户' : '供应商';
    if (rows.length < 2) return '文件没有数据行';
    final header = rows.first;
    final cName = _col(header, ['$label名称', '名称', 'name']);
    if (cName < 0) return '表头缺少「$label名称」列';
    final cCat = _col(header, ['分类', '类别']);
    final cPhone = _col(header, ['电话', '联系方式', '手机']);
    final cAddr = _col(header, ['地址']);
    final cRemark = _col(header, ['备注']);
    final cLevel = _col(header, ['默认价格档位', '价格档位']);
    final levels = await DB.priceLevels();
    final levelIdByName = {
      for (final l in levels) asStr(l['name']): asInt(l['id'])
    };
    final existing = await DB.partners(kind);
    final existKeys =
        existing.map((e) => '${asStr(e['name'])}|${asStr(e['phone'])}').toSet();
    var added = 0, skipped = 0;
    for (final row in rows.skip(1)) {
      final name = _cell(row, cName);
      final phone = _cell(row, cPhone);
      if (name.isEmpty || existKeys.contains('$name|$phone')) {
        skipped++;
        continue;
      }
      final cat = _cell(row, cCat);
      if (cat.isNotEmpty) {
        final cats = await DB.q('categories',
            where: 'kind=? AND name=?', whereArgs: [kind, cat]);
        if (cats.isEmpty) {
          await DB.insert('categories', {'name': cat, 'kind': kind});
        }
      }
      await DB.insert('partners', {
        'name': name,
        'kind': kind,
        'category': cat,
        'phone': phone,
        'address': _cell(row, cAddr),
        'remark': _cell(row, cRemark),
        'default_level_id':
            isCust ? levelIdByName[_cell(row, cLevel)] : null,
        'deleted': 0,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
      existKeys.add('$name|$phone');
      added++;
    }
    return '导入完成：新增 $added 个$label，跳过 $skipped 行（重复或无效）';
  }

  static Future<String> customers(List<List<String>> rows) =>
      partners('customer', rows);
  static Future<String> suppliers(List<List<String>> rows) =>
      partners('supplier', rows);

  /// 按名找往来单位，没有则建（订单/财务导入用）。返回 id，散客返回 null。
  static Future<int?> _ensurePartner(String kind, String name) async {
    final n = name.trim();
    if (n.isEmpty || n == '散客') return null;
    final rows = await DB.partners(kind);
    for (final r in rows) {
      if (asStr(r['name']) == n) return asInt(r['id']);
    }
    return DB.insert('partners', {
      'name': n,
      'kind': kind,
      'category': '',
      'phone': '',
      'address': '',
      'remark': '',
      'deleted': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 导入订单：与导出同表头，一行一明细、同单号多行合并为一单
  /// （无单号时每行一单）。整单指纹查重，重复导入不重复扣库存/记账；
  /// 往来单位/商品不存在时自动建（商品库存从 0 按单据方向增减）；
  /// 是否赠品=是 时单价强制 0、不计金额、仍扣库存。
  static Future<String> orders(List<List<String>> rows) async {
    if (rows.length < 2) return '文件没有数据行';
    final header = rows.first;
    final cId = _col(header, ['单号']);
    final cKind = _col(header, ['类型']);
    final cTag = _col(header, ['订单标签', '标签']);
    final cDate = _col(header, ['日期']);
    final cPartner = _col(header, ['往来单位', '客户', '供应商', '客户名称', '供应商名称']);
    final cProduct = _col(header, ['商品', '商品名称']);
    final cSpec = _col(header, ['规格']);
    final cSku = _col(header, ['货号', '商品货号']);
    final cQty = _col(header, ['数量']);
    final cPrice = _col(header, ['单价']);
    final cCost = _col(header, ['成本单价', '成本']);
    final cGift = _col(header, ['是否赠品', '赠品']);
    final cDiscount = _col(header, ['优惠', '优惠折扣']);
    final cFreight = _col(header, ['运费']);
    final cPaid = _col(header, ['已收/已付', '已收款', '已付款', '已收', '已付']);
    final cRemark = _col(header, ['备注']);
    if (cProduct < 0 || cQty < 0) return '表头缺少「商品」或「数量」列';

    String kindOf(String s) {
      switch (s.trim()) {
        case '销售单':
        case '销售':
        case 'sale':
          return OrderKind.sale;
        case '进货单':
        case '进货':
        case 'purchase':
          return OrderKind.purchase;
        case '销售退货':
        case 'sale_return':
          return OrderKind.saleReturn;
        case '进货退货':
        case 'purchase_return':
          return OrderKind.purchaseReturn;
        default:
          return '';
      }
    }

    // 分组：单号+类型+日期+往来单位；无单号逐行成单
    final groups = <String, List<List<String>>>{};
    final groupOrder = <String>[];
    var skipped = 0;
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.trim().isEmpty)) continue;
      if (kindOf(_cell(row, cKind)).isEmpty && cKind >= 0) {
        skipped++;
        continue;
      }
      final idText = _cell(row, cId);
      final key = idText.isEmpty
          ? 'row-$i'
          : '$idText|${_cell(row, cKind)}|${_cell(row, cDate)}|${_cell(row, cPartner)}';
      if (!groups.containsKey(key)) {
        groups[key] = [];
        groupOrder.add(key);
      }
      groups[key]!.add(row);
    }

    // 现有订单指纹（防重复导入）
    String fingerprint(String kind, int dateMs, String partner,
        List<String> itemKeys, int discount, int freight, int paid) {
      final items = [...itemKeys]..sort();
      return '$kind|${fmtDate(dateMs)}|$partner|${items.join(';')}'
          '|$discount|$freight|$paid';
    }

    final existPrints = <String>{};
    for (final o in await DB.orders(order: 'id ASC')) {
      final items = await DB.orderItems(asInt(o['id']));
      existPrints.add(fingerprint(
        asStr(o['kind']),
        asInt(o['date']),
        asStr(o['partner_name']),
        items
            .map((it) => '${asStr(it['product_name'])}|${asStr(it['spec_name'])}'
                '|${fmtQty(asDouble(it['qty']))}'
                '|${asInt(it['is_gift']) != 0 ? 0 : asInt(it['price_cents'])}'
                '|${asInt(it['is_gift']) != 0 ? 1 : 0}')
            .toList(),
        asInt(o['discount_cents']),
        asInt(o['freight_cents']),
        asInt(o['paid_cents']),
      ));
    }

    final costLevelId = await DB.costLevelId();
    var added = 0, dup = 0;
    for (final key in groupOrder) {
      final grows = groups[key]!;
      final first = grows.first;
      final kind = cKind < 0 ? OrderKind.sale : kindOf(_cell(first, cKind));
      final dateMs = _parseDate(_cell(first, cDate)) ??
          DateTime.now().millisecondsSinceEpoch;
      final partnerName = _cell(first, cPartner);
      final discount = parseMoney(_cell(first, cDiscount)) ?? 0;
      final freight = parseMoney(_cell(first, cFreight)) ?? 0;
      final paid = parseMoney(_cell(first, cPaid)) ?? 0;
      if (discount < 0 || freight < 0 || paid < 0) {
        skipped += grows.length;
        continue;
      }
      // 先解析明细并算指纹，重复整单直接跳过（不建商品/客户）
      final parsed = <({String name, String spec, String sku, double qty, int price, int cost, bool gift})>[];
      for (final row in grows) {
        final name = _cell(row, cProduct);
        final qty = parseQty(_cell(row, cQty));
        final gift = _truthy(_cell(row, cGift));
        final price = gift ? 0 : (parseMoney(_cell(row, cPrice)) ?? 0);
        final cost = parseMoney(_cell(row, cCost)) ?? 0;
        if (name.isEmpty || qty <= 0 || price < 0 || cost < 0) {
          skipped++;
          continue;
        }
        parsed.add((
          name: name,
          spec: _cell(row, cSpec),
          sku: _cell(row, cSku),
          qty: qty,
          price: price,
          cost: cost,
          gift: gift,
        ));
      }
      if (parsed.isEmpty) continue;
      final fp = fingerprint(
        kind,
        dateMs,
        partnerName,
        parsed
            .map((e) =>
                '${e.name}|${e.spec}|${fmtQty(e.qty)}|${e.price}|${e.gift ? 1 : 0}')
            .toList(),
        discount,
        freight,
        paid,
      );
      if (existPrints.contains(fp)) {
        dup++;
        continue;
      }
      final partnerId = await _ensurePartner(
          OrderKind.isCustomerSide(kind) ? 'customer' : 'supplier',
          partnerName);
      final drafts = <OrderItemDraft>[];
      for (final e in parsed) {
        final all = await DB.products(order: 'id ASC');
        Map<String, Object?>? product;
        for (final pr in all) {
          if (asStr(pr['name']) == e.name &&
              (e.sku.isEmpty || asStr(pr['sku']) == e.sku ||
                  asStr(pr['sku']).isEmpty)) {
            product = pr;
            break;
          }
        }
        int productId;
        if (product == null) {
          productId = await DB.saveProduct(
            name: e.name,
            sku: e.sku,
            prices: costLevelId == null ? const {} : {costLevelId: e.cost},
            skus: e.spec.isEmpty
                ? const []
                : [ProductSkuDraft(name: e.spec, qty: 0)],
            reason: '订单导入建商品',
          );
        } else {
          productId = asInt(product['id']);
        }
        int? skuId;
        if (e.spec.isNotEmpty) {
          for (final r in await DB.productSkus(productId)) {
            if (asStr(r['name']) == e.spec) {
              skuId = asInt(r['id']);
              break;
            }
          }
        }
        drafts.add(OrderItemDraft(
          productId: productId,
          productName: e.name,
          sku: e.spec.isNotEmpty ? e.spec : e.sku,
          qty: e.qty,
          priceCents: e.price,
          costCents: e.cost,
          skuId: skuId,
          specName: e.spec,
          isGift: e.gift,
        ));
      }
      await DB.saveOrder(
        kind: kind,
        partnerId: partnerId,
        partnerName: partnerName == '散客' ? '' : partnerName,
        dateMs: dateMs,
        discountCents: discount,
        paidCents: paid,
        remark: _cell(first, cRemark),
        items: drafts,
        tag: _cell(first, cTag),
        freightCents: freight,
      );
      existPrints.add(fp);
      added++;
    }
    return '导入完成：新增 $added 单，重复跳过 $dup 单，无效跳过 $skipped 行';
  }

  /// 导入库存：与库存导出同表头。已有商品按表内数量盘点调整
  /// （有规格库存明细时按规格/仓库落数），不存在则新建商品；
  /// 重复导入同一文件结果不变。库存成本金额列为派生，不导入。
  static Future<String> stock(List<List<String>> rows) async {
    if (rows.length < 2) return '文件没有数据行';
    final header = rows.first;
    final cName = _col(header, ['商品名称', '名称', '商品']);
    if (cName < 0) return '表头缺少「商品名称」列';
    final cSku = _col(header, ['商品货号', '货号']);
    final cSpec = _col(header, ['规格']);
    final cUnit = _col(header, ['单位']);
    final cWarehouse = _col(header, ['仓库']);
    final cStock = _col(header, ['库存', '数量']);
    final cCost = _col(header, ['进货成本', '成本单价', '成本']);
    final cDetail = _col(header, ['规格库存']);
    if (cStock < 0 && cDetail < 0) return '表头缺少「库存」列';
    final costLevelId = await DB.costLevelId();
    var added = 0, updated = 0, skipped = 0;
    for (final row in rows.skip(1)) {
      final name = _cell(row, cName);
      final sku = _cell(row, cSku);
      if (name.isEmpty) {
        skipped++;
        continue;
      }
      final qty = parseQty(_cell(row, cStock));
      final cost = parseMoney(_cell(row, cCost));
      final detail = _cell(row, cDetail);
      Map<String, Object?>? product;
      for (final pr in await DB.products(order: 'id ASC')) {
        if (asStr(pr['name']) == name &&
            (sku.isEmpty || asStr(pr['sku']) == sku ||
                asStr(pr['sku']).isEmpty)) {
          product = pr;
          break;
        }
      }
      if (product == null) {
        int? warehouseId;
        final wText = _cell(row, cWarehouse).split('、').first.trim();
        if (wText.isNotEmpty) warehouseId = await DB.addWarehouse(wText);
        var drafts = <ProductSkuDraft>[];
        if (detail.isNotEmpty) {
          drafts = await _specDrafts(detail);
        } else if (_cell(row, cSpec).isNotEmpty) {
          final names = _cell(row, cSpec)
              .split(' / ')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          for (var i = 0; i < names.length; i++) {
            drafts.add(ProductSkuDraft(
                name: names[i],
                warehouseId: warehouseId,
                qty: i == 0 ? qty : 0));
          }
        }
        await DB.saveProduct(
          name: name,
          sku: sku,
          unit: _cell(row, cUnit),
          warehouseId: warehouseId,
          stockQty: qty,
          prices: (costLevelId == null || cost == null || cost < 0)
              ? const {}
              : {costLevelId: cost},
          skus: drafts,
          reason: '库存导入初始化',
        );
        added++;
        continue;
      }
      final pid = asInt(product['id']);
      if (detail.isNotEmpty) {
        // 按规格/仓库明细整表落数，保留原商品资料与价格档
        final prices = await DB.productPrices(pid);
        if (costLevelId != null && cost != null && cost >= 0) {
          prices[costLevelId] = cost;
        }
        final drafts = await _specDrafts(detail);
        // 给已有规格补 id，保住欠货统计不断链
        final existingSkus = await DB.productSkus(pid);
        for (final d in drafts) {
          for (final r in existingSkus) {
            if (asStr(r['name']) == d.name) d.id = asInt(r['id']);
          }
        }
        await DB.saveProduct(
          id: pid,
          name: asStr(product['name']),
          sku: asStr(product['sku']),
          categoryId: product['category_id'] == null
              ? null
              : asInt(product['category_id']),
          barcode: asStr(product['barcode']),
          unit: asStr(product['unit']),
          imagePath: asStr(product['image_path']),
          prices: prices,
          skus: drafts,
          reason: '库存导入盘点',
        );
      } else {
        await DB.adjustStock(pid, qty, '库存导入盘点');
        if (costLevelId != null && cost != null && cost >= 0) {
          final prices = await DB.productPrices(pid);
          if (prices[costLevelId] != cost) {
            prices[costLevelId] = cost;
            await DB.saveProductPrices(pid, prices);
          }
        }
      }
      updated++;
    }
    return '导入完成：新建 $added 个商品，盘点调整 $updated 个，跳过 $skipped 行';
  }

  /// 导入财务：与财务导出同表头。收入/支出进财务表；
  /// 客户收款/供应商付款进独立收付款（往来单位不存在自动建）。
  /// 按日期+类型+分类/单位+金额+备注查重，重复导入不重复记账。
  static Future<String> finance(List<List<String>> rows) async {
    if (rows.length < 2) return '文件没有数据行';
    final header = rows.first;
    final cDate = _col(header, ['日期']);
    final cKind = _col(header, ['类型']);
    final cCat = _col(header, ['分类/往来单位', '分类', '往来单位']);
    final cAmount = _col(header, ['金额']);
    final cRemark = _col(header, ['备注']);
    final cSource = _col(header, ['来源']);
    if (cKind < 0 || cAmount < 0) return '表头缺少「类型」或「金额」列';
    final existPrints = <String>{};
    for (final f in await DB.q('finance')) {
      existPrints.add('${fmtDate(asInt(f['date']))}|${f['kind']}'
          '|${asStr(f['category'])}|${asInt(f['amount_cents'])}'
          '|${asStr(f['remark'])}');
    }
    for (final pay in await DB.q('payments', where: 'order_id IS NULL')) {
      existPrints.add('${fmtDate(asInt(pay['date']))}|${pay['kind']}'
          '|${asStr(pay['partner_name'])}|${asInt(pay['amount_cents'])}'
          '|${asStr(pay['remark'])}');
    }
    var added = 0, dup = 0, skipped = 0;
    for (final row in rows.skip(1)) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      final type = _cell(row, cKind);
      final amount = parseMoney(_cell(row, cAmount));
      final dateMs = _parseDate(_cell(row, cDate)) ??
          DateTime.now().millisecondsSinceEpoch;
      final who = _cell(row, cCat);
      final remark = _cell(row, cRemark);
      if (amount == null || amount <= 0) {
        skipped++;
        continue;
      }
      if (_cell(row, cSource).startsWith('订单')) {
        dup++; // 订单已收/已付随订单导入，财务表里不重复记
        continue;
      }
      final String kindKey;
      if (type == '收入' || type == 'income') {
        kindKey = 'income';
      } else if (type == '支出' || type == 'expense') {
        kindKey = 'expense';
      } else if (type == '客户收款' || type == '收款' || type == 'receive') {
        kindKey = 'receive';
      } else if (type == '供应商付款' || type == '付款' || type == 'pay') {
        kindKey = 'pay';
      } else {
        skipped++;
        continue;
      }
      final fp = '${fmtDate(dateMs)}|$kindKey|$who|$amount|$remark';
      if (existPrints.contains(fp)) {
        dup++;
        continue;
      }
      if (kindKey == 'income' || kindKey == 'expense') {
        await DB.insert('finance', {
          'kind': kindKey,
          'category': who,
          'amount_cents': amount,
          'date': dateMs,
          'remark': remark,
        });
      } else {
        final partnerId = await _ensurePartner(
            kindKey == 'receive' ? 'customer' : 'supplier', who);
        await DB.insert('payments', {
          'partner_id': partnerId,
          'partner_name': who,
          'kind': kindKey,
          'amount_cents': amount,
          'date': dateMs,
          'remark': remark,
          'order_id': null,
        });
      }
      existPrints.add(fp);
      added++;
    }
    return '导入完成：新增 $added 条，重复跳过 $dup 条，无效跳过 $skipped 行';
  }
}
