// Measurement selection & length UI (v0.30): crosshair magnet overlay,
// floating measurement window content and the touch free-fly button pad.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../measure/g1_geometry.dart';
import '../../measure/measure_geometry.dart';
import '../../measure/measurement_models.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../files/capture_style.dart';

const Color kMeasureAccent = Color(0xFF22D3EE);
const Color kMeasureDraft = Color(0xFFFB923C);

/// `IgnorePointer` canvas overlay: crosshair, magnet candidate ring, magnifier,
/// picked drafts and completed G1 measurements (lines, angle, polygon area,
/// OBB wireframe, heightfield footprint, section slice). Projects source coords
/// with the shared controller projection; never changes LOD/submission/live.
class PcdMeasureOverlay extends StatelessWidget {
  const PcdMeasureOverlay({
    super.key,
    required this.controller,
    required this.tool,
    required this.draft,
    required this.records,
    required this.candidates,
    required this.candidateIndex,
    required this.flyMode,
    required this.showPicker,
    this.sectionPreview,
    this.sectionFrameCorners = const <vm.Vector3>[],
    this.surfacePreviewSources = const <vm.Vector3>[],
    this.surfaceSnapSource,
    this.surfaceLabel,
    this.showSnap = true,
  });

  final PointCloudViewerController controller;
  final MeasureTool tool;
  final List<vm.Vector3> draft;
  final List<MeasureRecord> records;
  final List<ViewerPickCandidate> candidates;
  final int candidateIndex;
  final bool flyMode;

  /// Crosshair / magnet ring / radar are drawn only for point-picking tools
  /// (length, angle, area, heightfield three-point base). Volume OBB/heightfield
  /// horizontal and section show only their records/preview.
  final bool showPicker;
  final SectionMeasurement? sectionPreview;

  /// v0.56: four corners of the full-plane section frame at the current
  /// position (in source coordinates). Drawn behind the slice/hull so the user
  /// can see the section plane that the move gesture translates.
  final List<vm.Vector3> sectionFrameCorners;

  /// v0.41 Auto Surface Snap preview: members of the active surface (drawn as
  /// cyan dots), the final snap position (ring/label) and its HUD label.
  /// Empty sources = legacy raw-candidate / P2 feature mode (unchanged).
  final List<vm.Vector3> surfacePreviewSources;
  final vm.Vector3? surfaceSnapSource;
  final String? surfaceLabel;

  /// v0.52: false in the AUTO plane-selection stage so no snap ring/draft
  /// preview is drawn before a plane is selected. Candidate radar/member dots
  /// remain visible to help choose the plane.
  final bool showSnap;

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
            tool: tool,
            draft: draft,
            records: records,
            candidates: candidates,
            candidateIndex: candidateIndex,
            flyMode: flyMode,
            showPicker: showPicker,
            sectionPreview: sectionPreview,
            sectionFrameCorners: sectionFrameCorners,
            surfacePreviewSources: surfacePreviewSources,
            surfaceSnapSource: surfaceSnapSource,
            surfaceLabel: surfaceLabel,
            showSnap: showSnap,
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
    required this.tool,
    required this.draft,
    required this.records,
    required this.candidates,
    required this.candidateIndex,
    required this.flyMode,
    required this.showPicker,
    required this.sectionPreview,
    required this.sectionFrameCorners,
    required this.surfacePreviewSources,
    required this.surfaceSnapSource,
    required this.surfaceLabel,
    required this.showSnap,
  });

  final PointCloudViewerController controller;
  final MeasureTool tool;
  final List<vm.Vector3> draft;
  final List<MeasureRecord> records;
  final List<ViewerPickCandidate> candidates;
  final int candidateIndex;
  final bool flyMode;
  final bool showPicker;
  final SectionMeasurement? sectionPreview;
  final List<vm.Vector3> sectionFrameCorners;
  final List<vm.Vector3> surfacePreviewSources;
  final vm.Vector3? surfaceSnapSource;
  final String? surfaceLabel;
  final bool showSnap;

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
    )..layout(maxWidth: 300);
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
    if (candidates.isEmpty || candidateIndex < 0) return null;
    return candidates[candidateIndex.clamp(0, candidates.length - 1)];
  }

  Offset? _centroidScreen(Iterable<vm.Vector3> sourcePoints) {
    var sum = Offset.zero;
    var n = 0;
    for (final p in sourcePoints) {
      final s = _project(p);
      if (s == null) continue;
      sum += s;
      n++;
    }
    return n == 0 ? null : sum / n.toDouble();
  }

  void _drawClosedPolygon(
    Canvas canvas,
    List<vm.Vector3> points, {
    required Color color,
    bool fill = false,
    double strokeWidth = 2.0,
  }) {
    final pts = <Offset>[];
    for (final p in points) {
      final s = _project(p);
      if (s != null) pts.add(s);
    }
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    path.close();
    if (fill) {
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.12));
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  void _drawSection(
    Canvas canvas,
    SectionMeasurement section, {
    required String label,
  }) {
    final dots = Paint()..color = _cyan.withValues(alpha: 0.62);
    for (final p in section.slicePoints) {
      final s = _project(p);
      if (s != null) canvas.drawCircle(s, 1.5, dots);
    }
    _drawClosedPolygon(canvas, section.hullPoints, color: _cyan);
    final c = _centroidScreen(section.hullPoints);
    if (c != null) _label(canvas, c, label, _cyan);
  }

  void _drawSectionFrame(Canvas canvas, List<vm.Vector3> corners) {
    if (corners.length < 4) return;
    _drawClosedPolygon(
      canvas,
      corners,
      color: _cyan.withValues(alpha: 0.65),
      fill: true,
      strokeWidth: 1.5,
    );
    final c = _centroidScreen(corners);
    if (c == null) return;
    canvas.drawCircle(c, 10, Paint()..color = _cyan.withValues(alpha: 0.18));
    canvas.drawCircle(
      c,
      10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = _cyan,
    );
    canvas.drawCircle(c, 2.2, Paint()..color = _cyan);
  }

  void _drawRecord(Canvas canvas, MeasureRecord record) {
    final data = record.data;
    switch (record.tool) {
      case MeasureTool.length:
        final m = data as PointPairMeasurement;
        final a = _project(m.a);
        final b = _project(m.b);
        if (a == null || b == null) return;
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
          '${record.name} · ${record.value}',
          _cyan,
        );
      case MeasureTool.angle:
        final m = data as AngleMeasurement;
        final a = _project(m.a);
        final v = _project(m.vertex);
        final c = _project(m.c);
        if (a == null || v == null || c == null) return;
        final paint = Paint()
          ..color = _cyan
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(v, a, paint);
        canvas.drawLine(v, c, paint);
        _marker(canvas, a, _cyan, radius: 4.5, text: '1');
        _marker(canvas, v, _draftColor, radius: 5.0, text: '2');
        _marker(canvas, c, _cyan, radius: 4.5, text: '3');
        _label(
          canvas,
          Offset(v.dx + 34, v.dy - 24),
          '${record.name} · ${record.value}',
          _cyan,
        );
      case MeasureTool.area:
        final m = data as AreaMeasurement;
        _drawClosedPolygon(canvas, m.points, color: _cyan, fill: true);
        for (var i = 0; i < m.points.length; i++) {
          final p = _project(m.points[i]);
          if (p != null) {
            _marker(canvas, p, _cyan, radius: 4.2, text: '${i + 1}');
          }
        }
        final c = _centroidScreen(m.points);
        if (c != null) {
          _label(canvas, c, '${record.name} · ${record.value}', _cyan);
        }
      case MeasureTool.volume:
        if (data is ObbVolumeResult) {
          final obb = data;
          final pts = <Offset>[];
          for (final p in obb.corners) {
            final s = _project(p);
            if (s == null) return;
            pts.add(s);
          }
          const edges = <List<int>>[
            <int>[0, 1],
            <int>[1, 2],
            <int>[2, 3],
            <int>[3, 0],
            <int>[4, 5],
            <int>[5, 6],
            <int>[6, 7],
            <int>[7, 4],
            <int>[0, 4],
            <int>[1, 5],
            <int>[2, 6],
            <int>[3, 7],
          ];
          final paint = Paint()
            ..color = _cyan
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round;
          for (final e in edges) {
            canvas.drawLine(pts[e[0]], pts[e[1]], paint);
          }
          final c = _project(obb.center) ?? (pts[0] + pts[6]) / 2;
          _label(canvas, c, '${record.name} · ${record.value} · OBB', _cyan);
        } else if (data is HeightfieldResult) {
          final hf = data;
          _drawClosedPolygon(
            canvas,
            hf.footprintHull,
            color: _cyan,
            fill: true,
          );
          final c = _centroidScreen(hf.footprintHull);
          if (c != null) {
            _label(canvas, c, '${record.name} · ${record.value} · 高度场', _cyan);
          }
        }
      case MeasureTool.section:
        final m = data as SectionMeasurement;
        _drawSection(canvas, m, label: '${record.name} · ${record.value}');
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);

    // Completed records. While the section tool is active with a live preview,
    // section records are represented by that preview (avoids double drawing).
    final skipSectionRecords =
        tool == MeasureTool.section && sectionPreview != null;
    for (final record in records) {
      if (skipSectionRecords && record.tool == MeasureTool.section) continue;
      _drawRecord(canvas, record);
    }
    if (tool == MeasureTool.section && sectionFrameCorners.length >= 4) {
      _drawSectionFrame(canvas, sectionFrameCorners);
    }
    if (tool == MeasureTool.section && sectionPreview != null) {
      final m = sectionPreview!;
      _drawSection(
        canvas,
        m,
        label: '截面 ${m.axis} ${m.position.toStringAsFixed(2)} m · ${m.label}',
      );
    }

    final cand = showPicker ? _activeCandidate() : null;
    final pickSource = showSnap
        ? (surfaceSnapSource ?? cand?.sourcePosition)
        : null;
    final cp = pickSource == null
        ? null
        : (_project(pickSource) ?? cand?.screenPosition);

    // Draft markers/preview for the active point-picking tool.
    if (draft.isNotEmpty) {
      if (tool == MeasureTool.length) {
        final first = _project(draft.first);
        if (first != null) {
          _marker(canvas, first, _draftColor, text: '1');
          if (pickSource != null && cp != null) {
            final preview = measurePointPair(
              draft.first,
              pickSource,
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
      } else {
        // angle / area / three-point base: numbered markers + polyline.
        final projected = <Offset>[];
        for (var i = 0; i < draft.length; i++) {
          final s = _project(draft[i]);
          if (s == null) continue;
          projected.add(s);
          _marker(canvas, s, _draftColor, text: '${i + 1}');
        }
        final pathPaint = Paint()
          ..color = _draftColor.withValues(alpha: 0.85)
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        for (var i = 1; i < projected.length; i++) {
          canvas.drawLine(projected[i - 1], projected[i], pathPaint);
        }
        if (pickSource != null && cp != null) {
          if (projected.isNotEmpty) {
            canvas.drawLine(
              projected.last,
              cp,
              Paint()
                ..color = _cyan.withValues(alpha: 0.65)
                ..strokeWidth = 1.4,
            );
          }
          if (tool == MeasureTool.angle && draft.length == 2) {
            final preview = measureAngle(draft[0], draft[1], pickSource);
            if (!preview.isDegenerate) {
              _label(
                canvas,
                cp + const Offset(0, -20),
                preview.label,
                _draftColor,
              );
            }
          } else if (tool == MeasureTool.area && draft.length >= 2) {
            final preview = measurePolygonArea(<vm.Vector3>[
              ...draft,
              pickSource,
            ], up: controller.upSource);
            if (!preview.isDegenerate) {
              _label(
                canvas,
                cp + const Offset(0, -20),
                preview.label,
                _draftColor,
              );
            }
          }
        }
      }
    }

    if (!showPicker) return;

    // v0.41 active surface preview: cyan dots for surface members, then the
    // snap ring/label. (Empty in legacy raw / P2 feature mode.)
    if (surfacePreviewSources.isNotEmpty) {
      final stride = math.max(1, (surfacePreviewSources.length / 160).ceil());
      final p = Paint()..color = _cyan.withValues(alpha: 0.75);
      for (var i = 0; i < surfacePreviewSources.length; i += stride) {
        final s = _project(surfacePreviewSources[i]);
        if (s == null) continue;
        canvas.drawCircle(s, 2.2, p);
      }
    }

    if (pickSource != null && cp != null) {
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
      if (surfaceLabel != null) {
        _label(canvas, cp + const Offset(0, -27), surfaceLabel!, _cyan);
      }
    }

    final crossColor = showSnap && (cand != null || surfaceSnapSource != null)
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

    // Radar / magnifier: fixed top-left of the canvas, only while a
    // point-picking tool consumes candidates. Volume/section/profile HUDs
    // therefore have the whole top-left corner free for their own controls.
    if (showPicker) {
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
        canvas.clipPath(
          Path()..addOval(Rect.fromCircle(center: lc, radius: r)),
        );
        canvas.drawCircle(lc, r, Paint()..color = const Color(0xFF0B1220));
        final grid = Paint()
          ..color = Colors.white.withValues(alpha: 0.10)
          ..strokeWidth = 1;
        canvas.drawLine(
          Offset(lc.dx - r, lc.dy),
          Offset(lc.dx + r, lc.dy),
          grid,
        );
        canvas.drawLine(
          Offset(lc.dx, lc.dy - r),
          Offset(lc.dx, lc.dy + r),
          grid,
        );
        // Radar keeps all legacy candidates; for large surface member lists it
        // samples to <=56 dots and always includes the active anchor.
        final radarStep = candidates.length > 56
            ? (candidates.length / 56).ceil()
            : 1;
        final radarList = <ViewerPickCandidate>[
          for (var i = 0; i < candidates.length; i += radarStep) candidates[i],
        ];
        if (cand != null && !radarList.any((c) => identical(c, cand))) {
          radarList.add(cand);
        }
        for (final c in radarList) {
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
        canvas.drawLine(
          Offset(lc.dx - 6, lc.dy),
          Offset(lc.dx - 2, lc.dy),
          mini,
        );
        canvas.drawLine(
          Offset(lc.dx + 2, lc.dy),
          Offset(lc.dx + 6, lc.dy),
          mini,
        );
        canvas.drawLine(
          Offset(lc.dx, lc.dy - 6),
          Offset(lc.dx, lc.dy - 2),
          mini,
        );
        canvas.drawLine(
          Offset(lc.dx, lc.dy + 2),
          Offset(lc.dx, lc.dy + 6),
          mini,
        );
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
  }

  @override
  bool shouldRepaint(covariant _MeasureOverlayPainter oldDelegate) => true;
}

/// v0.57 compact measurement window content: shared camera/result/record
/// actions only. Tool-specific controls live in the screen-edge HUD widgets
/// below, so the floating window no longer duplicates the whole tool panel.
class PcdMeasurePanel extends StatelessWidget {
  const PcdMeasurePanel({
    super.key,
    required this.activeTool,
    required this.flyMode,
    required this.draft,
    required this.records,
    required this.onCameraMode,
    required this.onUndo,
    required this.onClear,
    required this.onDeleteRecord,
    required this.onExit,
  });

  final MeasureTool activeTool;
  final bool flyMode;
  final List<vm.Vector3> draft;
  final List<MeasureRecord> records;
  final ValueChanged<bool> onCameraMode;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final ValueChanged<int> onDeleteRecord;
  final VoidCallback onExit;

  bool get _isPickerTool =>
      activeTool == MeasureTool.length ||
      activeTool == MeasureTool.angle ||
      activeTool == MeasureTool.area;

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
                Flexible(
                  child: Text(
                    latest.value,
                    key: const ValueKey<String>('measure-result-value'),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: PtColors.accent,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              latest.detail,
              key: const ValueKey<String>('measure-result-detail'),
              style: const TextStyle(
                fontSize: 11,
                height: 1.3,
                color: PtColors.textSoft,
              ),
            ),
          ] else
            Text(
              _isPickerTool
                  ? (draft.isEmpty ? '未选点' : '已选 ${draft.length} 点')
                  : '未计算',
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

/// v0.57 first step after 「测量」: pick one of the five tools before any
/// picking/calculation HUD appears. A borderless light card placed at the
/// bottom edge so the main point-cloud area stays visible above it.
class PcdMeasureToolChooser extends StatelessWidget {
  const PcdMeasureToolChooser({
    super.key,
    required this.activeTool,
    required this.hasChosenTool,
    required this.onSelect,
    required this.onClose,
  });

  final MeasureTool activeTool;
  final bool hasChosenTool;
  final ValueChanged<MeasureTool> onSelect;
  final VoidCallback onClose;

  static String _description(MeasureTool tool) => switch (tool) {
    MeasureTool.length => '两点距离',
    MeasureTool.angle => '三点夹角',
    MeasureTool.area => '多点面积',
    MeasureTool.volume => 'OBB / 高度场',
    MeasureTool.section => '薄片截面',
  };

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey<String>('measure-tool-chooser'),
      color: const Color(0xF7FFFFFF),
      elevation: 8,
      shadowColor: const Color(0x55000000),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(
                  Icons.straighten_rounded,
                  size: 17,
                  color: CaptureColors.primary,
                ),
                const SizedBox(width: 6),
                const Text(
                  '选择测量工具',
                  key: ValueKey<String>('measure-tool-chooser-title'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: CaptureColors.text,
                  ),
                ),
                const Spacer(),
                Semantics(
                  button: true,
                  label: hasChosenTool ? '返回当前工具' : '退出测量',
                  child: InkWell(
                    key: const ValueKey<String>('measure-tool-chooser-close'),
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(16),
                    child: const SizedBox(
                      width: 34,
                      height: 30,
                      child: Icon(
                        Icons.close_rounded,
                        size: 19,
                        color: CaptureColors.muted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Text(
              hasChosenTool
                  ? '选择其他工具会开始新的测量；点右上角返回当前工具。'
                  : '先选择工具，下一步只展示该工具需要的操作。',
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.25,
                color: CaptureColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final tool in MeasureTool.values)
                  _MToolChoice(
                    key: ValueKey<String>('measure-tool-${tool.name}'),
                    label: tool.label,
                    description: _description(tool),
                    icon: switch (tool) {
                      MeasureTool.length => Icons.straighten_rounded,
                      MeasureTool.angle => Icons.architecture_rounded,
                      MeasureTool.area => Icons.crop_square_rounded,
                      MeasureTool.volume => Icons.view_in_ar_rounded,
                      MeasureTool.section => Icons.content_cut_rounded,
                    },
                    selected: hasChosenTool && activeTool == tool,
                    onTap: () => onSelect(tool),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// v0.57 corner HUD for point-picking tools: snap radius only. Confirm/undo/
/// clear remain on the FAB/window so this cluster stays small.
class PcdMeasureSnapHud extends StatelessWidget {
  const PcdMeasureSnapHud({
    super.key,
    required this.snapRadius,
    required this.onSnapCycle,
  });

  final int snapRadius;
  final VoidCallback onSnapCycle;

  @override
  Widget build(BuildContext context) {
    return CapturePillButton(
      key: const ValueKey<String>('measure-snap'),
      label: '吸附 ${snapRadius}px',
      icon: Icons.center_focus_strong_rounded,
      tone: CaptureButtonTone.surface,
      height: 30,
      fontSize: 10.5,
      radius: 10,
      onPressed: onSnapCycle,
    );
  }
}

/// v0.57 section controls split into separate edge cards: axis + thickness +
/// move (top/left edge cluster). Position readout/nudge is a second card.
class PcdMeasureSectionAxisHud extends StatelessWidget {
  const PcdMeasureSectionAxisHud({
    super.key,
    required this.axis,
    required this.thickness,
    required this.moveMode,
    required this.flyMode,
    required this.onAxis,
    required this.onThickness,
    required this.onMoveToggle,
  });

  final String axis;
  final double thickness;
  final bool moveMode;
  final bool flyMode;
  final ValueChanged<String> onAxis;
  final ValueChanged<double> onThickness;
  final VoidCallback onMoveToggle;

  @override
  Widget build(BuildContext context) {
    return _MeasureHudCard(
      width: 210,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const _HudLabel('轴'),
              for (final ax in const <String>['X', 'Y', 'Z']) ...<Widget>[
                _MOptionChip(
                  key: ValueKey<String>('measure-section-axis-$ax'),
                  label: ax,
                  selected: axis == ax,
                  onTap: () => onAxis(ax),
                ),
                if (ax != 'Z') const SizedBox(width: 4),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              const _HudLabel('厚度'),
              for (final cm in const <int>[3, 5, 10]) ...<Widget>[
                _MOptionChip(
                  key: ValueKey<String>('measure-section-thickness-$cm'),
                  label: '${cm}cm',
                  selected: (thickness * 100 - cm).abs() < 0.01,
                  onTap: () => onThickness(cm / 100.0),
                ),
                if (cm != 10) const SizedBox(width: 4),
              ],
            ],
          ),
          const SizedBox(height: 6),
          CapturePillButton(
            key: const ValueKey<String>('measure-section-move'),
            label: moveMode ? '退出移动' : '移动截面',
            icon: Icons.open_with_rounded,
            expand: true,
            height: 32,
            fontSize: 11.5,
            tone: moveMode
                ? CaptureButtonTone.primary
                : CaptureButtonTone.surface,
            onPressed: flyMode ? null : onMoveToggle,
          ),
        ],
      ),
    );
  }
}

/// v0.57 second section card: live axis position, point count and nudge. Kept
/// separate from the axis/thickness card so the two never pile into one block.
class PcdMeasureSectionPositionHud extends StatelessWidget {
  const PcdMeasureSectionPositionHud({
    super.key,
    required this.axis,
    required this.position,
    required this.pointCount,
    required this.onDec,
    required this.onInc,
  });

  final String axis;
  final double position;
  final int pointCount;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    return _MeasureHudCard(
      width: 150,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const _HudLabel('位置'),
              Expanded(
                child: Text(
                  '$axis ${position.toStringAsFixed(2)} m',
                  key: const ValueKey<String>('measure-section-position'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: PtColors.text,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '$pointCount 点',
                  key: const ValueKey<String>('measure-section-count'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: PtColors.muted,
                  ),
                ),
              ),
              _StepBtn(
                key: const ValueKey<String>('measure-section-pos-dec'),
                icon: Icons.remove_rounded,
                onTap: onDec,
              ),
              const SizedBox(width: 4),
              _StepBtn(
                key: const ValueKey<String>('measure-section-pos-inc'),
                icon: Icons.add_rounded,
                onTap: onInc,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// v0.57 volume setup card: method + range + heightfield base. Grid/top are in
/// a separate card and calculation is the existing bottom-right FAB.
class PcdMeasureVolumeSetupHud extends StatelessWidget {
  const PcdMeasureVolumeSetupHud({
    super.key,
    required this.method,
    required this.rangeLabel,
    required this.baseMode,
    required this.baseLabel,
    required this.onMethod,
    required this.onBaseMode,
    required this.onBaseDec,
    required this.onBaseInc,
    required this.onBaseAuto,
  });

  final VolumeMethod method;
  final String rangeLabel;
  final HeightBaseMode baseMode;
  final String baseLabel;
  final ValueChanged<VolumeMethod> onMethod;
  final ValueChanged<HeightBaseMode> onBaseMode;
  final VoidCallback onBaseDec;
  final VoidCallback onBaseInc;
  final VoidCallback onBaseAuto;

  @override
  Widget build(BuildContext context) {
    return _MeasureHudCard(
      width: 292,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const _HudLabel('方法'),
              _MOptionChip(
                key: const ValueKey<String>('measure-volume-obb'),
                label: 'OBB',
                selected: method == VolumeMethod.obb,
                onTap: () => onMethod(VolumeMethod.obb),
              ),
              const SizedBox(width: 4),
              _MOptionChip(
                key: const ValueKey<String>('measure-volume-heightfield'),
                label: '高度场',
                selected: method == VolumeMethod.heightfield,
                onTap: () => onMethod(VolumeMethod.heightfield),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            rangeLabel,
            key: const ValueKey<String>('measure-volume-range'),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: PtColors.textSoft,
            ),
          ),
          if (method == VolumeMethod.obb) ...<Widget>[
            const SizedBox(height: 3),
            const Text(
              '高度取 1%–99% 分位，AABB 对照',
              style: TextStyle(fontSize: 10.5, color: PtColors.muted),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                const _HudLabel('基准'),
                _MOptionChip(
                  key: const ValueKey<String>('measure-height-base-horizontal'),
                  label: '水平',
                  selected: baseMode == HeightBaseMode.horizontal,
                  onTap: () => onBaseMode(HeightBaseMode.horizontal),
                ),
                const SizedBox(width: 4),
                _MOptionChip(
                  key: const ValueKey<String>('measure-height-base-3pt'),
                  label: '三点',
                  selected: baseMode == HeightBaseMode.threePoint,
                  onTap: () => onBaseMode(HeightBaseMode.threePoint),
                ),
              ],
            ),
            if (baseMode == HeightBaseMode.horizontal) ...<Widget>[
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Text(
                    baseLabel,
                    key: const ValueKey<String>('measure-height-base-value'),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: PtColors.text,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  _StepBtn(
                    key: const ValueKey<String>('measure-height-base-dec'),
                    icon: Icons.remove_rounded,
                    onTap: onBaseDec,
                  ),
                  const SizedBox(width: 4),
                  _StepBtn(
                    key: const ValueKey<String>('measure-height-base-inc'),
                    icon: Icons.add_rounded,
                    onTap: onBaseInc,
                  ),
                  const SizedBox(width: 4),
                  _StepBtn(
                    key: const ValueKey<String>('measure-height-base-auto'),
                    icon: Icons.restart_alt_rounded,
                    onTap: onBaseAuto,
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// v0.57 heightfield grid/top-percentile card, shown only for the heightfield
/// method. It sits beside the setup card, never inside the floating window.
class PcdMeasureVolumeGridHud extends StatelessWidget {
  const PcdMeasureVolumeGridHud({
    super.key,
    required this.baseMode,
    required this.draftCount,
    required this.gridMeters,
    required this.topPercentile,
    required this.onGrid,
    required this.onTopPercentile,
  });

  final HeightBaseMode baseMode;
  final int draftCount;
  final double gridMeters;
  final double topPercentile;
  final ValueChanged<double> onGrid;
  final ValueChanged<double> onTopPercentile;

  @override
  Widget build(BuildContext context) {
    return _MeasureHudCard(
      width: 204,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (baseMode == HeightBaseMode.threePoint) ...<Widget>[
            Text(
              '基准点 $draftCount/3',
              key: const ValueKey<String>('measure-height-base-points'),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: PtColors.accent,
              ),
            ),
            const SizedBox(height: 5),
          ],
          const _HudLabel('网格'),
          const SizedBox(height: 3),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: <Widget>[
              for (final cm in const <int>[5, 8, 10, 15])
                _MOptionChip(
                  key: ValueKey<String>('measure-height-grid-$cm'),
                  label: '${cm}cm',
                  selected: (gridMeters * 100 - cm).abs() < 0.01,
                  onTap: () => onGrid(cm / 100.0),
                ),
            ],
          ),
          const SizedBox(height: 5),
          const _HudLabel('顶部'),
          const SizedBox(height: 3),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: <Widget>[
              _MOptionChip(
                key: const ValueKey<String>('measure-height-top-90'),
                label: '90%',
                selected: (topPercentile - 0.90).abs() < 0.001,
                onTap: () => onTopPercentile(0.90),
              ),
              _MOptionChip(
                key: const ValueKey<String>('measure-height-top-max'),
                label: '最高',
                selected: (topPercentile - 1.0).abs() < 0.001,
                onTap: () => onTopPercentile(1.0),
              ),
              _MOptionChip(
                key: const ValueKey<String>('measure-height-top-median'),
                label: '中位',
                selected: (topPercentile - 0.5).abs() < 0.001,
                onTap: () => onTopPercentile(0.5),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MeasureHudCard extends StatelessWidget {
  const _MeasureHudCard({required this.child, required this.width});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xF2FFFFFF),
      elevation: 5,
      shadowColor: const Color(0x44000000),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        child: Padding(padding: const EdgeInsets.all(8), child: child),
      ),
    );
  }
}

class _HudLabel extends StatelessWidget {
  const _HudLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: PtColors.muted,
        ),
      ),
    );
  }
}

/// Big first-step tool card (96×52) used only by the chooser.
class _MToolChoice extends StatelessWidget {
  const _MToolChoice({
    super.key,
    required this.label,
    required this.description,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String description;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label，$description',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          width: 96,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? PtColors.accentSurface : PtColors.surface,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? PtColors.accent : PtColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Row(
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
                        fontWeight: FontWeight.w800,
                        color: selected ? PtColors.accent : PtColors.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9.5, color: PtColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact option chip for volume/section parameters.
class _MOptionChip extends StatelessWidget {
  const _MOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? PtColors.accentSurface : PtColors.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: selected ? PtColors.accent : PtColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: selected ? PtColors.accent : PtColors.textSoft,
            ),
          ),
        ),
      ),
    );
  }
}

class _StepBtn extends StatelessWidget {
  const _StepBtn({super.key, required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        width: 28,
        height: 26,
        decoration: BoxDecoration(
          color: PtColors.surface,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: PtColors.border),
        ),
        child: Icon(icon, size: 16, color: PtColors.textSoft),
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
    this.note,
  });

  final String stepText;
  final String candidateText;
  final bool hasCandidate;
  final String? hint;

  /// v0.41 persistent state note (e.g. `无可靠表面` while raw fallback picking
  /// continues). Displayed under the pill; separate from transient [hint].
  final String? note;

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
              if (candidateText.isNotEmpty) ...<Widget>[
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
            ],
          ),
        ),
        if (note != null) ...<Widget>[
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xCC0B1220),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Text(
              note!,
              key: const ValueKey<String>('measure-surface-note'),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
          ),
        ],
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
  const PcdMeasureConfirmFab({
    super.key,
    required this.onPressed,
    this.label = '选点',
    this.icon = Icons.gps_fixed_rounded,
    this.buttonKey = const ValueKey<String>('measure-confirm'),
    this.semanticLabel = '选点',
    this.enabled = true,
  });

  final VoidCallback onPressed;
  final String label;
  final IconData icon;
  final Key buttonKey;
  final String semanticLabel;

  /// v0.42: disabled when there is no reliable surface preview (confirm must not
  /// bypass the active/locked surface constraint).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: enabled ? CaptureColors.primary : const Color(0xFF9CA3AF),
        shape: const CircleBorder(),
        elevation: enabled ? 2 : 0,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        child: InkWell(
          key: buttonKey,
          onTap: enabled ? onPressed : null,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 68,
            height: 68,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 24, color: Colors.white),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: const TextStyle(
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

/// v0.41 surface switcher circular button (prev/next). Keys are put on the
/// InkWell via [buttonKey] so tests can tap `measure-surface-prev/next`.
class PcdSurfaceSwitchButton extends StatelessWidget {
  const PcdSurfaceSwitchButton({
    super.key,
    required this.buttonKey,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: enabled
            ? const Color(0xF2FFFFFF)
            : const Color(0xCCFFFFFF).withValues(alpha: 0.6),
        shape: const CircleBorder(),
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        child: InkWell(
          key: buttonKey,
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(
              icon,
              size: 21,
              color: enabled ? CaptureColors.primary : Colors.black38,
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

  final MeasureRecord record;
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
              '${record.name} · ${record.value}',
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
