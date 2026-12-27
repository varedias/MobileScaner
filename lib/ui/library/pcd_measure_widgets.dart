// Measurement selection & length UI (v0.30): crosshair magnet overlay,
// floating measurement window content and the touch free-fly button pad.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../measure/measure_geometry.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../files/capture_style.dart';

const Color kMeasureAccent = Color(0xFF22D3EE);
const Color kMeasureDraft = Color(0xFFFB923C);

/// `IgnorePointer` canvas overlay: crosshair, magnet candidate ring, magnifier,
/// picked endpoints and completed length lines/labels. Projects source coords
/// with the shared controller projection; never changes LOD/submission/live.
class PcdMeasureOverlay extends StatelessWidget {
  const PcdMeasureOverlay({
    super.key,
    required this.controller,
    required this.draft,
    required this.records,
    required this.candidates,
    required this.candidateIndex,
    required this.flyMode,
  });

  final PointCloudViewerController controller;
  final List<vm.Vector3> draft;
  final List<LengthRecord> records;
  final List<ViewerPickCandidate> candidates;
  final int candidateIndex;
  final bool flyMode;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[
          controller,
          controller.camera,
          controller.sceneRepaint,
        ]),
        builder: (context, _) => CustomPaint(
          key: const ValueKey<String>('pcd-measure-overlay'),
          painter: _MeasureOverlayPainter(
            controller: controller,
            draft: draft,
            records: records,
            candidates: candidates,
            candidateIndex: candidateIndex,
            flyMode: flyMode,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _MeasureOverlayPainter extends CustomPainter {
  _MeasureOverlayPainter({
    required this.controller,
    required this.draft,
    required this.records,
    required this.candidates,
    required this.candidateIndex,
    required this.flyMode,
  });

  final PointCloudViewerController controller;
  final List<vm.Vector3> draft;
  final List<LengthRecord> records;
  final List<ViewerPickCandidate> candidates;
  final int candidateIndex;
  final bool flyMode;

  static const Color _cyan = kMeasureAccent;
  static const Color _draftColor = kMeasureDraft;

  Offset? _project(vm.Vector3 source) =>
      controller.projectSourceToScreen(source);

  void _label(Canvas canvas, Offset anchor, String text, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.2,
          fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 260);
    final padX = 6.0;
    final padY = 3.0;
    final size = controller.viewerSize;
    final left = (anchor.dx - tp.width / 2 - padX)
        .clamp(2.0, math.max(2.0, size.width - tp.width - padX * 2 - 2))
        .toDouble();
    final top = (anchor.dy - tp.height / 2 - padY)
        .clamp(2.0, math.max(2.0, size.height - tp.height - padY * 2 - 2))
        .toDouble();
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, tp.width + padX * 2, tp.height + padY * 2),
      const Radius.circular(6),
    );
    canvas.drawRRect(rect, Paint()..color = const Color(0xE60B1220));
    canvas.drawRRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color.withValues(alpha: 0.7),
    );
    tp.paint(canvas, Offset(left + padX, top + padY));
  }

  void _marker(
    Canvas canvas,
    Offset p,
    Color color, {
    String? text,
    double radius = 5.5,
  }) {
    canvas.drawCircle(
      p,
      radius + 2.5,
      Paint()..color = const Color(0xCC0B1220),
    );
    canvas.drawCircle(p, radius, Paint()..color = color);
    canvas.drawCircle(
      p,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.9),
    );
    if (text != null) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pos = Offset(p.dx + 8, p.dy - tp.height - 4);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(pos.dx - 3, pos.dy - 2, tp.width + 6, tp.height + 4),
          const Radius.circular(4),
        ),
        Paint()..color = color.withValues(alpha: 0.95),
      );
      tp.paint(canvas, pos);
    }
  }

  ViewerPickCandidate? _activeCandidate() {
    if (candidates.isEmpty) return null;
    return candidates[candidateIndex.clamp(0, candidates.length - 1)];
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);

    for (final record in records) {
      final a = _project(record.result.a);
      final b = _project(record.result.b);
      if (a == null || b == null) continue;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = _cyan
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      _marker(canvas, a, _cyan, radius: 4.5);
      _marker(canvas, b, _cyan, radius: 4.5);
      _label(
        canvas,
        Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2),
        '${record.name} · ${record.result.label}',
        _cyan,
      );
    }

    final cand = _activeCandidate();
    // Project the candidate's REAL source point on every paint: during camera
    // movement the magnet ring follows the point (it can never appear glued to
    // a stale screen position while a new candidate query is pending).
    final cp = cand == null
        ? null
        : (_project(cand.sourcePosition) ?? cand.screenPosition);
    if (draft.isNotEmpty) {
      final first = _project(draft.first);
      if (first != null) {
        _marker(canvas, first, _draftColor, text: '1');
        if (cand != null && cp != null) {
          final preview = measurePointPair(
            draft.first,
            cand.sourcePosition,
            up: controller.upSource,
          );
          canvas.drawLine(
            first,
            cp,
            Paint()
              ..color = _cyan.withValues(alpha: 0.8)
              ..strokeWidth = 1.6
              ..strokeCap = StrokeCap.round,
          );
          _label(
            canvas,
            Offset((first.dx + cp.dx) / 2, (first.dy + cp.dy) / 2 - 18),
            preview.label,
            _draftColor,
          );
        }
      }
    }

    if (cand != null && cp != null) {
      if ((cp - center).distance > 2.2) {
        canvas.drawLine(
          center,
          cp,
          Paint()
            ..color = _cyan.withValues(alpha: 0.9)
            ..strokeWidth = 1.2,
        );
      }
      canvas.drawCircle(
        cp,
        9.5,
        Paint()..color = _cyan.withValues(alpha: 0.18),
      );
      canvas.drawCircle(
        cp,
        9.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = _cyan.withValues(alpha: 0.55),
      );
      canvas.drawCircle(
        cp,
        5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _cyan,
      );
    }

    final crossColor = cand != null
        ? _cyan
        : (flyMode ? Colors.white : const Color(0xFFCBD5E1));
    void cross(Paint paint) {
      const gap = 5.0;
      const arm = 13.0;
      canvas.drawLine(
        Offset(center.dx, center.dy - gap),
        Offset(center.dx, center.dy - gap - arm),
        paint,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy + gap),
        Offset(center.dx, center.dy + gap + arm),
        paint,
      );
      canvas.drawLine(
        Offset(center.dx - gap, center.dy),
        Offset(center.dx - gap - arm, center.dy),
        paint,
      );
      canvas.drawLine(
        Offset(center.dx + gap, center.dy),
        Offset(center.dx + gap + arm, center.dy),
        paint,
      );
    }

    cross(
      Paint()
        ..color = Colors.black.withValues(alpha: 0.72)
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      center,
      1.9,
      Paint()..color = Colors.black.withValues(alpha: 0.72),
    );
    cross(
      Paint()
        ..color = crossColor
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(center, 1.4, Paint()..color = crossColor);

    // 雷达/放大镜：固定在画布左上角（用户 2026-12-27：选点雷达图放左上角）。
    // 显示准星附近真实候选点，3.2× 放大；不再贴着准星左侧。
    const r = 38.0;
    const lc = Offset(r + 10, r + 10);
    if (lc.dx - r >= 0 && lc.dx + r <= size.width && lc.dy - r >= 0) {
      canvas.drawCircle(lc, r + 2, Paint()..color = const Color(0xCC0B1220));
      canvas.drawCircle(
        lc,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFF0B1220),
      );
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: lc, radius: r)));
      canvas.drawCircle(lc, r, Paint()..color = const Color(0xFF0B1220));
      final grid = Paint()
        ..color = Colors.white.withValues(alpha: 0.10)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(lc.dx - r, lc.dy), Offset(lc.dx + r, lc.dy), grid);
      canvas.drawLine(Offset(lc.dx, lc.dy - r), Offset(lc.dx, lc.dy + r), grid);
      for (final c in candidates) {
        final cScreen = _project(c.sourcePosition) ?? c.screenPosition;
        var p = lc + (cScreen - center) * 3.2;
        final off = p - lc;
        if (off.distance > r - 5) {
          p = lc + off * ((r - 5) / off.distance);
        }
        final isActive = identical(c, cand);
        canvas.drawCircle(
          p,
          isActive ? 5 : 3.2,
          Paint()
            ..color = isActive ? _cyan : Colors.white.withValues(alpha: 0.72),
        );
        if (isActive) {
          canvas.drawCircle(
            p,
            7.5,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..color = _cyan,
          );
        }
      }
      final mini = Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = 1.2;
      canvas.drawLine(Offset(lc.dx - 6, lc.dy), Offset(lc.dx - 2, lc.dy), mini);
      canvas.drawLine(Offset(lc.dx + 2, lc.dy), Offset(lc.dx + 6, lc.dy), mini);
      canvas.drawLine(Offset(lc.dx, lc.dy - 6), Offset(lc.dx, lc.dy - 2), mini);
      canvas.drawLine(Offset(lc.dx, lc.dy + 2), Offset(lc.dx, lc.dy + 6), mini);
      canvas.restore();
      canvas.drawCircle(
        lc,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = cand != null
              ? _cyan.withValues(alpha: 0.9)
              : Colors.white.withValues(alpha: 0.35),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MeasureOverlayPainter oldDelegate) => true;
}

/// v0.32 compact content of the floating 「测量」 window (window itself is a
/// small floating card toggled from the top-right pill; hidden by default).
/// Core only: current length tool, snap, camera mode, latest detail, undo/clear/
/// exit and records. No explanatory paragraphs, no disabled placeholder tools.
class PcdMeasurePanel extends StatelessWidget {
  const PcdMeasurePanel({
    super.key,
    required this.flyMode,
    required this.draft,
    required this.records,
    required this.snapRadius,
    required this.onCameraMode,
    required this.onUndo,
    required this.onClear,
    required this.onSnapCycle,
    required this.onDeleteRecord,
    required this.onExit,
  });

  final bool flyMode;
  final List<vm.Vector3> draft;
  final List<LengthRecord> records;
  final int snapRadius;
  final ValueChanged<bool> onCameraMode;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onSnapCycle;
  final ValueChanged<int> onDeleteRecord;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final latest = records.isEmpty ? null : records.last;
    final canUndo = draft.isNotEmpty || records.isNotEmpty;
    return SingleChildScrollView(
      key: const ValueKey<String>('pcd-measure-panel'),
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                key: const ValueKey<String>('measure-tool-length'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: PtColors.accentSurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.straighten_rounded,
                      size: 15,
                      color: PtColors.accent,
                    ),
                    SizedBox(width: 4),
                    Text(
                      '长度',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: PtColors.accent,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              TextButton(
                key: const ValueKey<String>('measure-snap'),
                onPressed: onSnapCycle,
                style: TextButton.styleFrom(
                  foregroundColor: PtColors.textSoft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  '吸附 ${snapRadius}px',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: _ModeButton(
                  key: const ValueKey<String>('measure-camera-orbit'),
                  label: '环绕',
                  icon: Icons.threed_rotation_rounded,
                  selected: !flyMode,
                  onTap: () => onCameraMode(false),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _ModeButton(
                  key: const ValueKey<String>('measure-camera-fly'),
                  label: '漫游',
                  icon: Icons.flight_takeoff_rounded,
                  selected: flyMode,
                  onTap: () => onCameraMode(true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (latest != null) ...<Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  latest.name,
                  key: const ValueKey<String>('measure-result-name'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: PtColors.muted,
                  ),
                ),
                const Spacer(),
                Text(
                  latest.result.label,
                  key: const ValueKey<String>('measure-result-value'),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                    color: PtColors.accent,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              latest.result.detailLabel,
              key: const ValueKey<String>('measure-result-detail'),
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.3,
                color: PtColors.textSoft,
              ),
            ),
          ] else
            Text(
              draft.isEmpty ? '未选点' : '已选第 1 点',
              key: const ValueKey<String>('measure-empty'),
              style: const TextStyle(fontSize: 11.5, color: PtColors.muted),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              CapturePillButton(
                key: const ValueKey<String>('measure-undo'),
                label: '撤销',
                icon: Icons.undo_rounded,
                tone: CaptureButtonTone.surface,
                height: 32,
                fontSize: 11.5,
                radius: 10,
                onPressed: canUndo ? onUndo : null,
              ),
              CapturePillButton(
                key: const ValueKey<String>('measure-clear'),
                label: '清空',
                icon: Icons.delete_sweep_rounded,
                tone: CaptureButtonTone.surface,
                height: 32,
                fontSize: 11.5,
                radius: 10,
                onPressed: canUndo ? onClear : null,
              ),
              CapturePillButton(
                key: const ValueKey<String>('measure-exit'),
                label: '退出',
                icon: Icons.close_rounded,
                tone: CaptureButtonTone.surface,
                height: 32,
                fontSize: 11.5,
                radius: 10,
                onPressed: onExit,
              ),
            ],
          ),
          if (records.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            for (final r in records.reversed.take(20))
              _RecordRow(record: r, onDelete: () => onDeleteRecord(r.id)),
          ],
        ],
      ),
    );
  }
}

/// v0.32 top-center floating status pill (always visible while measuring):
/// step + candidate, plus a short one-line hint only when needed.
class PcdMeasureStatusPill extends StatelessWidget {
  const PcdMeasureStatusPill({
    super.key,
    required this.stepText,
    required this.candidateText,
    required this.hasCandidate,
    this.hint,
  });

  final String stepText;
  final String candidateText;
  final bool hasCandidate;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xC70B1220),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                stepText,
                key: const ValueKey<String>('measure-step'),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: kMeasureAccent,
                ),
              ),
              Container(
                width: 1,
                height: 11,
                margin: const EdgeInsets.symmetric(horizontal: 7),
                color: Colors.white.withValues(alpha: 0.22),
              ),
              Flexible(
                child: Text(
                  candidateText,
                  key: const ValueKey<String>('measure-candidate'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: hasCandidate ? Colors.white : Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (hint != null) ...<Widget>[
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xCC0B1220),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              hint!,
              key: const ValueKey<String>('measure-hint'),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFFFFD166),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// v0.32 top-right floating pill: opens the compact measurement window; shows
/// the latest result inline (`长度 1 · 5.000 m`) so the window can stay hidden.
class PcdMeasureWindowToggle extends StatelessWidget {
  const PcdMeasureWindowToggle({
    super.key,
    required this.resultName,
    required this.resultValue,
    required this.onTap,
  });

  final String? resultName;
  final String? resultValue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '打开测量窗口',
      child: Material(
        color: const Color(0xF2FFFFFF),
        borderRadius: BorderRadius.circular(18),
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        child: InkWell(
          key: const ValueKey<String>('measure-window-toggle'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.straighten_rounded,
                  size: 16,
                  color: CaptureColors.primary,
                ),
                const SizedBox(width: 5),
                if (resultValue == null)
                  const Text(
                    '测量',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: CaptureColors.primary,
                    ),
                  )
                else ...<Widget>[
                  Text(
                    resultName ?? '长度',
                    key: const ValueKey<String>('measure-result-name'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: CaptureColors.muted,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    resultValue!,
                    key: const ValueKey<String>('measure-result-value'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: CaptureColors.primary,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// v0.32 separate floating 「选点」 FAB (bottom-right, always visible while
/// measuring). Big 68×68 hit target, cyan icon/label on primary blue.
class PcdMeasureConfirmFab extends StatelessWidget {
  const PcdMeasureConfirmFab({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '选点',
      child: Material(
        color: CaptureColors.primary,
        shape: const CircleBorder(),
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        child: InkWell(
          key: const ValueKey<String>('measure-confirm'),
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: const SizedBox(
            width: 68,
            height: 68,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(Icons.gps_fixed_rounded, size: 24, color: Colors.white),
                SizedBox(height: 2),
                Text(
                  '选点',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// v0.32 small floating 「换一个」 button (left of 选点) shown only when the
/// crosshair has more than one candidate.
class PcdMeasureCycleButton extends StatelessWidget {
  const PcdMeasureCycleButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '换一个候选点',
      child: Material(
        color: const Color(0xF2FFFFFF),
        shape: const CircleBorder(),
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        child: InkWell(
          key: const ValueKey<String>('measure-cycle'),
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: const SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              Icons.swap_horiz_rounded,
              size: 21,
              color: CaptureColors.primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? PtColors.accentSurface : PtColors.surface,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? const Color(0xFFBBD9F5) : PtColors.border,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? PtColors.accent : PtColors.muted,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? PtColors.accent : PtColors.textSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record, required this.onDelete});

  final LengthRecord record;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey<String>('measure-record-${record.id}'),
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
      decoration: BoxDecoration(
        color: PtColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: PtColors.border),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: kMeasureAccent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${record.name} · ${record.result.label}',
              key: ValueKey<String>('measure-record-value-${record.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: PtColors.text,
              ),
            ),
          ),
          IconButton(
            key: ValueKey<String>('measure-record-delete-${record.id}'),
            onPressed: onDelete,
            tooltip: '删除测量',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: PtColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Free-fly movement intents from the touch pad.
enum PcdFlyDirection { forward, back, left, right, up, down }

/// v0.32 touch pad over the canvas while 「漫游飞行」 is active: D-pad
/// (前/后/左/右) + 升/降 + 精调 + 速度档位; positioned left of the top-left
/// radar. Hold to keep moving; a single tap is a small nudge. The reset pill is
/// placed by the page above the 选点 FAB.
class PcdMeasureFlyControls extends StatelessWidget {
  const PcdMeasureFlyControls({
    super.key,
    required this.fine,
    required this.onHoldStart,
    required this.onHoldEnd,
    required this.onToggleFine,
    required this.onSpeedTap,
    required this.speedLabel,
  });

  final bool fine;
  final ValueChanged<PcdFlyDirection> onHoldStart;
  final VoidCallback onHoldEnd;
  final VoidCallback onToggleFine;
  final VoidCallback onSpeedTap;
  final String speedLabel;

  Widget _move(
    String key,
    PcdFlyDirection dir,
    IconData icon,
    String semantic, {
    double size = 44,
  }) {
    return _FlyHoldButton(
      key: ValueKey<String>(key),
      icon: icon,
      semanticLabel: semantic,
      size: size,
      onDown: () => onHoldStart(dir),
      onUp: onHoldEnd,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned(
          left: 100,
          bottom: 8,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: const Color(0xB30B1220),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                SizedBox(
                  width: 120,
                  height: 128,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      _move(
                        'measure-fly-forward',
                        PcdFlyDirection.forward,
                        Icons.keyboard_arrow_up_rounded,
                        '前进',
                        size: 40,
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          _move(
                            'measure-fly-left',
                            PcdFlyDirection.left,
                            Icons.keyboard_arrow_left_rounded,
                            '左移',
                            size: 40,
                          ),
                          _move(
                            'measure-fly-right',
                            PcdFlyDirection.right,
                            Icons.keyboard_arrow_right_rounded,
                            '右移',
                            size: 40,
                          ),
                        ],
                      ),
                      _move(
                        'measure-fly-back',
                        PcdFlyDirection.back,
                        Icons.keyboard_arrow_down_rounded,
                        '后退',
                        size: 40,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _move(
                      'measure-fly-up',
                      PcdFlyDirection.up,
                      Icons.arrow_upward_rounded,
                      '上升',
                      size: 40,
                    ),
                    const SizedBox(height: 4),
                    _move(
                      'measure-fly-down',
                      PcdFlyDirection.down,
                      Icons.arrow_downward_rounded,
                      '下降',
                      size: 40,
                    ),
                    const SizedBox(height: 4),
                    _FlyFineButton(
                      key: const ValueKey<String>('measure-fly-fine'),
                      fine: fine,
                      onTap: onToggleFine,
                    ),
                    const SizedBox(height: 4),
                    _FlySpeedButton(
                      key: const ValueKey<String>('measure-fly-speed'),
                      label: speedLabel,
                      onTap: onSpeedTap,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FlySpeedButton extends StatelessWidget {
  const _FlySpeedButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '飞行速度 $label，点按切换',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 52,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Text(
                '速度',
                style: TextStyle(
                  fontSize: 8.5,
                  height: 1.0,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
              Text(
                label,
                key: const ValueKey<String>('measure-fly-speed-value'),
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlyHoldButton extends StatelessWidget {
  const _FlyHoldButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.size,
    required this.onDown,
    required this.onUp,
  });

  final IconData icon;
  final String semanticLabel;
  final double size;
  final VoidCallback onDown;
  final VoidCallback onUp;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => onDown(),
        onTapUp: (_) => onUp(),
        onTapCancel: onUp,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
          ),
          child: Icon(icon, size: 26, color: Colors.white),
        ),
      ),
    );
  }
}

class _FlyFineButton extends StatelessWidget {
  const _FlyFineButton({super.key, required this.fine, required this.onTap});

  final bool fine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: fine,
      label: '精调',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 44,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fine ? kMeasureAccent : Colors.white.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: fine
                  ? kMeasureAccent
                  : Colors.white.withValues(alpha: 0.28),
            ),
          ),
          child: Text(
            '精调',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: fine ? const Color(0xFF0B1220) : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// v0.34 fly-mode field-of-view control: compact dark pill under the status
/// pill (`视野 65°` with −/+ buttons, 5° steps, 35°–85°). Only shown in 漫游.
class PcdMeasureFovControl extends StatelessWidget {
  const PcdMeasureFovControl({
    super.key,
    required this.fovDegrees,
    required this.onDecrease,
    required this.onIncrease,
  });

  final double fovDegrees;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xC70B1220),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FovStepButton(
            key: const ValueKey<String>('measure-fov-dec'),
            icon: Icons.remove_rounded,
            semanticLabel: '缩小视野',
            onTap: onDecrease,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '视野 ${fovDegrees.round()}°',
              key: const ValueKey<String>('measure-fov-value'),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          _FovStepButton(
            key: const ValueKey<String>('measure-fov-inc'),
            icon: Icons.add_rounded,
            semanticLabel: '放大视野',
            onTap: onIncrease,
          ),
        ],
      ),
    );
  }
}

class _FovStepButton extends StatelessWidget {
  const _FovStepButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 32,
          height: 28,
          child: Icon(icon, size: 17, color: Colors.white),
        ),
      ),
    );
  }
}
