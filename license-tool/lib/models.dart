/// 一条授权记录（生成历史）。
class LicenseRecord {
  const LicenseRecord({
    this.id,
    required this.machineCode,
    required this.platform,
    required this.customer,
    required this.note,
    required this.days,
    required this.exp,
    required this.iat,
    required this.activationCode,
    required this.kind,
  });

  final int? id;

  /// 机器码，如 BQL-XXXX-XXXX-XXXX（可能带平台段，如 BQL-IOS-XXXX-XXXX-XXXX；旧 ZH- 亦可）。
  final String machineCode;

  /// 'iOS' 或 'Android'（记录用，不进入激活码 payload）。
  final String platform;

  /// 客户姓名。
  final String customer;

  /// 备注。
  final String note;

  /// 授权天数，0 = 永久。续期时为本次续加的天数。
  final int days;

  /// 到期 unix 秒，0 = 永久。
  final int exp;

  /// 签发 unix 秒。
  final int iat;

  /// 完整激活码。
  final String activationCode;

  /// 'new' 新授权 / 'renew' 续期 / 'permanent' 永久。
  final String kind;

  bool get isPermanent => exp == 0;

  bool get isExpired =>
      exp != 0 && exp <= DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// 剩余天数（向上取整），永久返回 null，已过期返回 <=0。
  int? get remainingDays {
    if (exp == 0) return null;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = exp - nowSec;
    if (diff <= 0) return diff ~/ 86400;
    return (diff + 86399) ~/ 86400;
  }

  Map<String, Object?> toMap() => <String, Object?>{
        if (id != null) 'id': id,
        'machine_code': machineCode,
        'platform': platform,
        'customer': customer,
        'note': note,
        'days': days,
        'exp': exp,
        'iat': iat,
        'activation_code': activationCode,
        'kind': kind,
      };

  factory LicenseRecord.fromMap(Map<String, Object?> map) {
    return LicenseRecord(
      id: (map['id'] as num?)?.toInt(),
      machineCode: (map['machine_code'] as String?) ?? '',
      platform: (map['platform'] as String?) ?? '',
      customer: (map['customer'] as String?) ?? '',
      note: (map['note'] as String?) ?? '',
      days: (map['days'] as num?)?.toInt() ?? 0,
      exp: (map['exp'] as num?)?.toInt() ?? 0,
      iat: (map['iat'] as num?)?.toInt() ?? 0,
      activationCode: (map['activation_code'] as String?) ?? '',
      kind: (map['kind'] as String?) ?? 'new',
    );
  }

  /// 备份 JSON 里的字段（不含本地自增 id，双端互通靠激活码去重）。
  Map<String, Object?> toBackupJson() => <String, Object?>{
        'machineCode': machineCode,
        'platform': platform,
        'customer': customer,
        'note': note,
        'days': days,
        'exp': exp,
        'iat': iat,
        'activationCode': activationCode,
        'kind': kind,
      };

  factory LicenseRecord.fromBackupJson(Map<String, dynamic> json) {
    return LicenseRecord(
      machineCode: (json['machineCode'] as String?) ?? '',
      platform: (json['platform'] as String?) ?? '',
      customer: (json['customer'] as String?) ?? '',
      note: (json['note'] as String?) ?? '',
      days: (json['days'] as num?)?.toInt() ?? 0,
      exp: (json['exp'] as num?)?.toInt() ?? 0,
      iat: (json['iat'] as num?)?.toInt() ?? 0,
      activationCode: (json['activationCode'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'new',
    );
  }
}

/// 从记录页点「续期」时预填到生成页的数据。
class RenewPrefill {
  const RenewPrefill({
    required this.machineCode,
    required this.platform,
    required this.customer,
    required this.note,
    required this.originalExp,
  });

  final String machineCode;
  final String platform;
  final String customer;
  final String note;

  /// 原到期 unix 秒，0 = 永久（永久无需续期，界面会提示）。
  final int originalExp;
}
