import 'package:flutter/material.dart';

/// Capture 风格的浅色视觉常量（v0.16 设计基线）。
///
/// 文件 / 地图 / 注册码 / 设置页统一使用这里的 Capture 调色板与本地小控件，
/// 不依赖正在被并行改造成浅色主题的共享 `PtColors` / `Pt*` 组件，避免相互
/// 阻塞；共享的查看器、图例、设置面板仍由 ui-dev 统一提供。
abstract final class CaptureColors {
  /// Capture 主色（顶栏图标、标题强调、主操作、地图列表图标）。
  static const Color primary = Color(0xFF005B8F);
  static const Color primaryPressed = Color(0xFF004A75);
  static const Color primarySoft = Color(0xFFE8F1FA);
  static const Color activeFill = Color(0xFFDCEBFB);

  /// Capture 次级色。
  static const Color secondary = Color(0xFF00A3A3);

  /// 绿色主按钮（Capture 首页主操作）。
  static const Color green = Color(0xFF16A34A);

  /// 页面底色（Capture 列表为纯白；设置页用极浅灰蓝）。
  static const Color surface = Color(0xFFFFFFFF);
  static const Color bg = Color(0xFFF5F7FA);
  static const Color activationBg = Color(0xFFEAF1F6);

  static const Color border = Color(0xFFE5E7EB);
  static const Color borderStrong = Color(0xFFCBD5E1);

  static const Color text = Color(0xFF1F2937);
  static const Color textSoft = Color(0xFF374151);
  static const Color muted = Color(0xFF6B7280);
  static const Color faint = Color(0xFF9CA3AF);

  static const Color danger = Color(0xFFDC2626);
  static const Color dangerSurface = Color(0xFFFEF2F2);
  static const Color dangerBorder = Color(0xFFFECACA);
  static const Color warning = Color(0xFFB45309);
  static const Color warningSurface = Color(0xFFFFFBEB);
  static const Color warningBorder = Color(0xFFFDE68A);

  /// 轻提示（SnackBar）底色。
  static const Color toast = Color(0xFF1F2937);
}

/// Capture 风格圆角。
abstract final class CaptureRadii {
  static const double card = 14;
  static const double tile = 12;
  static const double button = 12;
  static const double field = 12;
  static const double chip = 20;
}

/// 白色 Capture 卡片装饰：圆角 14、1px 浅灰边框、极轻投影。
BoxDecoration captureCardDecoration({
  Color? color,
  double radius = CaptureRadii.card,
}) {
  return BoxDecoration(
    color: color ?? CaptureColors.surface,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: CaptureColors.border),
    boxShadow: const <BoxShadow>[
      BoxShadow(color: Color(0x0D000000), blurRadius: 10, offset: Offset(0, 2)),
    ],
  );
}

/// 浅色 AlertDialog 的统一外观（显式指定颜色，不依赖共享主题切换进度）。
AlertDialog captureDialog({
  Key? key,
  required String title,
  required Widget content,
  required List<Widget> actions,
}) {
  return AlertDialog(
    key: key,
    backgroundColor: CaptureColors.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: CaptureColors.border),
    ),
    title: Text(title),
    content: content,
    titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 4),
    contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 4),
    actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
    titleTextStyle: const TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w700,
      height: 1.3,
      color: CaptureColors.text,
    ),
    contentTextStyle: const TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 1.55,
      color: CaptureColors.textSoft,
    ),
    actions: actions,
  );
}

/// 浅色对话框的文本按钮样式（默认主色；危险操作用 [danger]）。
ButtonStyle captureDialogButtonStyle({Color color = CaptureColors.primary}) {
  return TextButton.styleFrom(
    foregroundColor: color,
    textStyle: const TextStyle(
      fontSize: 14.5,
      fontWeight: FontWeight.w600,
      height: 1.2,
    ),
    minimumSize: const Size(64, 40),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  );
}

/// 弹出一个简短的浅色 Toast（SnackBar）；长文案最多两行省略。
void showCaptureSnack(
  BuildContext context,
  String text, {
  Duration duration = const Duration(seconds: 3),
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        trimmed,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          height: 1.35,
          color: Colors.white,
        ),
      ),
      duration: duration,
      behavior: SnackBarBehavior.floating,
      backgroundColor: CaptureColors.toast,
      elevation: 2,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// Capture 顶栏 / 卡片用的简洁图标按钮（44×44 触控区，白底浅色风格）。
class CaptureIconButton extends StatelessWidget {
  const CaptureIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.color = CaptureColors.text,
    this.size = 44,
    this.iconSize = 23,
    this.background,
    this.borderColor,
    this.busy = false,
    this.semanticLabel,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;
  final double size;
  final double iconSize;
  final Color? background;
  final Color? borderColor;

  /// 忙碌态：显示小转圈并禁用点击（用于导入 / 分享等异步动作）。
  final bool busy;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final fg = enabled || busy ? color : color.withValues(alpha: 0.32);
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: Material(
            color: background ?? Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: borderColor ?? Colors.transparent),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onPressed : null,
              child: SizedBox(
                width: size,
                height: size,
                child: Center(
                  child: busy
                      ? SizedBox(
                          width: 19,
                          height: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: color,
                          ),
                        )
                      : Icon(icon, size: iconSize, color: fg),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Capture 按钮配色。
enum CaptureButtonTone {
  /// 蓝底白字（主操作 / 查看器浮动「显示」胶囊）。
  primary,

  /// 白底蓝字（次要操作 / 查看器浮动「适配」胶囊）。
  surface,

  /// 绿底白字（Capture 首页式主操作）。
  green,

  /// 白底红字（危险操作，如确认删除）。
  danger,
}

/// Capture 风格圆角按钮（支持图标 + 文案、填充 / 描边、加载态）。
class CapturePillButton extends StatelessWidget {
  const CapturePillButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.tone = CaptureButtonTone.primary,
    this.expand = false,
    this.height = 44,
    this.busy = false,
    this.radius = CaptureRadii.button,
    this.fontSize = 14.5,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final CaptureButtonTone tone;
  final bool expand;
  final double height;
  final bool busy;
  final double radius;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg, Color border) = switch (tone) {
      CaptureButtonTone.primary => (
        Colors.white,
        CaptureColors.primary,
        CaptureColors.primary,
      ),
      CaptureButtonTone.surface => (
        CaptureColors.primary,
        CaptureColors.surface,
        CaptureColors.borderStrong,
      ),
      CaptureButtonTone.green => (
        Colors.white,
        CaptureColors.green,
        CaptureColors.green,
      ),
      CaptureButtonTone.danger => (
        CaptureColors.danger,
        CaptureColors.surface,
        CaptureColors.dangerBorder,
      ),
    };
    final enabled = onPressed != null && !busy;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (busy) ...<Widget>[
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            ),
            const SizedBox(width: 8),
          ] else if (icon != null) ...<Widget>[
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                height: 1.2,
                letterSpacing: 0.1,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: enabled || busy ? 1 : 0.45,
          child: Material(
            color: bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
              side: BorderSide(color: border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onPressed : null,
              child: SizedBox(
                height: height,
                width: expand ? double.infinity : null,
                child: expand
                    ? Center(child: content)
                    : Align(
                        alignment: Alignment.center,
                        widthFactor: 1.0,
                        child: content,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 文本按钮（浅色风格，主色文字；用于「粘贴」「清空」「取消」等轻量动作）。
class CaptureTextButton extends StatelessWidget {
  const CaptureTextButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.color = CaptureColors.primary,
    this.fontSize = 13.5,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = enabled ? color : color.withValues(alpha: 0.35);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: fg,
            minimumSize: const Size(44, 38),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            textStyle: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Capture 地图 / 文件列表左侧的「点阵」图标（5×5 圆点，中心略大）。
class CaptureDotsIcon extends StatelessWidget {
  const CaptureDotsIcon({
    super.key,
    this.size = 26,
    this.color = CaptureColors.text,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _DotsPainter(color)),
    );
  }
}

class _DotsPainter extends CustomPainter {
  const _DotsPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final step = size.width / 6;
    final center = size.width / 2;
    for (var row = 0; row < 5; row++) {
      for (var col = 0; col < 5; col++) {
        final dx = col - 2;
        final dy = row - 2;
        final ring = (dx.abs() > dy.abs() ? dx.abs() : dy.abs());
        final radius = switch (ring) {
          0 => step * 0.34,
          1 => step * 0.22,
          _ => step * 0.16,
        };
        canvas.drawCircle(
          Offset(center + dx * step, center + dy * step),
          radius,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotsPainter oldDelegate) =>
      oldDelegate.color != color;
}
