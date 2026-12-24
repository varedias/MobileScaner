/// 离线注册码服务（从 Capture 原版 `services/license_service.dart` 移植）。
///
/// 设计约束（与 Capture 完全一致，勿改动算法或存储键）：
///  * 注册码为 12 位：前 9 位数据 + 后 3 位校验码，展示为 `XXX-XXX-XXX-XXX`；
///  * 校验码 = `SHA-256(data + _secretKey)` 十六进制大写的前 3 位；
///  * 状态保存在本机 `SharedPreferences`，键为 `license_key`、`activated_at`、
///    `expires_at`（当前不写入过期时间，即永久授权）；
///  * 面向管理工具保留 `generateLicenseKey()`（按当前毫秒时间戳生成）；
///  * 不包含服务器、账号、登录或网络请求，激活与校验都在本机完成。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'license_state.dart';

/// 离线注册码的校验、激活、读取与注销。
///
/// 测试中可以直接使用（配合 `SharedPreferences.setMockInitialValues`），
/// 也可以继承后覆写 [activate] / [deactivate] 以观察调用。
class LicenseService {
  /// SharedPreferences：已激活的注册码（保持用户输入 / 格式化后的原文）。
  static const String _keyLicenseKey = 'license_key';

  /// SharedPreferences：激活时间（ISO-8601 字符串）。
  static const String _keyActivatedAt = 'activated_at';

  /// SharedPreferences：过期时间（ISO-8601 字符串，当前不写入 = 永久）。
  static const String _keyExpiresAt = 'expires_at';

  /// 校验码盐值 —— 与 Capture 原版完全一致，请勿更改。
  static const String _secretKey = 'YourSecretKey2026';

  /// 校验注册码的格式与有效性。
  ///
  /// 规则与 Capture 原版完全一致：去掉 `-` 后转大写，长度必须为 12；
  /// 前 9 位为数据，后 3 位必须等于 `SHA-256(data + _secretKey)` 的前 3 位
  /// 十六进制大写字符。非 12 位、被篡改或包含非法字符的注册码返回 `false`。
  Future<bool> validateLicenseKey(String licenseKey) async {
    // 移除连字符
    final cleanKey = licenseKey.replaceAll('-', '').toUpperCase();

    // 检查长度
    if (cleanKey.length != kLicenseCodeLength) {
      return false;
    }

    // 验证格式（前 9 位为数据，后 3 位为校验码）
    try {
      final data = cleanKey.substring(0, 9);
      final checksum = cleanKey.substring(9, 12);

      // 计算校验码
      final calculatedChecksum = _calculateChecksum(data);

      return checksum == calculatedChecksum;
    } catch (e) {
      return false;
    }
  }

  /// 激活注册码：校验通过后把注册码与激活时间写入本机存储，永久有效。
  ///
  /// 无效注册码返回 `false` 且不写入任何状态；写入异常向上抛出，由页面提示。
  Future<bool> activate(String licenseKey) async {
    if (!await validateLicenseKey(licenseKey)) {
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();

    // 保存激活信息
    await prefs.setString(_keyLicenseKey, licenseKey);
    await prefs.setString(_keyActivatedAt, now.toIso8601String());

    // 根据注册码类型设置过期时间（可选）
    // 这里设置为永久授权，如需时间限制可以设置过期时间
    // await prefs.setString(_keyExpiresAt, expiresAt.toIso8601String());

    return true;
  }

  /// 获取当前激活状态；未激活或存储不完整时返回 `LicenseState()`（未激活）。
  Future<LicenseState> getLicenseState() async {
    final prefs = await SharedPreferences.getInstance();

    final licenseKey = prefs.getString(_keyLicenseKey);
    final activatedAtStr = prefs.getString(_keyActivatedAt);
    final expiresAtStr = prefs.getString(_keyExpiresAt);

    if (licenseKey == null || activatedAtStr == null) {
      return const LicenseState();
    }

    return LicenseState(
      isActivated: true,
      licenseKey: licenseKey,
      activatedAt: DateTime.parse(activatedAtStr),
      expiresAt: expiresAtStr != null ? DateTime.parse(expiresAtStr) : null,
    );
  }

  /// 清除本机激活信息（注销注册码 / 测试重置）。
  Future<void> deactivate() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyLicenseKey);
    await prefs.remove(_keyActivatedAt);
    await prefs.remove(_keyExpiresAt);
  }

  /// 计算校验码（用于验证与生成注册码）：SHA-256 十六进制大写的前 3 位。
  String _calculateChecksum(String data) {
    final input = '$data$_secretKey';
    final bytes = utf8.encode(input);
    final hash = sha256.convert(bytes);
    final hashString = hash.toString().toUpperCase();

    // 取哈希的前3位作为校验码
    return hashString.substring(0, 3);
  }

  /// 生成注册码（用于管理员生成注册码）。
  ///
  /// 与 Capture 原版一致：取当前毫秒时间戳后 9 位作为数据 + 3 位校验码，
  /// 格式化为 `XXX-XXX-XXX-XXX`。正式发布时注册码应由独立管理工具生成，
  /// 本方法仅为兼容保留。
  String generateLicenseKey() {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final random = timestamp.toString().substring(
      timestamp.toString().length - 9,
    );
    final checksum = _calculateChecksum(random);
    final fullKey = '$random$checksum';

    // 格式化为 XXX-XXX-XXX-XXX
    return '${fullKey.substring(0, 3)}-${fullKey.substring(3, 6)}-${fullKey.substring(6, 9)}-${fullKey.substring(9, 12)}';
  }
}
