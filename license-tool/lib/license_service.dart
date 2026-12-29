import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// 冰淇淋授权签名核心。
///
/// 激活码格式（必须与主 App 一致）：
///   base64url(payloadJson) + '.' + base64url(ed25519签名(payloadJson字节))
/// payload = {"v":2,"mid":机器码,"exp":到期unix秒(0=永久),
///            "iat":签发unix秒,"days":天数(0=永久),"jti":唯一编号}
/// jti 为每次签发随机生成的唯一编号（16 字节 hex），主 App 记录已用
/// 编号/激活码指纹，同一激活码在同一台设备只能使用一次，续期必须
/// 重新生成新码。base64url 为 Dart `base64Url.encode` 的标准输出
/// （含 '=' 填充）。
///
/// 私钥（32 字节 Ed25519 种子）绝不写进源码，只由使用者在工具内
/// 粘贴/导入，存放在本机应用沙盒的数据库里（见 store.dart）。
class LicenseService {
  LicenseService._();

  /// 主 App 内置的 Ed25519 公钥（hex，32 字节）。
  /// 导入私钥时校验其派生公钥必须等于此值，不符拒绝导入。
  static const String expectedPublicKeyHex =
      '86e382315126ea56856199447bb8bce1036c89bc34e702c630481db9f6aa11b7';

  static final Ed25519 _algorithm = Ed25519();

  // ---------------------------------------------------------------- 工具

  static List<int> hexDecode(String hex) {
    final clean = hex.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (clean.length.isOdd || !RegExp(r'^[0-9a-f]*$').hasMatch(clean)) {
      throw const FormatException('不是合法的十六进制字符串');
    }
    return List<int>.generate(
      clean.length ~/ 2,
      (i) => int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16),
    );
  }

  static String hexEncode(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// 从一段文本里提取私钥 hex：支持纯 64 位 hex、含 privateKeyHex 字段的
  /// JSON 备份、以及带 0x 前缀/空白/换行的粘贴。提取不到返回 null。
  static String? extractPrivateKeyHex(String text) {
    final trimmed = text.trim();
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          for (final key in const [
            'privateKeyHex',
            'private_key_hex',
            'privateKey',
            'seedHex',
            'seed',
          ]) {
            final value = decoded[key];
            if (value is String && value.trim().isNotEmpty) {
              return _normalizeHexCandidate(value);
            }
          }
        }
      } catch (_) {
        // 不是 JSON 就继续按纯文本找 hex。
      }
    }
    // 纯文本：在全文中找一段 64 位 hex。
    final match = RegExp(r'[0-9a-fA-F]{64}').firstMatch(trimmed);
    if (match != null) return match.group(0)!.toLowerCase();
    return _normalizeHexCandidate(trimmed);
  }

  static String? _normalizeHexCandidate(String value) {
    var v = value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (v.startsWith('0x')) v = v.substring(2);
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(v)) return v;
    return null;
  }

  // ---------------------------------------------------------------- 密钥

  /// 校验私钥种子 hex：必须是 32 字节，且派生公钥等于内置公钥。
  /// 通过返回规范化后的小写 hex；不通过抛出带中文说明的 [FormatException]。
  static Future<String> validatePrivateKeyHex(String input) async {
    final hex = extractPrivateKeyHex(input);
    if (hex == null) {
      throw const FormatException(
        '私钥格式不对：需要 32 字节种子的 64 位十六进制字符串。',
      );
    }
    final seed = hexDecode(hex);
    if (seed.length != 32) {
      throw const FormatException('私钥长度不对：需要 32 字节种子。');
    }
    final keyPair = await _algorithm.newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    final derived = hexEncode(publicKey.bytes);
    if (derived != expectedPublicKeyHex) {
      throw const FormatException(
        '这把私钥与冰淇淋软件的公钥不匹配，已拒绝导入。\n'
        '请确认粘贴的是冰淇淋授权私钥种子（32 字节十六进制），不要混入其他密钥。',
      );
    }
    return hex;
  }

  // ---------------------------------------------------------------- 机器码

  /// 规范化机器码：去空白、转大写。payload 里的 mid 用规范化后的原文，
  /// 不增删任何段，确保与主 App 显示/校验的机器码一致。
  static String normalizeMachineCode(String input) =>
      input.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

  // 注意：不收 'IPAD' 这类 4 位词，避免和机器码的四位分组撞车误判。
  static const Set<String> _iosTokens = {'IOS', 'IPHONE', 'APPLE', 'I'};
  static const Set<String> _androidTokens = {'ANDROID', 'AND', 'A'};

  /// 规范机器码：去掉平台段，只保留 BQL-XXXX-XXXX-XXXX-XXXX（旧 ZH- 自动转 BQL-）。
  /// 主 App 机器码无平台段，签发 payload 必须用规范码，
  /// 否则带平台段生成的激活码在主 App 会报机器码不匹配。
  static String canonicalMachineCode(String input) {
    var code = normalizeMachineCode(input)
        .split('-')
        .where((p) => !_iosTokens.contains(p) && !_androidTokens.contains(p))
        .join('-');
    if (code.startsWith('ZH-')) code = 'BQL-${code.substring(3)}';
    return code;
  }

  /// 从机器码识别平台。识别规则：
  /// - BQL-IOS-XXXX-XXXX-XXXX-XXXX / BQL-IPHONE-… / BQL-I-… → iOS
  /// - BQL-ANDROID-… / BQL-AND-… / BQL-A-… → Android
  /// - IOS-BQL-… / ANDROID-BQL-…（平台段在最前）同样识别
  /// - BQL-XXXX-XXXX-XXXX-XXXX（无平台段，旧 ZH- 亦可）→ 返回 null，由使用者手动选。
  static String? detectPlatform(String machineCode) {
    final parts = normalizeMachineCode(machineCode).split('-');
    for (final part in parts) {
      if (_iosTokens.contains(part)) return 'iOS';
      if (_androidTokens.contains(part)) return 'Android';
    }
    return null;
  }

  /// 校验机器码格式。合法形式：
  /// - BQL-XXXX-XXXX-XXXX-XXXX（旧 ZH-XXXX… 亦可，自动转 BQL-）
  /// - BQL-<平台段>-XXXX-XXXX-XXXX-XXXX（平台段为 IOS/ANDROID 等字母段）
  /// - <平台段>-BQL-XXXX-XXXX-XXXX-XXXX-XXXX
  /// 其中 XXXX 为 4 位大写字母/数字。返回 null 表示合法，否则返回错误说明。
  static String? validateMachineCode(String input) {
    final code = normalizeMachineCode(input);
    if (code.isEmpty) return '请先输入或粘贴机器码。';
    final parts = code.split('-');
    // 去掉平台段后，剩下的必须是 BQL（或改名前旧 ZH）+ 四组四位码。
    final core = parts
        .where((p) => !_iosTokens.contains(p) && !_androidTokens.contains(p))
        .toList();
    if (core.length != 5 || (core.first != 'BQL' && core.first != 'ZH')) {
      return '机器码格式不对，应为 BQL-XXXX-XXXX-XXXX-XXXX'
          '（可带平台段，如 BQL-IOS-XXXX-XXXX-XXXX-XXXX）。';
    }
    final groupPattern = RegExp(r'^[A-Z0-9]{4}$');
    for (var i = 1; i < core.length; i++) {
      if (!groupPattern.hasMatch(core[i])) {
        return '机器码格式不对：每段应为 4 位字母或数字，'
            '形如 BQL-XXXX-XXXX-XXXX-XXXX。';
      }
    }
    // 平台段最多出现一次，且只能在 BQL 前后相邻位置。
    final platformCount = parts.length - core.length;
    if (platformCount > 1) return '机器码里平台段重复，请核对后重新粘贴。';
    return null;
  }

  // ---------------------------------------------------------------- 签发

  /// 每次签发随机生成唯一编号（16 字节，32 位 hex）。
  /// 即使机器码、天数、到期、签发秒完全相同，两次生成的激活码也不同，
  /// 主 App 靠它（及整码指纹）保证每个激活码每台设备只能用一次。
  static String newCodeId() {
    final rnd = Random.secure();
    return hexEncode(List<int>.generate(16, (_) => rnd.nextInt(256)));
  }

  /// 生成激活码。
  ///
  /// [privateKeyHex] 已校验过的 32 字节种子 hex；
  /// [machineCode] 规范化后的机器码原文；
  /// [days] 天数（0 = 永久）；[exp] 到期 unix 秒（0 = 永久）；
  /// [iat] 签发 unix 秒；[codeId] 唯一编号，不传则随机生成。
  static Future<String> issueActivationCode({
    required String privateKeyHex,
    required String machineCode,
    required int days,
    required int exp,
    required int iat,
    String? codeId,
  }) async {
    // 字段顺序固定为 v, mid, exp, iat, days, jti，与主 App 约定一致。
    final payload = <String, Object?>{
      'v': 2,
      'mid': machineCode,
      'exp': exp,
      'iat': iat,
      'days': days,
      'jti': (codeId == null || codeId.isEmpty) ? newCodeId() : codeId,
    };
    final payloadBytes = utf8.encode(jsonEncode(payload));
    final keyPair =
        await _algorithm.newKeyPairFromSeed(hexDecode(privateKeyHex));
    final signature = await _algorithm.sign(payloadBytes, keyPair: keyPair);
    return '${base64Url.encode(payloadBytes)}.'
        '${base64Url.encode(signature.bytes)}';
  }

  /// 解析激活码 payload（记录导入/核对时用）。解析失败返回 null。
  /// 注意：这里只解码不验签；验签由主 App 用内置公钥完成。
  static Map<String, dynamic>? decodePayload(String activationCode) {
    try {
      final parts = activationCode.trim().split('.');
      if (parts.length != 2) return null;
      final bytes = base64Url.decode(base64Url.normalize(parts[0]));
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (_) {
      return null;
    }
  }
}
