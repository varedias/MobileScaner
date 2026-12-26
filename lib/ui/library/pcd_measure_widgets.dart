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

    // Magnifier loupe (left of the crosshair): real candidates enlarged ~3.2×.
    const r = 43.0;
    final lc = Offset(math.max(r + 8, center.dx - 92), center.dy);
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

/// Content of the right-docked 「测量」 floating window (`OverlayPanel` supplies
/// header/close). Only two-point 长度 is active; other tool chips are disabled
/// placeholders for later phases.
class PcdMeasurePanel extends StatelessWidget {
  const PcdMeasurePanel({
    super.key,
    required this.flyMode,
    required this.draft,
    required this.records,
    required this.candidates,
    required this.candidateIndex,
    required this.snapRadius,
    required this.hint,
    required this.previewLabel,
    required this.onCameraMode,
    required this.onConfirm,
    required this.onCycle,
    required this.onUndo,
    required this.onClear,
    required this.onSnapCycle,
    required this.onDeleteRecord,
  });

  final bool flyMode;
  final List<vm.Vector3> draft;
  final List<LengthRecord> records;
  final List<ViewerPickCandidate> candidates;
  final int candidateIndex;
  final int snapRadius;
  final String? hint;
  final String? previewLabel;
  final ValueChanged<bool> onCameraMode;
  final VoidCallback onConfirm;
  final VoidCallback onCycle;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onSnapCycle;
  final ValueChanged<int> onDeleteRecord;

  String _snapLabel(int r) => switch (r) {
    8 => '精确 8px',
    26 => '宽松 26px',
    _ => '标准 16px',
  };

  @override
  Widget build(BuildContext context) {
    final hasCand = candidates.isNotEmpty;
    final idx = candidates.isEmpty
        ? 0
        : candidateIndex.clamp(0, candidates.length - 1);
    final cand = hasCand ? candidates[idx] : null;
    final candidateText = cand == null
        ? '未对准点 · 请靠近或转向'
        : '候选 ${idx + 1}/${candidates.length} · 距准星 ${cand.screenDistance.toStringAsFixed(1)} px';
    final stepText = draft.isEmpty ? '第 1 点 / 共 2 点' : '第 2 点 / 共 2 点';
    final latest = records.isEmpty ? null : records.last;
    return SingleChildScrollView(
      key: const ValueKey<String>('pcd-measure-panel'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _ToolChip(
                key: ValueKey<String>('measure-tool-length'),
                label: '长度',
                icon: Icons.straighten_rounded,
                selected: true,
              ),
              _ToolChip(
                key: ValueKey<String>('measure-tool-angle'),
                label: '角度',
                icon: Icons.architecture_rounded,
              ),
              _ToolChip(
                key: ValueKey<String>('measure-tool-area'),
                label: '面积',
                icon: Icons.crop_square_rounded,
              ),
              _ToolChip(
                key: ValueKey<String>('measure-tool-volume'),
                label: '体积',
                icon: Icons.view_in_ar_rounded,
              ),
              _ToolChip(
                key: ValueKey<String>('measure-tool-section'),
                label: '截面',
                icon: Icons.content_cut_rounded,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: PtColors.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: PtColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _ModeButton(
                        key: const ValueKey<String>('measure-camera-orbit'),
                        label: '环绕准星',
                        icon: Icons.threed_rotation_rounded,
                        selected: !flyMode,
                        onTap: () => onCameraMode(false),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _ModeButton(
                        key: const ValueKey<String>('measure-camera-fly'),
                        label: '漫游飞行',
                        icon: Icons.flight_takeoff_rounded,
                        selected: flyMode,
                        onTap: () => onCameraMode(true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  flyMode
                      ? '左下方向键移动 · 拖动画面转向 · ▲▼ 升降 · 可开「精调」'
                      : '拖动旋转 · 双指缩放/平移 · 准星对准真实点后按「选点」',
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: PtColors.muted,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: PtColors.accentSurface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        stepText,
                        key: const ValueKey<String>('measure-step'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: PtColors.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        candidateText,
                        key: const ValueKey<String>('measure-candidate'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: hasCand ? PtColors.accent : PtColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hint != null) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    hint!,
                    key: const ValueKey<String>('measure-hint'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: PtColors.warningBright,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (latest != null) ...<Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        latest.name,
                        key: const ValueKey<String>('measure-result-name'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: PtColors.muted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        latest.result.label,
                        key: const ValueKey<String>('measure-result-value'),
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          color: PtColors.accent,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    latest.result.detailLabel,
                    key: const ValueKey<String>('measure-result-detail'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: PtColors.textSoft,
                    ),
                  ),
                ] else if (previewLabel != null) ...<Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      const Text(
                        '长度预览',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: PtColors.muted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        previewLabel!,
                        key: const ValueKey<String>('measure-result-value'),
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          color: PtColors.accent,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    '再选第 2 点后完成测量',
                    style: TextStyle(fontSize: 11.5, color: PtColors.muted),
                  ),
                ] else
                  Text(
                    draft.isEmpty ? '尚未选点：准星对准目标后按「选点」' : '继续选第 2 点，完成后显示长度',
                    key: const ValueKey<String>('measure-empty'),
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: PtColors.muted,
                    ),
                  ),
                const SizedBox(height: 9),
                CapturePillButton(
                  key: const ValueKey<String>('measure-confirm'),
                  label: '选点',
                  icon: Icons.gps_fixed_rounded,
                  expand: true,
                  height: 44,
                  onPressed: onConfirm,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    CapturePillButton(
                      key: const ValueKey<String>('measure-cycle'),
                      label: '换一个',
                      icon: Icons.swap_horiz_rounded,
                      tone: CaptureButtonTone.surface,
                      height: 36,
                      fontSize: 12.5,
                      onPressed: candidates.length > 1 ? onCycle : null,
                    ),
                    CapturePillButton(
                      key: const ValueKey<String>('measure-undo'),
                      label: '撤销',
                      icon: Icons.undo_rounded,
                      tone: CaptureButtonTone.surface,
                      height: 36,
                      fontSize: 12.5,
                      onPressed: (draft.isNotEmpty || records.isNotEmpty)
                          ? onUndo
                          : null,
                    ),
                    CapturePillButton(
                      key: const ValueKey<String>('measure-clear'),
                      label: '清空',
                      icon: Icons.delete_sweep_rounded,
                      tone: CaptureButtonTone.surface,
                      height: 36,
                      fontSize: 12.5,
                      onPressed: (draft.isNotEmpty || records.isNotEmpty)
                          ? onClear
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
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
                    icon: const Icon(
                      Icons.center_focus_strong_rounded,
                      size: 15,
                    ),
                    label: Text(
                      '吸附：${_snapLabel(snapRadius)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (records.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                const Text(
                  '测量记录',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: PtColors.text,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '${records.length}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: PtColors.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final r in records.reversed.take(20))
              _RecordRow(record: r, onDelete: () => onDeleteRecord(r.id)),
          ],
          const SizedBox(height: 8),
          const Text(
            '长度 = 两点间直线距离（源坐标，米）；两点可同时查看水平/高差/坡度。点云估算，非计量级。',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.35,
              color: PtColors.faint,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    super.key,
    required this.label,
    required this.icon,
    this.selected = false,
  });

  final String label;
  final IconData icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : PtColors.faint;
    return Semantics(
      button: true,
      enabled: selected,
      label: selected ? '$label（当前）' : '$label（后续功能）',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? PtColors.accent : PtColors.surface,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? PtColors.accent : PtColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                height: 1.1,
                color: fg,
              ),
            ),
          ],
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

/// Touch pad over the canvas while 「漫游飞行」 is active: bottom-left D-pad
/// (前/后/左/右) + 升/降 + 精调; a reset pill at top-left. Hold to keep moving;
/// a single tap is a small nudge. Right-side panel holds 选点/换一个/撤销.
class PcdMeasureFlyControls extends StatelessWidget {
  const PcdMeasureFlyControls({
    super.key,
    required this.fine,
    required this.onHoldStart,
    required this.onHoldEnd,
    required this.onToggleFine,
    required this.onReset,
  });

  final bool fine;
  final ValueChanged<PcdFlyDirection> onHoldStart;
  final VoidCallback onHoldEnd;
  final VoidCallback onToggleFine;
  final VoidCallback onReset;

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
          left: 8,
          top: 8,
          child: CapturePillButton(
            key: const ValueKey<String>('measure-fly-reset'),
            label: '复位视角',
            icon: Icons.my_location_rounded,
            tone: CaptureButtonTone.surface,
            height: 34,
            fontSize: 11.5,
            radius: 11,
            onPressed: onReset,
          ),
        ),
        Positioned(
          left: 10,
          bottom: 10,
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
                  width: 126,
                  height: 138,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      _move(
                        'measure-fly-forward',
                        PcdFlyDirection.forward,
                        Icons.keyboard_arrow_up_rounded,
                        '前进',
                        size: 46,
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          _move(
                            'measure-fly-left',
                            PcdFlyDirection.left,
                            Icons.keyboard_arrow_left_rounded,
                            '左移',
                          ),
                          _move(
                            'measure-fly-right',
                            PcdFlyDirection.right,
                            Icons.keyboard_arrow_right_rounded,
                            '右移',
                          ),
                        ],
                      ),
                      _move(
                        'measure-fly-back',
                        PcdFlyDirection.back,
                        Icons.keyboard_arrow_down_rounded,
                        '后退',
                        size: 46,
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
                    ),
                    const SizedBox(height: 4),
                    _move(
                      'measure-fly-down',
                      PcdFlyDirection.down,
                      Icons.arrow_downward_rounded,
                      '下降',
                    ),
                    const SizedBox(height: 4),
                    _FlyFineButton(
                      key: const ValueKey<String>('measure-fly-fine'),
                      fine: fine,
                      onTap: onToggleFine,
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
