// P2 feasibility probe (not product code): does a per-vertex alpha in
// drawVertices(..., BlendMode.dst, paint) composite over a white background
// (i.e. can we fade-in new points by alpha)? Rasterised via Picture.toImage in
// flutter_tester; prints center pixel for alpha 255 / 128 / 32 / 0.
// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

Future<int> _pixel(int alpha) async {
  const w = 20, h = 20;
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 20, 20),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final color = (alpha << 24) | 0x00FF0000;
  final positions = Float32List.fromList(<double>[5, 5, 15, 5, 15, 15, 5, 15]);
  final colors = Int32List.fromList(<int>[color, color, color, color]);
  final indices = Uint16List.fromList(<int>[0, 1, 2, 0, 2, 3]);
  final vertices = ui.Vertices.raw(
    ui.VertexMode.triangles,
    positions,
    colors: colors,
    indices: indices,
  );
  canvas.drawVertices(vertices, ui.BlendMode.dst, ui.Paint());
  final img = await rec.endRecording().toImage(w, h);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final p = bytes!.buffer.asUint8List();
  final off = (10 * w + 10) * 4;
  return (p[off] << 24) | (p[off + 1] << 16) | (p[off + 2] << 8) | p[off + 3];
}

void main() {
  test('alpha probe', () async {
    for (final a in <int>[255, 128, 32, 0]) {
      final px = await _pixel(a);
      print(
        "PROBE alpha=$a pixel=0x${px.toRadixString(16).padLeft(8, '0')} "
        "r=${(px >> 24) & 0xFF} g=${(px >> 16) & 0xFF} b=${(px >> 8) & 0xFF} a=${px & 0xFF}",
      );
    }
  });
}
