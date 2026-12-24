import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/license/license_service.dart';
import 'package:pointtrail_flutter/license/license_state.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/license/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _validKey = '123-456-789-AD9';
const String _storageDir =
    '/data/user/0/com.pointtrail.pointtrail_flutter/app_flutter/ZZ';
const String _version = '0.22.0';
const int _build = 31;

/// 记录 deactivate 调用并可与回调比对先后顺序。
class _CountingLicenseService extends LicenseService {
  int deactivateCalls = 0;
  final List<String> events = <String>[];

  @override
  Future<void> deactivate() async {
    deactivateCalls++;
    events.add('deactivate');
    await super.deactivate();
  }
}

/// 横屏真机逻辑尺寸 800×360；宽屏两卡并排。
Future<void> _pumpSettings(
  WidgetTester tester, {
  required LicenseService licenseService,
  required LicenseState license,
  required Future<void> Function() onDeactivated,
  String version = _version,
  int build = _build,
  String? storageDirectory = _storageDir,
  Size size = const Size(800, 360),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPointTrailTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SettingsPage(
          licenseService: licenseService,
          license: license,
          onDeactivated: onDeactivated,
          version: version,
          build: build,
          storageDirectory: storageDirectory,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<LicenseState> _activatedState(LicenseService service) async {
  expect(await service.activate(_validKey), isTrue);
  return service.getLicenseState();
}

Future<void> _flushSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('设置页（Capture 浅色）', () {
    testWidgets('已激活：两卡并排、状态 / 脱敏码 / 激活时间 / 永久有效、版本与存储目录；无说明性文字', (
      tester,
    ) async {
      final service = _CountingLicenseService();
      final state = await _activatedState(service);
      await _pumpSettings(
        tester,
        licenseService: service,
        license: state,
        onDeactivated: () async {},
      );

      // 页头与卡片。
      expect(find.text('设置'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-license-card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-about-card')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-status')),
            )
            .data,
        '已激活',
      );

      // 注册码脱敏展示（前 4…后 4），完整注册码不出现在页面上。
      expect(find.text('1234…9AD9'), findsOneWidget);
      expect(find.text(_validKey), findsNothing);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-key')),
            )
            .data,
        '1234…9AD9',
      );

      // 激活时间与有效期。
      final activatedAt = state.activatedAt!;
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('settings-license-activated-at'),
              ),
            )
            .data,
        formatLocalDateTime(activatedAt),
      );
      expect(find.text('永久有效'), findsOneWidget);

      // 关于：应用名、版本 / Build、存储目录（0.22.0 Build 31）。
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('MobileScaner · PointTrail'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-version')),
            )
            .data,
        '0.22.0（Build 31）',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-storage')),
            )
            .data,
        _storageDir,
      );

      // 注销入口存在。
      expect(
        find.byKey(const ValueKey<String>('settings-deactivate')),
        findsOneWidget,
      );
      expect(find.text('注销注册码'), findsOneWidget);

      // 横屏宽屏：两张卡片并排（同一行，关于卡片在注册码卡片右侧）。
      final licenseRect = tester.getRect(
        find.byKey(const ValueKey<String>('settings-license-card')),
      );
      final aboutRect = tester.getRect(
        find.byKey(const ValueKey<String>('settings-about-card')),
      );
      expect((aboutRect.top - licenseRect.top).abs(), lessThan(0.5));
      expect(aboutRect.left, greaterThan(licenseRect.right));

      // 已移除全部架构 / 说明 / 安全标语类文字。
      for (final prose in <String>[
        '应用架构',
        '实时建图',
        '保存录包 .zz',
        'PCD 库',
        '离线运行',
        '不连接服务器',
        '不上传任何数据',
        '已通过离线注册码校验',
        '尚未激活，请输入注册码',
        '注销会清除',
        '激活后可在本页查看',
      ]) {
        expect(find.textContaining(prose), findsNothing, reason: prose);
      }
      for (final forbidden in <String>[
        '退出登录',
        '切换账号',
        '登录账号',
        '服务器地址',
        '上传设置',
        '上传配置',
        '用户配置',
        'baseUrl',
      ]) {
        expect(find.textContaining(forbidden), findsNothing, reason: forbidden);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('注销注册码：取消不调用 deactivate / 回调', (tester) async {
      final service = _CountingLicenseService();
      final state = await _activatedState(service);
      var deactivatedCalls = 0;
      await _pumpSettings(
        tester,
        licenseService: service,
        license: state,
        onDeactivated: () async {
          deactivatedCalls++;
          service.events.add('onDeactivated');
        },
      );

      final button = find.byKey(const ValueKey<String>('settings-deactivate'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('license-deactivate-dialog')),
        findsOneWidget,
      );
      expect(find.text('注销注册码？'), findsOneWidget);
      expect(find.text('注销后需重新输入注册码。'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('license-cancel-deactivate')),
      );
      await tester.pumpAndSettle();

      expect(service.deactivateCalls, 0);
      expect(deactivatedCalls, 0);
      expect(service.events, isEmpty);
      expect(
        find.byKey(const ValueKey<String>('license-deactivate-dialog')),
        findsNothing,
      );
      expect((await service.getLicenseState()).isActivated, isTrue);
    });

    testWidgets('注销注册码：确认后先 deactivate 再 onDeactivated，清除状态并短提示', (
      tester,
    ) async {
      final service = _CountingLicenseService();
      final state = await _activatedState(service);
      var deactivatedCalls = 0;
      await _pumpSettings(
        tester,
        licenseService: service,
        license: state,
        onDeactivated: () async {
          deactivatedCalls++;
          service.events.add('onDeactivated');
        },
      );

      final button = find.byKey(const ValueKey<String>('settings-deactivate'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('license-confirm-deactivate')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));

      // 真实 IO（SharedPreferences）完成后检查。
      for (var i = 0; i < 40 && deactivatedCalls == 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(service.deactivateCalls, 1);
      expect(deactivatedCalls, 1);
      expect(service.events, <String>['deactivate', 'onDeactivated']);

      final after = await service.getLicenseState();
      expect(after.isActivated, isFalse);
      expect(after.licenseKey, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('license_key'), isFalse);
      expect(prefs.containsKey('activated_at'), isFalse);

      expect(find.text('已注销注册码，请重新激活'), findsOneWidget);
      await _flushSnackBars(tester);
    });

    testWidgets('未激活：显示未激活徽标与占位值，不提供注销按钮；无说明文案', (tester) async {
      final service = _CountingLicenseService();
      await _pumpSettings(
        tester,
        licenseService: service,
        license: const LicenseState(),
        onDeactivated: () async {},
      );

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-status')),
            )
            .data,
        '未激活',
      );
      expect(find.text('注销注册码'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('settings-deactivate')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-key')),
            )
            .data,
        '—',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('settings-license-activated-at'),
              ),
            )
            .data,
        '—',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-version')),
            )
            .data,
        '0.22.0（Build 31）',
      );
      for (final prose in <String>['尚未激活', '请输入注册码', '激活后可在本页查看']) {
        expect(find.textContaining(prose), findsNothing, reason: prose);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('已过期：状态已过期、脱敏码、到期时间，仍可注销', (tester) async {
      final service = _CountingLicenseService();
      final activatedAt = DateTime(2020, 1, 1, 8, 30, 0);
      final expiresAt = DateTime(2020, 6, 1);
      final expired = LicenseState(
        isActivated: true,
        licenseKey: _validKey,
        activatedAt: activatedAt,
        expiresAt: expiresAt,
      );
      await _pumpSettings(
        tester,
        licenseService: service,
        license: expired,
        onDeactivated: () async {},
      );

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-status')),
            )
            .data,
        '已过期',
      );
      expect(find.text('1234…9AD9'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-license-expiry')),
            )
            .data,
        formatLocalDate(expiresAt),
      );
      expect(find.text('永久有效'), findsNothing);
      expect(find.text('注销注册码'), findsOneWidget);
    });

    testWidgets('存储目录未初始化 / 版本与构建号透传', (tester) async {
      final service = _CountingLicenseService();
      await _pumpSettings(
        tester,
        licenseService: service,
        license: const LicenseState(),
        onDeactivated: () async {},
        version: '1.2.3',
        build: 99,
        storageDirectory: null,
      );

      expect(find.text('1.2.3（Build 99）'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-storage')),
            )
            .data,
        '尚未初始化',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('800×360 + 1.3× 字体：长路径换行、两卡并排可滚动且无溢出，注销确认框可用', (tester) async {
      final service = _CountingLicenseService();
      final state = await _activatedState(service);
      const longPath =
          '/storage/emulated/0/Android/data/com.pointtrail.pointtrail_flutter/files/ZZ/very_long_library_directory_name';
      await _pumpSettings(
        tester,
        licenseService: service,
        license: state,
        onDeactivated: () async {},
        textScale: 1.3,
        storageDirectory: longPath,
      );
      expect(tester.takeException(), isNull);

      // 长路径完整存在于关于卡片中，且自动换行不溢出。
      expect(find.text(longPath), findsOneWidget);
      final list = find.byKey(const ValueKey<String>('settings-list'));
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text(longPath),
        120,
        scrollable: scrollable.first,
        maxScrolls: 20,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 注销按钮可滚动到并打开确认框。
      final button = find.byKey(const ValueKey<String>('settings-deactivate'));
      await tester.scrollUntilVisible(
        button,
        -120,
        scrollable: scrollable.first,
        maxScrolls: 30,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('注销注册码？'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('license-cancel-deactivate')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
