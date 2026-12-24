import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/license/license_service.dart';
import 'package:pointtrail_flutter/license/license_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 已知答案：`SHA-256(data + 'YourSecretKey2026')` 十六进制大写的前 3 位。
const String _kSecret = 'YourSecretKey2026';

String _expectedChecksum(String data) {
  final digest = sha256.convert(utf8.encode('$data$_kSecret'));
  return digest.toString().toUpperCase().substring(0, 3);
}

String _keyFor(String data) {
  final full = '$data${_expectedChecksum(data)}';
  return '${full.substring(0, 3)}-${full.substring(3, 6)}-'
      '${full.substring(6, 9)}-${full.substring(9, 12)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('校验算法（与 Capture 保持一致）', () {
    test('SHA-256(data + YourSecretKey2026) 前 3 位大写的已知向量', () {
      // 硬编码向量：证明盐值、哈希与截取规则与 Capture 完全一致。
      expect(_expectedChecksum('123456789'), 'AD9');
      expect(_expectedChecksum('ABCDEFGHI'), '3F7');
      expect(_expectedChecksum('000000001'), '78B');
      expect(_keyFor('123456789'), '123-456-789-AD9');
      expect(_keyFor('ABCDEFGHI'), 'ABC-DEF-GHI-3F7');
      expect(_keyFor('000000001'), '000-000-001-78B');
    });

    test('已知有效注册码通过校验（含大小写 / 无连字符形式）', () async {
      final service = LicenseService();
      expect(await service.validateLicenseKey('123-456-789-AD9'), isTrue);
      expect(await service.validateLicenseKey('000-000-001-78B'), isTrue);
      expect(await service.validateLicenseKey('ABC-DEF-GHI-3F7'), isTrue);
      // Capture 原版：去掉 '-' 后转大写再校验。
      expect(await service.validateLicenseKey('123456789ad9'), isTrue);
      expect(await service.validateLicenseKey('123-456-789-ad9'), isTrue);
      expect(await service.validateLicenseKey('abcdefghi3f7'), isTrue);
    });

    test('任意 9 位数据生成的注册码都能通过校验（随机数据）', () async {
      final service = LicenseService();
      for (final data in <String>[
        '000000000',
        '111111111',
        '987654321',
        'A1B2C3D4E',
        'FFFFF0000',
        '12AB34CD5',
      ]) {
        expect(
          await service.validateLicenseKey(_keyFor(data)),
          isTrue,
          reason: 'data=$data',
        );
      }
    });

    test('篡改任意一位（数据或校验码）都会失败', () async {
      final service = LicenseService();
      // 篡改校验码末位。
      expect(await service.validateLicenseKey('123-456-789-AD8'), isFalse);
      expect(await service.validateLicenseKey('123-456-789-AD0'), isFalse);
      // 篡改数据首位（校验码不变）。
      expect(await service.validateLicenseKey('223-456-789-AD9'), isFalse);
      // 交换数据字符顺序。
      expect(await service.validateLicenseKey('213-456-789-AD9'), isFalse);
      // 校验码换成另一组合法数据的校验码。
      expect(await service.validateLicenseKey('123-456-789-3F7'), isFalse);
    });

    test('太短 / 太长 / 空 / 空白 / 非十六进制字符都会失败', () async {
      final service = LicenseService();
      expect(await service.validateLicenseKey(''), isFalse);
      expect(await service.validateLicenseKey('   '), isFalse);
      expect(await service.validateLicenseKey('123-456-789-AD'), isFalse);
      expect(await service.validateLicenseKey('123-456-789'), isFalse);
      expect(await service.validateLicenseKey('123-456-789-AD90'), isFalse);
      expect(await service.validateLicenseKey('123456789AD90'), isFalse);
      // 12 位但不是合法校验码（长度 / 字符集都不满足）。
      expect(await service.validateLicenseKey('ZZZ-ZZZ-ZZZ-ZZZ'), isFalse);
      expect(await service.validateLicenseKey('GHI-JKL-MNO-PQR'), isFalse);
      // 尾部空格不会被去空白（Capture 原版只去掉 '-'）。
      expect(await service.validateLicenseKey('123-456-789-AD9 '), isFalse);
      expect(await service.validateLicenseKey(' 123-456-789-AD9'), isFalse);
      // 格式异常但长度恰好 12 的带空格字符串。
      expect(await service.validateLicenseKey('123 456 789 AD9'), isFalse);
    });
  });

  group('generateLicenseKey', () {
    test('生成 XXX-XXX-XXX-XXX 形式、校验通过且与格式化结果一致', () async {
      final service = LicenseService();
      for (var i = 0; i < 5; i++) {
        final key = service.generateLicenseKey();
        expect(
          key,
          matches(RegExp(r'^[0-9]{3}-[0-9]{3}-[0-9]{3}-[0-9A-F]{3}$')),
          reason: 'key=$key',
        );
        expect(cleanLicenseCode(key).length, 12);
        expect(formatLicenseCode(key), key);
        expect(await service.validateLicenseKey(key), isTrue, reason: key);
      }
    });
  });

  group('activate / getLicenseState', () {
    test('有效注册码激活成功并写入 license_key / activated_at（永久授权）', () async {
      final service = LicenseService();
      const key = '123-456-789-AD9';
      final before = DateTime.now();
      expect(await service.activate(key), isTrue);
      final after = DateTime.now();

      final state = await service.getLicenseState();
      expect(state.isActivated, isTrue);
      expect(state.isValid, isTrue);
      expect(state.isExpired, isFalse);
      expect(state.isPermanent, isTrue);
      expect(state.licenseKey, key);
      expect(state.activatedAt, isNotNull);
      expect(state.expiresAt, isNull);
      final activatedAt = state.activatedAt!;
      expect(
        activatedAt.isBefore(before.subtract(const Duration(seconds: 1))),
        isFalse,
      );
      expect(
        activatedAt.isAfter(after.add(const Duration(seconds: 1))),
        isFalse,
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('license_key'), key);
      expect(prefs.getString('activated_at'), activatedAt.toIso8601String());
      expect(prefs.containsKey('expires_at'), isFalse);
    });

    test('无效注册码激活返回 false，不写入任何状态', () async {
      final service = LicenseService();
      expect(await service.activate('123-456-789-AD8'), isFalse);
      expect(await service.activate('too-short'), isFalse);
      expect(await service.activate(''), isFalse);

      final state = await service.getLicenseState();
      expect(state.isActivated, isFalse);
      expect(state.isValid, isFalse);
      expect(state.licenseKey, isNull);
      expect(state.activatedAt, isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('license_key'), isFalse);
      expect(prefs.containsKey('activated_at'), isFalse);
    });

    test('激活时按传入原文保存（Capture 行为）；无连字符 / 小写输入同样校验通过', () async {
      final service = LicenseService();
      expect(await service.activate('123456789ad9'), isTrue);
      final state = await service.getLicenseState();
      expect(state.isActivated, isTrue);
      expect(state.licenseKey, '123456789ad9');
      // 展示辅助仍可正常脱敏与格式化。
      expect(state.maskedKey, '1234…9AD9');
    });

    test('空白 / 首次启动状态为未激活', () async {
      final state = await LicenseService().getLicenseState();
      expect(state.isActivated, isFalse);
      expect(state.isValid, isFalse);
      expect(state.isExpired, isFalse);
      expect(state.licenseKey, isNull);
      expect(state.activatedAt, isNull);
      expect(state.expiresAt, isNull);
      expect(state.maskedKey, '••••••••');
    });
  });

  group('状态往返 / 过期 / 注销', () {
    test('从 SharedPreferences 往返读取完整状态（含过期时间）', () async {
      const key = 'ABC-DEF-GHI-3F7';
      final activatedAt = DateTime(2026, 12, 24, 14, 8, 31);
      final expiresAt = DateTime(2099, 1, 1, 0, 0, 0);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'license_key': key,
        'activated_at': activatedAt.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
      });

      final state = await LicenseService().getLicenseState();
      expect(state.isActivated, isTrue);
      expect(state.licenseKey, key);
      expect(state.activatedAt, activatedAt);
      expect(state.expiresAt, expiresAt);
      expect(state.isExpired, isFalse);
      expect(state.isValid, isTrue);
      expect(state.isPermanent, isFalse);
      // 净字符为 ABCDEFGHI3F7：保留前 4 位 ABCD 与后 4 位 I3F7。
      expect(state.maskedKey, 'ABCD…I3F7');
    });

    test('过期授权：isActivated 仍为 true 但 isExpired / isValid 反映过期', () async {
      final activatedAt = DateTime(2020, 1, 1);
      final expiresAt = DateTime(2020, 6, 1);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'license_key': '123-456-789-AD9',
        'activated_at': activatedAt.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
      });

      final state = await LicenseService().getLicenseState();
      expect(state.isActivated, isTrue);
      expect(state.isExpired, isTrue);
      expect(state.isValid, isFalse);
      expect(state.isPermanent, isFalse);
      expect(state.expiresAt, expiresAt);
    });

    test('存储不完整（缺 activated_at 或 license_key）时视为未激活', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'license_key': '123-456-789-AD9',
      });
      expect((await LicenseService().getLicenseState()).isActivated, isFalse);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'activated_at': DateTime(2026, 1, 1).toIso8601String(),
      });
      expect((await LicenseService().getLicenseState()).isActivated, isFalse);
    });

    test('deactivate 清除三个键；可重复调用；之后状态回到未激活', () async {
      final service = LicenseService();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'license_key': '123-456-789-AD9',
        'activated_at': DateTime(2026, 12, 24).toIso8601String(),
        'expires_at': DateTime(2099, 1, 1).toIso8601String(),
      });
      expect((await service.getLicenseState()).isActivated, isTrue);

      await service.deactivate();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('license_key'), isFalse);
      expect(prefs.containsKey('activated_at'), isFalse);
      expect(prefs.containsKey('expires_at'), isFalse);
      final state = await service.getLicenseState();
      expect(state.isActivated, isFalse);
      expect(state.isValid, isFalse);

      // 幂等：再次注销不抛异常。
      await service.deactivate();
      expect((await service.getLicenseState()).isActivated, isFalse);

      // 注销后重新激活同一个注册码可再次成功。
      expect(await service.activate('123-456-789-AD9'), isTrue);
      expect((await service.getLicenseState()).isActivated, isTrue);
    });
  });

  group('展示 / 输入辅助（license_state.dart）', () {
    test('cleanLicenseCode 去掉连字符与空白并转大写', () {
      expect(cleanLicenseCode(' abc-123 def '), 'ABC123DEF');
      expect(cleanLicenseCode('123-456-789-AD9'), '123456789AD9');
      expect(cleanLicenseCode(''), '');
    });

    test('formatLicenseCode 每 3 位加连字符、超长截断、支持不完整输入', () {
      expect(formatLicenseCode(''), '');
      expect(formatLicenseCode('abc'), 'ABC');
      expect(formatLicenseCode('abcd'), 'ABC-D');
      expect(formatLicenseCode('abcdef'), 'ABC-DEF');
      expect(formatLicenseCode('abcdefghi'), 'ABC-DEF-GHI');
      expect(formatLicenseCode('abcdefghijkl'), 'ABC-DEF-GHI-JKL');
      expect(formatLicenseCode('123456789ad9'), '123-456-789-AD9');
      expect(formatLicenseCode('123-456-789-AD9'), '123-456-789-AD9');
      expect(formatLicenseCode('123456789012345'), '123-456-789-012');
      expect(formatLicenseCode(' 12 34-56 78 9a bc '), '123-456-789-ABC');
    });

    test('maskLicenseCode 仅保留前 4 与后 4 位', () {
      expect(maskLicenseCode('123-456-789-AD9'), '1234…9AD9');
      expect(maskLicenseCode('123456789AD9'), '1234…9AD9');
      expect(maskLicenseCode('abc-def-ghi-3f7'), 'ABCD…I3F7');
      expect(maskLicenseCode(null), '••••••••');
      expect(maskLicenseCode(''), '••••••••');
      expect(maskLicenseCode('ABC'), '••••••••');
      expect(maskLicenseCode('12345678'), '••••••••');
    });

    test('LicenseState 状态判定与 copyWith', () {
      const inactive = LicenseState();
      expect(inactive.isActivated, isFalse);
      expect(inactive.isValid, isFalse);
      expect(inactive.isPermanent, isTrue);
      expect(inactive.isExpired, isFalse);
      expect(inactive.maskedKey, '••••••••');

      final permanent = LicenseState(
        isActivated: true,
        licenseKey: '123-456-789-AD9',
        activatedAt: DateTime(2026, 12, 24, 14, 8, 31),
      );
      expect(permanent.isValid, isTrue);
      expect(permanent.isExpired, isFalse);
      expect(permanent.isPermanent, isTrue);
      expect(permanent.maskedKey, '1234…9AD9');

      final copied = permanent.copyWith(licenseKey: 'ABC-DEF-GHI-3F7');
      expect(copied.licenseKey, 'ABC-DEF-GHI-3F7');
      expect(copied.isActivated, isTrue);
      expect(copied.activatedAt, permanent.activatedAt);
      expect(copied.expiresAt, isNull);

      final expired = LicenseState(
        isActivated: true,
        licenseKey: '123-456-789-AD9',
        activatedAt: DateTime(2020, 1, 1),
        expiresAt: DateTime(2020, 2, 1),
      );
      expect(expired.isExpired, isTrue);
      expect(expired.isValid, isFalse);
      expect(expired.isPermanent, isFalse);
    });
  });
}
