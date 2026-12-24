import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../license/license_service.dart';
import '../../license/license_state.dart';
import '../files/capture_style.dart';

/// 全屏离线注册码激活页（Capture 浅色风格）。
///
/// Capture 激活页的干净布局：浅蓝灰底、大号蓝色钥匙图标、`请输入注册码`、
/// 一行格式提示 `注册码格式：XXX-XXX-XXX-XXX`、白色大输入框（自动大写 /
/// 仅十六进制 / 自动 `XXX-XXX-XXX-XXX` 连字符）、粘贴 / 清空、蓝色主按钮
/// `激活并进入`。无说明段落、无安全提示、无品牌行。
///
/// 逻辑保持：`LicenseService.activate` 校验并写入本机；无效 / 不完整 / 异常
/// 在输入框下方内联提示；成功后 `await widget.onActivated()`。全部离线，
/// 无账号 / 登录 / 服务器 / 网络。横屏 800×360 与 1.3× 字体可滚动不溢出。
class LicenseActivationPage extends StatefulWidget {
  const LicenseActivationPage({
    super.key,
    required this.onActivated,
    this.licenseService,
  });

  /// 激活成功后的回调（根组件据此刷新授权状态并进入主界面）。
  final Future<void> Function() onActivated;

  /// 可选的注册码服务覆盖（测试 / 嵌入）；省略时使用真实 [LicenseService]。
  final LicenseService? licenseService;

  @override
  State<LicenseActivationPage> createState() => _LicenseActivationPageState();
}

class _LicenseActivationPageState extends State<LicenseActivationPage> {
  late final LicenseService _service;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _busy = false;
  bool _activated = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = widget.licenseService ?? LicenseService();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 输入辅助
  // ---------------------------------------------------------------------------

  void _onChanged(String value) {
    // 每次输入都重建：清空错误提示，并让「清空」按钮的可用态跟随输入内容。
    setState(() => _error = null);
  }

  /// 剪贴板粘贴：只提取十六进制注册码字符，自动补连字符并大写。
  Future<void> _pasteFromClipboard() async {
    if (_busy) return;
    final String raw;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      raw = data?.text ?? '';
    } catch (_) {
      if (mounted) showCaptureSnack(context, '无法读取剪贴板');
      return;
    }
    if (!mounted) return;
    final clean = cleanLicenseCode(raw).replaceAll(RegExp(r'[^0-9A-F]'), '');
    if (clean.isEmpty) {
      showCaptureSnack(context, '剪贴板为空');
      return;
    }
    if (clean.length < kLicenseCodeLength) {
      showCaptureSnack(context, '剪贴板内容格式不正确');
      return;
    }
    final code = formatLicenseCode(clean.substring(0, kLicenseCodeLength));
    _controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
    setState(() => _error = null);
    _focusNode.unfocus();
    showCaptureSnack(
      context,
      '已粘贴注册码',
      duration: const Duration(milliseconds: 1500),
    );
  }

  void _clearInput() {
    if (_busy) return;
    _controller.clear();
    setState(() => _error = null);
    _focusNode.requestFocus();
  }

  /// 校验并激活：不完整 → 内联提示；校验失败 → 内联提示「注册码无效」；
  /// 成功后调用 [LicenseActivationPage.onActivated]。
  Future<void> _activate() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final clean = cleanLicenseCode(_controller.text);
    if (clean.length != kLicenseCodeLength) {
      setState(() => _error = '请输入完整注册码');
      return;
    }
    if (!RegExp(r'^[0-9A-F]{12}$').hasMatch(clean)) {
      setState(() => _error = '注册码格式无效');
      return;
    }
    setState(() {
      _busy = true;
      _activated = false;
      _error = null;
    });
    final formatted = formatLicenseCode(clean);
    bool ok;
    try {
      ok = await _service.activate(formatted);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '激活失败，请稍后重试';
      });
      return;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = '注册码无效，请检查后重试';
      });
      return;
    }
    // 激活成功：保持忙碌态（按钮显示「正在进入…」）直到根组件完成切换。
    setState(() => _activated = true);
    try {
      await widget.onActivated();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _activated = false;
        _error = '进入应用失败，请重试';
      });
      return;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _activated = false;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    final buttonLabel = _activated
        ? '正在进入…'
        : busy
        ? '正在激活…'
        : '激活并进入';
    return Scaffold(
      key: const ValueKey<String>('license-activation-page'),
      backgroundColor: CaptureColors.activationBg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 420;
            final topPad = compact ? 8.0 : 20.0;
            return SingleChildScrollView(
              key: const ValueKey<String>('license-scroll'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(24, topPad, 24, 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(0, constraints.maxHeight - topPad - 16),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const Center(
                          child: Icon(
                            Icons.vpn_key_rounded,
                            size: 58,
                            color: CaptureColors.primary,
                          ),
                        ),
                        SizedBox(height: compact ? 8 : 14),
                        const Text(
                          '请输入注册码',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                            letterSpacing: 0.2,
                            color: CaptureColors.text,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '注册码格式：XXX-XXX-XXX-XXX',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            height: 1.35,
                            color: CaptureColors.muted,
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 22),
                        _buildForm(busy: busy, buttonLabel: buttonLabel),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildForm({required bool busy, required String buttonLabel}) {
    final hasError = _error != null;
    final errorColor = hasError
        ? CaptureColors.danger
        : CaptureColors.borderStrong;
    return Column(
      key: const ValueKey<String>('license-form-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TextField(
          key: const ValueKey<String>('license-input'),
          controller: _controller,
          focusNode: _focusNode,
          enabled: !busy,
          autofocus: false,
          maxLines: 1,
          textAlign: TextAlign.center,
          textInputAction: TextInputAction.done,
          keyboardType: TextInputType.text,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          inputFormatters: const <TextInputFormatter>[
            LicenseCodeInputFormatter(),
          ],
          onChanged: _onChanged,
          onSubmitted: (_) => unawaited(_activate()),
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1.3,
            letterSpacing: 2.0,
            color: CaptureColors.text,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            hintText: 'XXX-XXX-XXX-XXX',
            hintStyle: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              height: 1.3,
              letterSpacing: 2.0,
              color: CaptureColors.faint,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
            filled: true,
            fillColor: busy ? CaptureColors.bg : CaptureColors.surface,
            isDense: false,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 15,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: errorColor, width: 1.2),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: errorColor, width: 1.2),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: CaptureColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: hasError ? CaptureColors.danger : CaptureColors.primary,
                width: 1.8,
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: CaptureColors.danger,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      _error!,
                      key: const ValueKey<String>('license-error'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                        color: CaptureColors.danger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 2,
          runSpacing: 0,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            CaptureTextButton(
              key: const ValueKey<String>('license-paste'),
              label: '粘贴',
              icon: Icons.content_paste_rounded,
              onPressed: busy ? null : () => unawaited(_pasteFromClipboard()),
              fontSize: 13.5,
            ),
            CaptureTextButton(
              key: const ValueKey<String>('license-clear'),
              label: '清空',
              icon: Icons.backspace_outlined,
              color: CaptureColors.muted,
              onPressed: busy || _controller.text.isEmpty ? null : _clearInput,
              fontSize: 13.5,
            ),
          ],
        ),
        const SizedBox(height: 8),
        CapturePillButton(
          key: const ValueKey<String>('license-activate'),
          label: buttonLabel,
          busy: busy,
          expand: true,
          height: 52,
          radius: 14,
          fontSize: 16,
          onPressed: busy ? null : () => unawaited(_activate()),
        ),
      ],
    );
  }
}

/// 注册码输入格式化器：
///  * 只保留十六进制字符（`0-9` / `A-F`，与 Capture 的输入约束一致）；
///  * 自动转大写；
///  * 每 3 位插入 `-`，最多 12 位净字符（`XXX-XXX-XXX-XXX`）；
///  * 键入 / 删除 / 粘贴后光标落到末尾（注册码是分段整体，便于连续输入）。
class LicenseCodeInputFormatter extends TextInputFormatter {
  const LicenseCodeInputFormatter();

  static final RegExp _nonHex = RegExp(r'[^0-9A-F]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final clean = newValue.text.toUpperCase().replaceAll(_nonHex, '');
    final limited = clean.length > kLicenseCodeLength
        ? clean.substring(0, kLicenseCodeLength)
        : clean;
    final formatted = formatLicenseCode(limited);
    if (formatted == newValue.text) return newValue;
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
