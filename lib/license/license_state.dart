/// 离线注册码的状态模型与展示 / 输入辅助函数。
///
/// 本文件从 Capture 原版 `models/license_state.dart` 移植：字段含义、默认值
/// 与 `isExpired` / `isValid` 的判定逻辑保持一致。应用不包含账号、登录或
/// 服务器校验，注册码完全在本机离线校验（见 `LicenseService`）。
library;

/// 注册码的净长度（去掉连字符后为 12 位）。
const int kLicenseCodeLength = 12;

/// 注册码每段的字符数：`XXX-XXX-XXX-XXX`。
const int kLicenseCodeGroupLength = 3;

/// 注册码状态模型。
///
/// * [isActivated]：本机是否已保存过有效的激活记录；
/// * [licenseKey]：激活时输入的注册码（保持 Capture 的存储格式）；
/// * [activatedAt]：激活时间（本地时间）；
/// * [expiresAt]：过期时间；`null` 表示永久授权（Capture 目前始终为永久）。
class LicenseState {
  const LicenseState({
    this.isActivated = false,
    this.licenseKey,
    this.activatedAt,
    this.expiresAt,
  });

  /// 本机是否已激活（不判断过期）。
  final bool isActivated;

  /// 已激活的注册码；未激活时为 `null`。
  final String? licenseKey;

  /// 激活时间；未激活时为 `null`。
  final DateTime? activatedAt;

  /// 过期时间；`null` 表示永久授权。
  final DateTime? expiresAt;

  /// 是否已过期。永久授权（[expiresAt] 为 `null`）永不过期。
  bool get isExpired {
    final expires = expiresAt;
    if (expires == null) return false;
    return DateTime.now().isAfter(expires);
  }

  /// 是否有效：已激活且未过期。
  bool get isValid => isActivated && !isExpired;

  /// 是否永久授权（无过期时间）。
  bool get isPermanent => expiresAt == null;

  /// 展示用的脱敏注册码：保留前 4 位与后 4 位，例如 `ABCD…3456`。
  ///
  /// 未激活或格式异常时返回 `—`。完整注册码不会在设置页直接展示。
  String get maskedKey => maskLicenseCode(licenseKey);

  /// 返回替换了部分字段的新状态；`null` 参数沿用当前值（与 Capture 一致）。
  LicenseState copyWith({
    bool? isActivated,
    String? licenseKey,
    DateTime? activatedAt,
    DateTime? expiresAt,
  }) {
    return LicenseState(
      isActivated: isActivated ?? this.isActivated,
      licenseKey: licenseKey ?? this.licenseKey,
      activatedAt: activatedAt ?? this.activatedAt,
      expiresAt: expiresAt ?? this.expiresAt,
    );
  }

  @override
  String toString() =>
      'LicenseState(isActivated: $isActivated, activatedAt: $activatedAt, '
      'expiresAt: $expiresAt)';
}

/// 清洗用户输入 / 剪贴板内容：去掉连字符与空白并转为大写，便于重新格式化。
///
/// 仅用于输入框与展示；[LicenseService.validateLicenseKey] 保持 Capture 的
/// 原始校验规则（只忽略连字符），不会调用本函数。
String cleanLicenseCode(String raw) =>
    raw.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();

/// 把注册码格式化为 `XXX-XXX-XXX-XXX`。
///
/// 超长输入只保留前 12 位；支持不完整的输入（例如 `ABCD` → `ABC-D`），
/// 因此可以直接作为输入框的实时格式化结果。
String formatLicenseCode(String raw) {
  final clean = cleanLicenseCode(raw);
  final limited = clean.length > kLicenseCodeLength
      ? clean.substring(0, kLicenseCodeLength)
      : clean;
  final buffer = StringBuffer();
  for (var i = 0; i < limited.length; i++) {
    if (i > 0 && i % kLicenseCodeGroupLength == 0) buffer.write('-');
    buffer.write(limited[i]);
  }
  return buffer.toString();
}

/// 脱敏展示注册码：仅保留前 4 位与后 4 位，例如 `ABCD…3456`。
///
/// 空值或长度不足 9 位时一律返回圆点，避免泄漏不完整的注册码。
String maskLicenseCode(String? raw) {
  final clean = cleanLicenseCode(
    raw ?? '',
  ).replaceAll(RegExp(r'[^0-9A-Z]'), '');
  if (clean.length <= 8) return '••••••••';
  return '${clean.substring(0, 4)}…${clean.substring(clean.length - 4)}';
}
