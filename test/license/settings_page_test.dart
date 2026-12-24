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
const String _version = '0.15.0';
const int _build = 24;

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

Future<void> _pumpSettings(
  WidgetTester tester, {
  required LicenseService licenseService,
  required LicenseState license,
  required Future<void> Function() onDeactivated,
  String version = _version,
  int build = _build,
  String? storageDirectory = _storageDir,
  Size size = const Size(360, 800),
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('设置 / 关于页', () {
    testWidgets('已激活：展示脱敏注册码、激活时间、永久有效、版本、存储目录与架构简述', (tester) async {
      final service = _CountingLicenseService();
      final state = await _activatedState(service);
      await _pumpSettings(
        tester,
        licenseService: service,
        license: state,
        onDeactivated: () async {},
      );

      // 页头与注册状态。
      expect(find.text('设置'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-license-status')),
        findsOneWidget,
      );
      expect(find.text('已激活'), findsOneWidget);
      expect(find.text('已通过离线注册码校验 · 永久授权'), findsOneWidget);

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
      expect(find.text(formatLocalDateTime(activatedAt)), findsOneWidget);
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

      // 关于：应用名、版本 / Build、存储目录。
      expect(find.text('MobileScaner · PointTrail'), findsOneWidget);
      expect(find.text('0.15.0（Build 24）'), findsOneWidget);
      expect(find.text(_storageDir), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('settings-storage')),
            )
            .data,
        _storageDir,
      );

      // 架构简述四个要点。
      expect(find.text('实时建图'), findsOneWidget);
      expect(find.text('保存录包 .zz'), findsOneWidget);
      expect(find.text('PCD 库'), findsOneWidget);
      expect(find.text('注册码'), findsWidgets);

      // 注销入口存在。
      expect(
        find.byKey(const ValueKey<String>('settings-deactivate')),
        findsOneWidget,
      );
      expect(find.text('注销注册码'), findsOneWidget);

      // 不应出现任何服务器 / 账号 / 登录 / 上传配置入口字样。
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
      await tester.tap(button);
      await tester.pumpAndSettle();

      // 确认对话框：说明后果 + 取消 / 确认注销。
      expect(
        find.byKey(const ValueKey<String>('license-deactivate-dialog')),
        findsOneWidget,
      );
      expect(find.text('注销注册码？'), findsOneWidget);
      expect(find.textContaining('需要重新输入注册码'), findsOneWidget);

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

    testWidgets('注销注册码：确认后先 deactivate 再 onDeactivated，并清除本机激活状态', (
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
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('license-confirm-deactivate')),
      );
      await tester.pumpAndSettle();

      expect(service.deactivateCalls, 1);
      expect(deactivatedCalls, 1);
      // 顺序：先清除服务状态，再通知根组件切换页面。
      expect(service.events, <String>['deactivate', 'onDeactivated']);

      final after = await service.getLicenseState();
      expect(after.isActivated, isFalse);
      expect(after.licenseKey, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('license_key'), isFalse);
      expect(prefs.containsKey('activated_at'), isFalse);

      // 已提示用户。
      expect(find.text('已注销注册码，请重新激活'), findsOneWidget);
      // 走完 SnackBar 计时器，避免 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('未激活：显示未激活与占位信息，不提供注销按钮', (tester) async {
      final service = _CountingLicenseService();
      await _pumpSettings(
        tester,
        licenseService: service,
        license: const LicenseState(),
        onDeactivated: () async {},
      );

      expect(find.text('未激活'), findsOneWidget);
      expect(find.text('尚未激活，请输入注册码'), findsOneWidget);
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
      expect(find.text('0.15.0（Build 24）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('已过期：显示已过期、脱敏注册码、到期时间，仍可注销', (tester) async {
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

      expect(find.text('已过期'), findsOneWidget);
      expect(find.text('授权已过期，请重新激活'), findsOneWidget);
      expect(find.text('1234…9AD9'), findsOneWidget);
      expect(find.text(formatLocalDate(expiresAt)), findsOneWidget);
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
      expect(find.text('尚未初始化（完成首次启动后显示）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360×800 + 1.3× 字体：长路径自动换行，不溢出，可滚动到架构说明', (tester) async {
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

      final list = find.byKey(const ValueKey<String>('settings-list'));
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );

      // 长存储路径自动换行可达，不产生横向溢出。
      await tester.scrollUntilVisible(
        find.text(longPath),
        120,
        scrollable: scrollable.first,
        maxScrolls: 20,
      );
      await tester.pump();
      expect(find.text(longPath), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 滚动到底部：架构说明与底部标语可达且不溢出。
      await tester.scrollUntilVisible(
        find.text('离线运行 · 不连接服务器 · 不上传任何数据'),
        120,
        scrollable: scrollable.first,
        maxScrolls: 30,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('实时建图'), findsOneWidget);
      expect(find.text('离线运行 · 不连接服务器 · 不上传任何数据'), findsOneWidget);

      // 注销按钮在小屏上可重新向上滚动到并点开确认框（滚到底后按钮已被懒加载回收，
      // 因此用 scrollUntilVisible 负向滚动，而不是 ensureVisible）。
      final button = find.byKey(const ValueKey<String>('settings-deactivate'));
      await tester.scrollUntilVisible(
        button,
        -160,
        scrollable: scrollable.first,
        maxScrolls: 40,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('注销注册码？'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('license-cancel-deactivate')),
      );
      await tester.pumpAndSettle();
    });
  });
}
