// Non-product benchmark fixture for Phase 0.5 / Phase 1.
//
// Generates a deterministic 1,000,000-point binary PCD on the shell of a
// 40 x 20 x 4 m room (floors/ceiling + walls, ~1.5 cm noise, random intensity)
// so the viewer's ultra density (0.08 m voxels) yields a dense ~0.5M display
// set. It is NOT a substitute for real Mid-360 data; it is a repeatable scale
// fixture (real 279k map is always benchmarked alongside it).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const int kSyntheticPointCount = 1000000;
const double kSyntheticRoomW = 40.0;
const double kSyntheticRoomD = 20.0;
const double kSyntheticRoomH = 4.0;

Future<void> ensureSyntheticPcd(String path) async {
  final file = File(path);
  if (await file.exists() && await file.length() > 16000000) return;
  await file.parent.create(recursive: true);
  final rnd = Random(2601);
  final header =
      '# synthetic Phase 0.5/1 benchmark: 1,000,000 points on a '
      '${kSyntheticRoomW.toInt()} x ${kSyntheticRoomD.toInt()} x '
      '${kSyntheticRoomH.toInt()} m room shell\n'
      'VERSION .7\n'
      'FIELDS x y z intensity\n'
      'SIZE 4 4 4 4\n'
      'TYPE F F F F\n'
      'COUNT 1 1 1 1\n'
      'WIDTH $kSyntheticPointCount\n'
      'HEIGHT 1\n'
      'VIEWPOINT 0 0 0 1 0 0 0\n'
      'POINTS $kSyntheticPointCount\n'
      'DATA binary\n';
  final out = BytesBuilder(copy: false);
  out.add(header.codeUnits);
  final bd = ByteData(16);
  void addPoint(double x, double y, double z) {
    bd.setFloat32(0, x, Endian.little);
    bd.setFloat32(4, y, Endian.little);
    bd.setFloat32(8, z, Endian.little);
    bd.setFloat32(12, rnd.nextDouble(), Endian.little);
    out.add(bd.buffer.asUint8List(bd.offsetInBytes, 16));
  }

  final w = kSyntheticRoomW, d = kSyntheticRoomD, h = kSyntheticRoomH;
  const floorArea = 800.0; // W*D
  const sideXArea = 80.0; // D*H (one x wall)
  const sideYArea = 160.0; // W*H (one y wall)
  const totalArea = floorArea + sideXArea + sideYArea;
  for (var i = 0; i < kSyntheticPointCount; i++) {
    final r = rnd.nextDouble() * totalArea;
    double x, y, z;
    if (r < floorArea) {
      x = (rnd.nextDouble() - 0.5) * w;
      y = (rnd.nextDouble() - 0.5) * d;
      z = rnd.nextBool() ? 0.0 : h;
    } else if (r < floorArea + sideXArea) {
      x = rnd.nextBool() ? -w / 2 : w / 2;
      y = (rnd.nextDouble() - 0.5) * d;
      z = rnd.nextDouble() * h;
    } else {
      x = (rnd.nextDouble() - 0.5) * w;
      y = rnd.nextBool() ? -d / 2 : d / 2;
      z = rnd.nextDouble() * h;
    }
    // Cheap approximately-normal noise (sum of 3 uniforms), ~1.5 cm.
    final nx =
        (rnd.nextDouble() + rnd.nextDouble() + rnd.nextDouble() - 1.5) * 0.02;
    final ny =
        (rnd.nextDouble() + rnd.nextDouble() + rnd.nextDouble() - 1.5) * 0.02;
    final nz =
        (rnd.nextDouble() + rnd.nextDouble() + rnd.nextDouble() - 1.5) * 0.02;
    addPoint(x + nx, y + ny, z + nz);
  }
  await file.writeAsBytes(out.takeBytes(), flush: true);
}
