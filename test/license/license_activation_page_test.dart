import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/license/license_service.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/license/license_activation_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ValueKey<String> _inputKey = ValueKey<String>('license-input');
const ValueKey<String> _activateKey = ValueKey<String>('license-activate');
const ValueKey<String> _errorKey = ValueKey<String>('license-error');
const ValueKey<String> _pasteKey = ValueKey<String>('license-paste');
const ValueKey<String> _clearKey = ValueKey<String>('license-clear');

/// 已知有效注册码（data=123456789，校验码=AD9）。
const String _validKey = '123-456-789-AD9';

/// 有效格式、但校验码被篡改的注册码。
const String _tamperedKey = '123-456-789-AD8';

/// 记录 activate 调用次数，用于断言「不完整输入不会触达服务」。
class _RecordingLicenseService extends LicenseService {
  int activateCalls = 0;

  @override
  Future<bool> activate(String licenseKey) {
    activateCalls++;
    return super.activate(licenseKey);
  }
}

/// 可手动放行 activate 的服务，用于观察加载态 / 防重复提交。
class _GatedLicenseService extends LicenseService {
  final Completer<bool> gate = Completer<bool>();
  int activateCalls = 0;

  @override
  Future<bool> activate(String licenseKey) {
    activateCalls++;
    return gate.future;
  }
}

/// activate 抛异常的服务（模拟 SharedPreferences 写入失败）。
class _ThrowingLicenseService extends LicenseService {
  @override
  Future<bool> activate(String licenseKey) async {
    throw StateError('storage unavailable');
  }
}

/// 横屏真机逻辑尺寸 800×360（对应 2400×1080 @3x）；1.3× 字体时更容易暴露溢出。
Future<void> _pumpPage(
  WidgetTester tester, {
  required Future<void> Function() onActivated,
  LicenseService? service,
  Size size = const Size(800, 360),
  double textScale = 1.0,
  double keyboardInset = 0,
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
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          viewInsets: EdgeInsets.only(bottom: keyboardInset),
        ),
        child: child!,
      ),
      home: LicenseActivationPage(
        onActivated: onActivated,
        licenseService: service,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _enter(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(_inputKey), text);
  await tester.pump();
}

Future<void> _tapActivate(WidgetTester tester) async {
  final finder = find.byKey(_activateKey);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

String _fieldText(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_inputKey)).controller!.text;

String _errorText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_errorKey)).data ?? '';

/// 让 SnackBar 的自动关闭计时器走完，避免测试结束时仍有 pending timer。
Future<void> _flushSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('注册码激活页（Capture 浅色）', () {
    testWidgets('页面：浅色底、钥匙图标、请输入注册码、格式提示与主按钮；无说明段落', (tester) async {
      await _pumpPage(tester, onActivated: () async {});

      final scaffold = tester.widget<Scaffold>(
        find.byKey(const ValueKey<String>('license-activation-page')),
      );
      expect(scaffold.backgroundColor, const Color(0xFFEAF1F6));
      expect(find.byIcon(Icons.vpn_key_rounded), findsOneWidget);
      expect(find.text('请输入注册码'), findsOneWidget);
      expect(find.text('注册码格式：XXX-XXX-XXX-XXX'), findsOneWidget);
      expect(find.byKey(_inputKey), findsOneWidget);
      expect(find.text('激活并进入'), findsOneWidget);
      expect(find.byKey(_errorKey), findsNothing);

      // 不再出现说明性 / 安全性段落与品牌行。
      for (final prose in <String>[
        '首次使用需要输入注册码',
        '无需登录',
        '无需联网',
        '不上传数据',
        '离线注册',
        'MobileScaner',
        '离线校验',
      ]) {
        expect(find.textContaining(prose), findsNothing, reason: prose);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('有效注册码：调用 activate、写入状态并 await onActivated', (tester) async {
      var activatedCalls = 0;
      final service = LicenseService();
      final key = service.generateLicenseKey();

      await _pumpPage(
        tester,
        service: service,
        onActivated: () async {
          activatedCalls++;
        },
      );

      await _enter(tester, key);
      await _tapActivate(tester);
      await tester.pumpAndSettle();

      expect(activatedCalls, 1);
      expect(find.byKey(_errorKey), findsNothing);
      final state = await service.getLicenseState();
      expect(state.isActivated, isTrue);
      expect(state.isValid, isTrue);
      expect(state.licenseKey, key);
      expect(state.activatedAt, isNotNull);
      // 回调完成后按钮恢复可点（宿主页面仍在时）。
      expect(find.text('激活并进入'), findsOneWidget);
    });

    testWidgets('校验码被篡改：内联报错「注册码无效，请检查后重试」、不回调、不写状态；重新输入会清除错误', (tester) async {
      var activatedCalls = 0;
      final service = _RecordingLicenseService();
      await _pumpPage(
        tester,
        service: service,
        onActivated: () async {
          activatedCalls++;
        },
      );

      await _enter(tester, _tamperedKey);
      await _tapActivate(tester);
      await tester.pumpAndSettle();

      expect(service.activateCalls, 1);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_errorText(tester), '注册码无效，请检查后重试');
      expect(activatedCalls, 0);
      expect((await service.getLicenseState()).isActivated, isFalse);

      await _enter(tester, _validKey);
      expect(find.byKey(_errorKey), findsNothing);
    });

    testWidgets('不完整 / 空注册码：内联提示「请输入完整注册码」，完全不调用 activate / onActivated', (
      tester,
    ) async {
      var activatedCalls = 0;
      final service = _RecordingLicenseService();
      await _pumpPage(
        tester,
        service: service,
        onActivated: () async {
          activatedCalls++;
        },
      );

      await _enter(tester, '123-456');
      await _tapActivate(tester);
      await tester.pumpAndSettle();

      expect(service.activateCalls, 0);
      expect(activatedCalls, 0);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_errorText(tester), '请输入完整注册码');

      await _enter(tester, '');
      await _tapActivate(tester);
      await tester.pumpAndSettle();
      expect(service.activateCalls, 0);
      expect(_errorText(tester), '请输入完整注册码');
    });

    testWidgets('输入自动格式化：大写、仅十六进制、每 3 位加连字符、最多 12 位', (tester) async {
      await _pumpPage(tester, onActivated: () async {});

      await _enter(tester, 'abc123def456');
      expect(_fieldText(tester), 'ABC-123-DEF-456');

      await _enter(tester, 'a1b2c3d4e5f6');
      expect(_fieldText(tester), 'A1B-2C3-D4E-5F6');

      // 非十六进制字符（G-Z、中文、符号）被过滤。
      await _enter(tester, 'gh-ijk 中文 12-34-56-78-ab-cd');
      expect(_fieldText(tester), '123-456-78A-BCD');

      // 超过 12 位净字符时截断。
      await _enter(tester, '12345678901234567890');
      expect(_fieldText(tester), '123-456-789-012');
      expect(_fieldText(tester).replaceAll('-', '').length, 12);
    });

    testWidgets('粘贴：从剪贴板提取注册码并格式化；清空重置输入与错误', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final clipboard = <String, Object?>{'text': ''};
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboard['text']};
        }
        if (call.method == 'Clipboard.setData') return null;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      var activatedCalls = 0;
      await _pumpPage(
        tester,
        onActivated: () async {
          activatedCalls++;
        },
      );

      clipboard['text'] = ' 注册码：${_validKey.toLowerCase()} ';
      await tester.tap(find.byKey(_pasteKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(_fieldText(tester), _validKey);
      expect(find.text('已粘贴注册码'), findsOneWidget);
      await _flushSnackBars(tester);

      // 清空：输入与错误提示都被清除。
      await _enter(tester, _tamperedKey);
      await _tapActivate(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(_errorKey), findsOneWidget);
      await tester.tap(find.byKey(_clearKey));
      await tester.pump();
      expect(_fieldText(tester), '');
      expect(find.byKey(_errorKey), findsNothing);

      // 清空后不会误触发激活。
      expect(activatedCalls, 0);
    });

    testWidgets('粘贴无效内容：短提示且不污染输入框', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final clipboard = <String, Object?>{'text': 'hello'};
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboard['text']};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await _pumpPage(tester, onActivated: () async {});
      await _enter(tester, 'ABC');
      await tester.tap(find.byKey(_pasteKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('剪贴板内容格式不正确'), findsOneWidget);
      expect(_fieldText(tester), 'ABC');
      await _flushSnackBars(tester);
    });

    testWidgets('激活中：显示「正在激活…」与转圈、禁用按钮、防重复提交；失败后恢复并内联报错', (tester) async {
      var activatedCalls = 0;
      final service = _GatedLicenseService();
      await _pumpPage(
        tester,
        service: service,
        onActivated: () async {
          activatedCalls++;
        },
      );

      await _enter(tester, _validKey);
      await _tapActivate(tester);

      expect(service.activateCalls, 1);
      expect(find.text('正在激活…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('激活并进入'), findsNothing);

      // 忙碌期间重复点击不会再次调用服务。
      await tester.tap(find.byKey(_activateKey), warnIfMissed: false);
      await tester.pump();
      expect(service.activateCalls, 1);
      expect(activatedCalls, 0);

      service.gate.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('激活并进入'), findsOneWidget);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_errorText(tester), '注册码无效，请检查后重试');
      expect(activatedCalls, 0);
    });

    testWidgets('激活中：服务成功后放行才调用 onActivated，之后按钮恢复', (tester) async {
      var activatedCalls = 0;
      final service = _GatedLicenseService();
      await _pumpPage(
        tester,
        service: service,
        onActivated: () async {
          activatedCalls++;
        },
      );

      await _enter(tester, _validKey);
      await _tapActivate(tester);
      expect(activatedCalls, 0);
      expect(find.text('正在激活…'), findsOneWidget);

      service.gate.complete(true);
      await tester.pumpAndSettle();
      expect(activatedCalls, 1);
      expect(find.byKey(_errorKey), findsNothing);
      expect(find.text('激活并进入'), findsOneWidget);
    });

    testWidgets('服务抛异常：内联「激活失败，请稍后重试」且不回调', (tester) async {
      var activatedCalls = 0;
      await _pumpPage(
        tester,
        service: _ThrowingLicenseService(),
        onActivated: () async {
          activatedCalls++;
        },
      );
      await _enter(tester, _validKey);
      await _tapActivate(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_errorText(tester), '激活失败，请稍后重试');
      expect(activatedCalls, 0);
      expect(find.text('激活并进入'), findsOneWidget);
    });

    testWidgets('800×360 + 1.3× 字体：页面与报错均不溢出，按钮可滚动可达', (tester) async {
      await _pumpPage(tester, textScale: 1.3, onActivated: () async {});
      expect(tester.takeException(), isNull);

      await _tapActivate(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(find.text('请输入完整注册码'), findsOneWidget);

      await tester.ensureVisible(find.byKey(_errorKey));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(_activateKey), findsOneWidget);
      expect(find.text('请输入注册码'), findsOneWidget);
    });

    testWidgets('800×360 + 1.3× 字体 + 键盘弹出：输入框与按钮可滚动可达，可完成激活', (tester) async {
      var activatedCalls = 0;
      await _pumpPage(
        tester,
        textScale: 1.3,
        keyboardInset: 200,
        onActivated: () async {
          activatedCalls++;
        },
      );
      expect(tester.takeException(), isNull);

      await _enter(tester, _validKey);
      final button = find.byKey(_activateKey);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(button).bottom, lessThanOrEqualTo(360));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(activatedCalls, 1);
    });

    testWidgets('小横屏 640×360 下仍可滚动操作且不溢出', (tester) async {
      await _pumpPage(
        tester,
        size: const Size(640, 360),
        onActivated: () async {},
      );
      expect(tester.takeException(), isNull);
      await _enter(tester, _tamperedKey);
      await _tapActivate(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_errorText(tester), '注册码无效，请检查后重试');
    });
  });
}
