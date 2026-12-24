import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../license/license_service.dart';
import '../../license/license_state.dart';
import '../../theme.dart';
import '../widgets/brand_mark.dart';

/// 全屏离线注册码激活页（Capture 激活页的融合版）。
///
/// 逻辑与功能（全部离线，无账号 / 登录 / 服务器 / 网络）：
///  * 品牌标识 + 说明「注册码在本机离线校验，无需登录、无需联网」；
///  * 单个注册码输入框，实时自动格式化为 `XXX-XXX-XXX-XXX`、自动大写、
///    只接受十六进制字符（与 Capture 相同的 A–F / 0–9 输入约束）；
///  * 「粘贴」读取剪贴板并提取注册码；「清空」重置输入与错误；
///  * 「激活并进入」调用 [LicenseService.activate]；无效 / 不完整 / 异常均在
///    输入框下方内联提示；成功后 `await widget.onActivated()`，由根组件切换
///    到主界面；
///  * 键盘安全（`SingleChildScrollView` + Scaffold 自适应键盘 inset），
///    360×800 与 1.3× 字体下不溢出。
///
/// 测试可注入 [licenseService]（省略时页面自建）。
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
      if (mounted) _snack('无法读取剪贴板，请手动输入注册码');
      return;
    }
    if (!mounted) return;
    final clean = cleanLicenseCode(raw).replaceAll(RegExp(r'[^0-9A-F]'), '');
    if (clean.isEmpty) {
      _snack('剪贴板为空或没有可用的注册码');
      return;
    }
    if (clean.length < kLicenseCodeLength) {
      _snack('剪贴板内容格式不正确');
      return;
    }
    final code = formatLicenseCode(clean.substring(0, kLicenseCodeLength));
    _controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
    setState(() => _error = null);
    _focusNode.unfocus();
    _snack('已粘贴注册码');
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
      setState(() => _error = '请输入完整的 12 位注册码');
      return;
    }
    if (!RegExp(r'^[0-9A-F]{12}$').hasMatch(clean)) {
      setState(() => _error = '注册码格式无效，请检查后重试');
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

  void _snack(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
        duration: const Duration(milliseconds: 1600),
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    final compactHeight = MediaQuery.sizeOf(context).height < 640;
    final buttonLabel = _activated
        ? '激活成功，正在进入…'
        : busy
        ? '正在激活…'
        : '激活并进入';
    return Scaffold(
      key: const ValueKey<String>('license-activation-page'),
      backgroundColor: PtColors.bg,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.82),
            radius: 1.35,
            colors: <Color>[
              Color(0xFF0F2A34),
              Color(0xFF08131D),
              PtColors.bgDeep,
            ],
            stops: <double>[0.0, 0.5, 1.0],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final topPad = compactHeight ? 12.0 : 26.0;
              return SingleChildScrollView(
                key: const ValueKey<String>('license-scroll'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(20, topPad, 20, 20),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(0, constraints.maxHeight - topPad - 20),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          const _BrandRow(),
                          SizedBox(height: compactHeight ? 18 : 30),
                          const _KeyEmblem(),
                          const SizedBox(height: 14),
                          Text(
                            '激活应用',
                            textAlign: TextAlign.center,
                            style: PtText.heroTitle.copyWith(
                              fontSize: 27,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '首次使用需要输入注册码。注册码在本机离线校验，无需登录、无需联网。',
                            textAlign: TextAlign.center,
                            style: PtText.muted.copyWith(
                              fontSize: 13,
                              height: 1.55,
                              color: PtColors.textSoft,
                            ),
                          ),
                          SizedBox(height: compactHeight ? 16 : 24),
                          _buildFormCard(busy: busy, buttonLabel: buttonLabel),
                          const SizedBox(height: 14),
                          const Center(
                            child: Text(
                              '离线注册 · 无需账号 · 无服务器 · 不上传数据',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                height: 1.45,
                                letterSpacing: 0.2,
                                color: PtColors.faint,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildFormCard({required bool busy, required String buttonLabel}) {
    final hasError = _error != null;
    final borderColor = hasError
        ? PtColors.danger.withValues(alpha: 0.72)
        : PtColors.border;
    return Container(
      key: const ValueKey<String>('license-form-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xF2142634), Color(0xF60A151F)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: hasError ? borderColor : PtColors.borderStrong,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.38),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '注册码',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                    color: PtColors.muted,
                  ),
                ),
              ),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  '12 位 · 不区分大小写',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: PtColors.faint,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
              letterSpacing: 1.4,
              color: PtColors.text,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
            decoration: InputDecoration(
              hintText: 'XXX-XXX-XXX-XXX',
              hintStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                height: 1.3,
                letterSpacing: 1.4,
                color: PtColors.faint,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
              filled: true,
              fillColor: const Color(0xFF09141D),
              isDense: false,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 16,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: borderColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: borderColor),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: PtColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: hasError ? PtColors.danger : PtColors.accent,
                  width: 1.4,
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.error_outline_rounded,
                        size: 15,
                        color: PtColors.danger,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _error!,
                        key: const ValueKey<String>('license-error'),
                        style: PtText.error.copyWith(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 2,
            runSpacing: 0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              TextButton.icon(
                key: const ValueKey<String>('license-paste'),
                onPressed: busy ? null : () => unawaited(_pasteFromClipboard()),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 16),
                label: const Text('粘贴'),
              ),
              TextButton.icon(
                key: const ValueKey<String>('license-clear'),
                onPressed: busy || _controller.text.isEmpty
                    ? null
                    : _clearInput,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  foregroundColor: PtColors.textSoft,
                ),
                icon: const Icon(Icons.backspace_outlined, size: 15),
                label: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ActivateButton(
            key: const ValueKey<String>('license-activate'),
            label: buttonLabel,
            busy: busy,
            onPressed: busy ? null : () => unawaited(_activate()),
          ),
          const SizedBox(height: 12),
          const Text(
            '注册码格式：XXX-XXX-XXX-XXX',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              height: 1.4,
              letterSpacing: 0.2,
              color: PtColors.faint,
            ),
          ),
        ],
      ),
    );
  }
}

/// 品牌行：立方体标识 + 应用名（空间不足时等比缩小，不换行溢出）。
class _BrandRow extends StatelessWidget {
  const _BrandRow();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        const BrandMark(size: 36),
        const SizedBox(width: 10),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'MobileScaner · PointTrail',
              maxLines: 1,
              style: PtText.brand.copyWith(fontSize: 18, height: 1.2),
            ),
          ),
        ),
      ],
    );
  }
}

/// 钥匙徽标（强调离线注册码这一核心动作）。
class _KeyEmblem extends StatelessWidget {
  const _KeyEmblem();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 66,
        height: 66,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFF1B4A4C), Color(0xFF102A34)],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFF2F6059)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: PtColors.accent.withValues(alpha: 0.12),
              blurRadius: 28,
              spreadRadius: 2,
            ),
          ],
        ),
        child: const Icon(
          Icons.vpn_key_rounded,
          size: 30,
          color: PtColors.accent,
        ),
      ),
    );
  }
}

/// 主操作按钮：薄荷色填充；忙碌时显示转圈 + 进度文案并禁点。
class _ActivateButton extends StatelessWidget {
  const _ActivateButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final foreground = busy ? PtColors.text : PtColors.accentInk;
    final background = busy ? const Color(0xFF1D5A57) : PtColors.accent;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: enabled ? 1 : 0.82,
          child: Material(
            color: background,
            borderRadius: BorderRadius.circular(15),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: SizedBox(
                height: 52,
                width: double.infinity,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (busy) ...<Widget>[
                        SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: foreground,
                          ),
                        ),
                        const SizedBox(width: 9),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PtText.button.copyWith(
                            color: foreground,
                            fontSize: 15,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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
