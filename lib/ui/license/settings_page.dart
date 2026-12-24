import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../license/license_service.dart';
import '../../license/license_state.dart';
import '../../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/pt_buttons.dart';

/// 「设置」Tab：注册状态 / 关于与存储信息。
///
/// 页面内容（全部本地，无服务器 / 账号 / 登录 / 上传配置）：
///  * 注册状态卡片：已激活 / 未激活 / 已过期，脱敏注册码（前 4…后 4）、
///    激活时间、有效期（Capture 目前为永久授权）；
///  * 「注销注册码」：二次确认后 `await licenseService.deactivate()`，再
///    `await onDeactivated()`（根组件据此切回激活页）；失败时提示且不回调；
///  * 关于：应用名 `MobileScaner · PointTrail`、版本 / Build、存储目录、
///    架构简述（实时建图 / 保存录包 .zz / PCD 库 / 注册码）；
///  * 纯 [ListView]，SafeArea 顶部，360×800 与 1.3× 字体下不溢出。
///
/// 说明：构造参数沿用约定的 `build`（构建号）命名。由于 `StatelessWidget`
/// 自带 `build(BuildContext)` 方法，字段不能与之同名，因此本页继承
/// [StatefulWidget]（对外构造签名与无状态实现完全一致）。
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

  /// 应用版本号，例如 `0.15.0`。
  final String version;

  /// 构建号，例如 `24`。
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
    return ColoredBox(
      key: const ValueKey<String>('settings-page'),
      color: PtColors.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SettingsHeader(),
            Expanded(
              child: ListView(
                key: const ValueKey<String>('settings-list'),
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 30),
                children: <Widget>[
                  const _SectionLabel('注册与授权'),
                  _LicenseCard(
                    licenseService: widget.licenseService,
                    license: widget.license,
                    onDeactivated: widget.onDeactivated,
                  ),
                  const SizedBox(height: 20),
                  const _SectionLabel('关于'),
                  _AboutCard(
                    version: widget.version,
                    buildNumber: widget.build,
                    storageDirectory: directory,
                  ),
                  const SizedBox(height: 12),
                  const _ArchitectureNote(),
                  const SizedBox(height: 18),
                  const Center(
                    child: Text(
                      '离线运行 · 不连接服务器 · 不上传任何数据',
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
          ],
        ),
      ),
    );
  }
}

/// 页头：`设置` + 简短说明。
class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '设置',
            key: const ValueKey<String>('page-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PtText.heroTitle.copyWith(
              fontSize: 25,
              letterSpacing: -0.2,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '关于、存储与注册码',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PtText.muted.copyWith(fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

/// 分组小标题。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(text, style: PtText.section.copyWith(letterSpacing: 0.6)),
    );
  }
}

/// 注册状态卡片：状态、脱敏注册码、激活时间、有效期与注销入口。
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
    final statusText = active ? '已激活' : (expired ? '已过期' : '未激活');
    final statusColor = active
        ? PtColors.accent
        : (expired ? PtColors.warning : PtColors.muted);
    final statusBg = active
        ? PtColors.accentSurface
        : (expired ? PtColors.warningSurface : PtColors.surfaceRaised);
    final statusBorder = active
        ? const Color(0xFF2E6B66)
        : (expired ? PtColors.warningBorder : PtColors.border);
    final statusIcon = active
        ? Icons.verified_user_rounded
        : (expired ? Icons.hourglass_disabled_rounded : Icons.key_off_rounded);
    final statusLine = active
        ? '已通过离线注册码校验 · 永久授权'
        : (expired ? '授权已过期，请重新激活' : '尚未激活，请输入注册码');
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: active
              ? const <Color>[Color(0xFF122B33), Color(0xFF0C1925)]
              : const <Color>[Color(0xFF102130), Color(0xFF0C1925)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: active ? const Color(0xFF27545B) : PtColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: statusBorder),
                ),
                child: Icon(statusIcon, size: 22, color: statusColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      statusText,
                      key: const ValueKey<String>('settings-license-status'),
                      style: PtText.bodyStrong.copyWith(
                        fontSize: 17.5,
                        height: 1.25,
                        color: statusColor,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      statusLine,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                        color: PtColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const _Hairline(),
          const SizedBox(height: 10),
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
            const SizedBox(height: 8),
            const Text(
              '注销会清除本机保存的注册码与激活时间，已保存的录包和点云成果不受影响。',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                height: 1.5,
                color: PtColors.faint,
              ),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 6),
            const Text(
              '激活后可在本页查看脱敏注册码与激活时间；注册码仅保存在本机。',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                height: 1.5,
                color: PtColors.faint,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 「注销注册码」按钮：负责确认对话框、忙碌态、调用 service 与回调。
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
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey<String>('license-deactivate-dialog'),
        scrollable: true,
        title: const Text('注销注册码？'),
        content: Text(
          '注销后需要重新输入注册码才能继续使用。\n\n本机保存的注册码与激活时间会被清除；已保存的录包和点云成果不受影响。',
          style: PtText.body.copyWith(fontSize: 14, height: 1.55),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('license-cancel-deactivate'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('license-confirm-deactivate'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: PtColors.danger),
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
      _snack('注销失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    _snack('已注销注册码，请重新激活');
    try {
      await widget.onDeactivated();
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _snack('刷新激活状态失败，请重启应用');
      }
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  void _snack(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PtSecondaryButton(
      key: const ValueKey<String>('settings-deactivate'),
      label: _busy ? '正在注销…' : '注销注册码',
      icon: Icons.logout_rounded,
      tone: PtButtonTone.danger,
      height: 46,
      onPressed: _busy ? null : () => unawaited(_confirmAndDeactivate()),
    );
  }
}

/// 关于卡片：品牌、应用名、版本 / Build、存储目录。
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: BoxDecoration(
        color: PtColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: PtColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              const BrandMark(size: 38, showGlow: false),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'MobileScaner · PointTrail',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PtText.bodyStrong.copyWith(fontSize: 15.5),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Mid-360 实时采集建图',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                        color: PtColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const _Hairline(),
          const SizedBox(height: 8),
          _InfoRow(
            label: '版本',
            value: versionText,
            valueKey: const ValueKey<String>('settings-version'),
          ),
          _InfoRow(
            label: '存储目录',
            value: storageDirectory.isEmpty
                ? '尚未初始化（完成首次启动后显示）'
                : storageDirectory,
            valueKey: const ValueKey<String>('settings-storage'),
            mono: storageDirectory.isNotEmpty,
          ),
        ],
      ),
    );
  }
}

/// 架构简述：实时建图 / 保存录包 .zz / PCD 库 / 注册码。
class _ArchitectureNote extends StatelessWidget {
  const _ArchitectureNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('settings-architecture-card'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0B1721),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: PtColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.hub_outlined, size: 15, color: PtColors.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '应用架构',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.section.copyWith(letterSpacing: 0.6),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const _ArchBullet(
            icon: Icons.sensors_rounded,
            title: '实时建图',
            description: 'Mid-360 采集 → SLAM 引擎 → PCD 成果；实时预览与地图库共用同一个 PCD 查看器。',
          ),
          const _ArchBullet(
            icon: Icons.inventory_2_outlined,
            title: '保存录包 .zz',
            description: '录包与点云成果一起保存在本机「文件」中，可导入、分享、重命名与删除。',
          ),
          const _ArchBullet(
            icon: Icons.terrain_rounded,
            title: 'PCD 库',
            description: '在「地图」中浏览本地点云成果，查看点数、大小与修改时间，并可进入查看器。',
          ),
          const _ArchBullet(
            icon: Icons.verified_user_outlined,
            title: '注册码',
            description: '离线校验并保存在本机，无需账号、登录或服务器。',
            last: true,
          ),
        ],
      ),
    );
  }
}

/// 架构说明中的单条：图标 + 标题 + 说明（自动换行）。
class _ArchBullet extends StatelessWidget {
  const _ArchBullet({
    required this.icon,
    required this.title,
    required this.description,
    this.last = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: PtColors.accentSurface,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFF21454A)),
            ),
            child: Icon(icon, size: 15, color: PtColors.accent),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: PtText.bodyStrong.copyWith(
                    fontSize: 13.5,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    height: 1.5,
                    color: PtColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 标签 + 值信息行：标签固定宽度，值自动换行（长路径 / 时间不会溢出）。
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
            width: 76,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              softWrap: true,
              style: mono
                  ? PtText.mono.copyWith(fontSize: 12, height: 1.45)
                  : PtText.body.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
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
    return Container(height: 1, color: PtColors.border);
  }
}
