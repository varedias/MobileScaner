import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../license/license_service.dart';
import '../../license/license_state.dart';
import '../files/capture_style.dart';
import '../files/page_header.dart';

/// 「设置」Tab：Capture 浅色简洁页（仅标签 / 数值 / 按钮，无说明段落）。
///
///  * 页头：`设置`；
///  * 卡片 `注册码`：状态（已激活 / 未激活 / 已过期）、脱敏注册码（前 4…后 4）、
///    激活时间、有效期（永久有效）；已激活时提供「注销注册码」：二次确认 →
///    `await licenseService.deactivate()` → `await onDeactivated()`；
///  * 卡片 `关于`：应用名、版本 / Build、存储目录（长路径换行）；
///  * 横屏宽屏两卡并排（≥ 720），窄屏纵向；内容整体可滚动，800×360 与
///    1.3× 字体不溢出。无服务器 / 账号 / 登录 / 上传配置，无架构说明文案。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.licenseService,
    required this.license,
    required this.onDeactivated,
    required this.version,
    required this.build,
    this.storageDirectory,
  });

  /// 注册码服务（注销时调用 [LicenseService.deactivate]）。
  final LicenseService licenseService;

  /// 当前授权状态（由根组件从 `LicenseService.getLicenseState()` 读取）。
  final LicenseState license;

  /// 注销完成后的回调（根组件据此回到注册码激活页）。
  final Future<void> Function() onDeactivated;

  /// 应用版本号，例如 `0.16.0`。
  final String version;

  /// 构建号，例如 `25`。
  ///
  /// 说明：构造参数沿用约定的 `build` 命名；`StatefulWidget` 本身没有
  /// `build` 方法，因此字段可与之同名（`StatelessWidget` 会冲突）。
  final int build;

  /// 本地文件库目录（`task.outputDirectory`）；尚未初始化时为 `null`。
  final String? storageDirectory;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final directory = widget.storageDirectory?.trim() ?? '';
    final licenseCard = _LicenseCard(
      licenseService: widget.licenseService,
      license: widget.license,
      onDeactivated: widget.onDeactivated,
    );
    final aboutCard = _AboutCard(
      version: widget.version,
      buildNumber: widget.build,
      storageDirectory: directory,
    );
    return ColoredBox(
      key: const ValueKey<String>('settings-page'),
      color: CaptureColors.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const PageHeader(title: '设置'),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  return SingleChildScrollView(
                    key: const ValueKey<String>('settings-list'),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(child: licenseCard),
                              const SizedBox(width: 14),
                              Expanded(child: aboutCard),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              licenseCard,
                              const SizedBox(height: 12),
                              aboutCard,
                            ],
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 状态徽标配色。
class _StatusStyle {
  const _StatusStyle(this.text, this.icon, this.fg, this.bg);

  final String text;
  final IconData icon;
  final Color fg;
  final Color bg;
}

const _StatusStyle _activeStyle = _StatusStyle(
  '已激活',
  Icons.check_circle_rounded,
  Color(0xFF15803D),
  Color(0xFFE7F6EC),
);
const _StatusStyle _inactiveStyle = _StatusStyle(
  '未激活',
  Icons.key_off_rounded,
  CaptureColors.muted,
  Color(0xFFF1F5F9),
);
const _StatusStyle _expiredStyle = _StatusStyle(
  '已过期',
  Icons.error_outline_rounded,
  CaptureColors.warning,
  CaptureColors.warningSurface,
);

/// 注册码卡片。
class _LicenseCard extends StatelessWidget {
  const _LicenseCard({
    required this.licenseService,
    required this.license,
    required this.onDeactivated,
  });

  final LicenseService licenseService;
  final LicenseState license;
  final Future<void> Function() onDeactivated;

  @override
  Widget build(BuildContext context) {
    final expired = license.isActivated && license.isExpired;
    final active = license.isActivated && !license.isExpired;
    final style = active
        ? _activeStyle
        : expired
        ? _expiredStyle
        : _inactiveStyle;
    final activatedAt = license.activatedAt;
    final expiresAt = license.expiresAt;
    final maskedKey = license.isActivated
        ? maskLicenseCode(license.licenseKey)
        : '—';
    final expiryText = !license.isActivated
        ? '—'
        : (expiresAt == null ? '永久有效' : formatLocalDate(expiresAt));

    return Container(
      key: const ValueKey<String>('settings-license-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: captureCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              const Expanded(
                child: Text(
                  '注册码',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: CaptureColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: style.bg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(style.icon, size: 15, color: style.fg),
                    const SizedBox(width: 4),
                    Text(
                      style.text,
                      key: const ValueKey<String>('settings-license-status'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: style.fg,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const _Hairline(),
          const SizedBox(height: 4),
          _InfoRow(
            label: '注册码',
            value: maskedKey,
            valueKey: const ValueKey<String>('settings-license-key'),
            mono: true,
          ),
          _InfoRow(
            label: '激活时间',
            value: activatedAt == null ? '—' : formatLocalDateTime(activatedAt),
            valueKey: const ValueKey<String>('settings-license-activated-at'),
          ),
          _InfoRow(
            label: '有效期',
            value: expiryText,
            valueKey: const ValueKey<String>('settings-license-expiry'),
          ),
          if (license.isActivated) ...<Widget>[
            const SizedBox(height: 10),
            _DeactivateButton(
              licenseService: licenseService,
              onDeactivated: onDeactivated,
            ),
          ],
        ],
      ),
    );
  }
}

/// 「注销注册码」按钮：确认对话框、忙碌态、调用 service 与回调。
class _DeactivateButton extends StatefulWidget {
  const _DeactivateButton({
    required this.licenseService,
    required this.onDeactivated,
  });

  final LicenseService licenseService;
  final Future<void> Function() onDeactivated;

  @override
  State<_DeactivateButton> createState() => _DeactivateButtonState();
}

class _DeactivateButtonState extends State<_DeactivateButton> {
  bool _busy = false;

  Future<void> _confirmAndDeactivate() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x42000000),
      builder: (dialogContext) => captureDialog(
        key: const ValueKey<String>('license-deactivate-dialog'),
        title: '注销注册码？',
        content: const Text(
          '注销后需重新输入注册码。',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            height: 1.55,
            color: CaptureColors.textSoft,
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('license-cancel-deactivate'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: captureDialogButtonStyle(color: CaptureColors.muted),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('license-confirm-deactivate'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: captureDialogButtonStyle(color: CaptureColors.danger),
            child: const Text('确认注销'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.licenseService.deactivate();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showCaptureSnack(context, '注销失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    showCaptureSnack(context, '已注销注册码，请重新激活');
    try {
      await widget.onDeactivated();
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        showCaptureSnack(context, '状态刷新失败');
      }
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return CapturePillButton(
      key: const ValueKey<String>('settings-deactivate'),
      label: _busy ? '正在注销…' : '注销注册码',
      icon: Icons.logout_rounded,
      tone: CaptureButtonTone.danger,
      expand: true,
      height: 42,
      busy: _busy,
      onPressed: _busy ? null : () => unawaited(_confirmAndDeactivate()),
    );
  }
}

/// 关于卡片：应用名、版本 / Build、存储目录（仅事实值）。
class _AboutCard extends StatelessWidget {
  const _AboutCard({
    required this.version,
    required this.buildNumber,
    required this.storageDirectory,
  });

  final String version;

  /// 构建号（不能命名为 `build`，否则与 [StatelessWidget.build] 冲突）。
  final int buildNumber;
  final String storageDirectory;

  @override
  Widget build(BuildContext context) {
    final versionText =
        '${version.trim().isEmpty ? '—' : version.trim()}（Build $buildNumber）';
    return Container(
      key: const ValueKey<String>('settings-about-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: captureCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Text(
            '关于',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: CaptureColors.text,
            ),
          ),
          const SizedBox(height: 10),
          const _Hairline(),
          const SizedBox(height: 4),
          const _InfoRow(
            label: '应用',
            value: 'MobileScaner · PointTrail',
            valueKey: ValueKey<String>('settings-app-name'),
          ),
          _InfoRow(
            label: '版本',
            value: versionText,
            valueKey: const ValueKey<String>('settings-version'),
          ),
          _InfoRow(
            label: '存储目录',
            value: storageDirectory.isEmpty ? '尚未初始化' : storageDirectory,
            valueKey: const ValueKey<String>('settings-storage'),
            mono: storageDirectory.isNotEmpty,
          ),
        ],
      ),
    );
  }
}

/// 标签 + 值信息行：标签固定宽度，值自动换行（长路径 / 时间不溢出）。
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.valueKey,
    this.mono = false,
  });

  final String label;
  final String value;
  final Key valueKey;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: CaptureColors.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              softWrap: true,
              style: mono
                  ? const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                      color: CaptureColors.textSoft,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    )
                  : const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                      color: CaptureColors.text,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 细分割线。
class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) {
    return Container(height: 1, color: CaptureColors.border);
  }
}
