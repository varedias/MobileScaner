import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart' as vm;

import 'viewer_projection.dart';

/// Tight world/viewer-space axis-aligned bounding box of a spatial chunk.
///
/// Plain doubles (no Vector3/Aabb3 objects) and 6 immutable fields so the
/// per-frame culling test never allocates. ChunkManager builds these from the
/// actual points of each chunk.
class ViewerAabb {
  const ViewerAabb({
    required this.minX,
    required this.minY,
    required this.minZ,
    required this.maxX,
    required this.maxY,
    required this.maxZ,
  });

  final double minX, minY, minZ;
  final double maxX, maxY, maxZ;
}

/// World-space view frustum derived from the **exact same matrix and clip
/// semantics** as `PointCloudScenePainter` (Phase 1).
///
/// Clip-space conventions (see [ViewerClipSpec]):
/// * Orbit (orthographic or perspective): x/y ∈ ±half viewport, `z ≤ maxDepth`
///   — **no near plane / no lower z bound** (orthographic orbit legitimately
///   draws points on both sides of the camera).
/// * First-person: x/y ∈ ±half viewport, `z ∈ [-1, 1]` (perspective NDC
///   near..far, or the linear NDC of the optional orthographic first-person).
///
/// Homogeneous `w`: the painter calls `Matrix4.perspectiveTransform`, which
/// divides x/y/z by `w`. Half-space planes `a*x+b*y+c*z+d ≥ 0` can only be
/// derived without sign flips where `w > 0`. Therefore:
/// * First-person: `w = camera depth`. An AABB with `wMax <= ε` is entirely
///   behind the camera → culled; an AABB crossing `w = 0` is **kept
///   conservatively** (cannot be tested by planes); otherwise the 6 planes are
///   applied.
/// * Orbit: orthographic has `w = 1` exactly → 5 planes. The optional legacy
///   perspective orbit divides by a variable `w`; an AABB whose `wMin <= ε`
///   is **kept conservatively**; otherwise its 5 planes are applied.
///
/// `intersectsAabb` uses the positive-vertex (p-vertex) test per plane: an
/// AABB is only rejected when all its corners are strictly outside one plane.
/// This is conservative for the convex frustum: a point visible to the
/// painter can never belong to a rejected AABB.
class ViewerFrustum {
  ViewerFrustum._(
    this._planes,
    this._wRow,
    this._depthClip,
    this._minWForPlaneTest,
    this._epsilon,
  );

  /// 4 doubles per plane: a, b, c, d for `a*x + b*y + c*z + d >= 0`.
  final Float64List _planes;

  /// Homogeneous w row of the view-projection matrix (row 3).
  final Float64List _wRow;
  final bool _depthClip;
  final double _minWForPlaneTest;
  final double _epsilon;

  int get planeCount => _planes.length ~/ 4;
  bool get isUsable => _planes.isNotEmpty;

  /// Builds the frustum from a combined view-projection matrix (already
  /// includes the `-pivot` translation, i.e. the same matrix the painter uses
  /// on `TransformModifier3D(-pivot)` vertices) and the painter's clip bounds.
  ///
  /// Returns `null` for an invalid/zero clip spec (caller must fall back to
  /// "all chunks visible").
  static ViewerFrustum? fromViewProjection(
    vm.Matrix4 matrix,
    ViewerClipSpec clip, {
    double epsilon = 1e-6,
    double minWForPlaneTest = 1e-6,
  }) {
    if (!clip.isValid) return null;
    final s = matrix.storage;
    // Matrix4 storage is column-major: row r = s[r], s[4+r], s[8+r], s[12+r].
    final r0x = s[0], r0y = s[4], r0z = s[8], r0w = s[12];
    final r1x = s[1], r1y = s[5], r1z = s[9], r1w = s[13];
    final r2x = s[2], r2y = s[6], r2z = s[10], r2w = s[14];
    final r3x = s[3], r3y = s[7], r3z = s[11], r3w = s[15];
    final hw = clip.halfWidth;
    final hh = clip.halfHeight;
    final planes = <double>[];
    void add(double a, double b, double c, double d) {
      planes
        ..add(a)
        ..add(b)
        ..add(c)
        ..add(d);
    }

    // x' <= hw  -> hw*w - x_c >= 0 ; x' >= -hw -> x_c + hw*w >= 0
    add(-r0x + hw * r3x, -r0y + hw * r3y, -r0z + hw * r3z, -r0w + hw * r3w);
    add(r0x + hw * r3x, r0y + hw * r3y, r0z + hw * r3z, r0w + hw * r3w);
    // y' <= hh  -> hh*w - y_c >= 0 ; y' >= -hh -> y_c + hh*w >= 0
    add(-r1x + hh * r3x, -r1y + hh * r3y, -r1z + hh * r3z, -r1w + hh * r3w);
    add(r1x + hh * r3x, r1y + hh * r3y, r1z + hh * r3z, r1w + hh * r3w);
    if (clip.depthClip) {
      // First-person: z' >= -1 -> z_c + w >= 0 ; z' <= 1 -> w - z_c >= 0
      add(r2x + r3x, r2y + r3y, r2z + r3z, r2w + r3w);
      add(-r2x + r3x, -r2y + r3y, -r2z + r3z, -r2w + r3w);
    } else {
      // Orbit: only z' <= maxDepth -> maxDepth*w - z_c >= 0 (NO near plane).
      final m = clip.maxDepth;
      add(-r2x + m * r3x, -r2y + m * r3y, -r2z + m * r3z, -r2w + m * r3w);
    }
    return ViewerFrustum._(
      Float64List.fromList(planes),
      Float64List.fromList(<double>[r3x, r3y, r3z, r3w]),
      clip.depthClip,
      minWForPlaneTest,
      epsilon,
    );
  }

  /// Positive-vertex AABB test; conservative (never rejects an AABB that
  /// contains a point the painter would consider visible). No allocation.
  bool intersectsAabb(ViewerAabb b) {
    // Homogeneous w interval of the AABB.
    final wx = _wRow[0], wy = _wRow[1], wz = _wRow[2], ww = _wRow[3];
    final cx = (b.minX + b.maxX) * 0.5;
    final cy = (b.minY + b.maxY) * 0.5;
    final cz = (b.minZ + b.maxZ) * 0.5;
    final ex = (b.maxX - b.minX) * 0.5;
    final ey = (b.maxY - b.minY) * 0.5;
    final ez = (b.maxZ - b.minZ) * 0.5;
    final wCenter = wx * cx + wy * cy + wz * cz + ww;
    final wExtent = wx.abs() * ex + wy.abs() * ey + wz.abs() * ez;
    final wMin = wCenter - wExtent;
    final wMax = wCenter + wExtent;
    if (_depthClip) {
      // First-person requires w > 0 (near plane); entirely behind → cull.
      if (wMax <= _minWForPlaneTest) return false;
      // Crossing the w = 0 plane: plane signs are not trustworthy → keep.
      if (wMin <= _minWForPlaneTest) return true;
    } else if (wMin <= _minWForPlaneTest) {
      // Orbit perspective with non-positive w or degenerate w; painter divides
      // by w (possibly negative) — conservatively keep the chunk.
      return true;
    }

    final planes = _planes;
    for (var i = 0; i < planes.length; i += 4) {
      final a = planes[i], bb = planes[i + 1], c = planes[i + 2];
      final d = planes[i + 3];
      final px = a >= 0 ? b.maxX : b.minX;
      final py = bb >= 0 ? b.maxY : b.minY;
      final pz = c >= 0 ? b.maxZ : b.minZ;
      if (a * px + bb * py + c * pz + d < -_epsilon) return false;
    }
    return true;
  }
}

/// Selects the visible chunk indices for the current frame.
///
/// Reuses a [Uint32List] buffer (grows only when more chunks exist); no
/// per-chunk/per-frame objects are allocated. `frustum == null` (invalid clip
/// / not ready) or an unusable frustum means **all indices visible** — never
/// hide everything on a degenerate frame.
class VisibilityManager {
  Uint32List _buffer = Uint32List(0);
  int _count = 0;

  int get visibleCount => _count;

  /// The first [visibleCount] entries are the visible chunk indices.
  Uint32List get buffer => _buffer;

  int selectVisible({
    required ViewerFrustum? frustum,
    required List<ViewerAabb> boxes,
  }) {
    final n = boxes.length;
    _count = 0;
    if (n == 0) return 0;
    if (_buffer.length < n) {
      // At least double to amortise growth; exact size is fine for the first.
      _buffer = Uint32List(_buffer.isEmpty ? n : (n * 2));
    }
    if (frustum == null || !frustum.isUsable) {
      for (var i = 0; i < n; i++) {
        _buffer[i] = i;
      }
      _count = n;
      return n;
    }
    var out = 0;
    for (var i = 0; i < n; i++) {
      if (frustum.intersectsAabb(boxes[i])) {
        _buffer[out++] = i;
      }
    }
    _count = out;
    return out;
  }

  void clear() {
    _count = 0;
  }
}
