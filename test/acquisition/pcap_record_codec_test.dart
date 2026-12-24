// Ported from Capture (`Mid360_Pcap_Capture/test/pcap_record_codec_test.dart`).
// Attribution: Capture / zz_capture project. Imports updated to the fused app's
// `lib/acquisition/` module.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/pcap_record_codec.dart';

void main() {
  group('PcapRecordCodec', () {
    test('detects little-endian global header', () {
      final header = Uint8List.fromList(<int>[
        0xd4,
        0xc3,
        0xb2,
        0xa1,
        0x02,
        0x00,
        0x04,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0xff,
        0xff,
        0x00,
        0x00,
        0x01,
        0x00,
        0x00,
        0x00,
      ]);

      expect(PcapRecordCodec.detectEndian(header), Endian.little);
    });

    test('reads records without splitting header/payload boundary', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pcap_codec_test');
      final file = File('${tmpDir.path}${Platform.pathSeparator}sample.pcap');

      final global = Uint8List.fromList(<int>[
        0xd4,
        0xc3,
        0xb2,
        0xa1,
        0x02,
        0x00,
        0x04,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0xff,
        0xff,
        0x00,
        0x00,
        0x01,
        0x00,
        0x00,
        0x00,
      ]);

      Uint8List record(List<int> payload) {
        final len = payload.length;
        final hdr = Uint8List(16);
        final bd = ByteData.sublistView(hdr);
        bd.setUint32(0, 1, Endian.little);
        bd.setUint32(4, 2, Endian.little);
        bd.setUint32(8, len, Endian.little);
        bd.setUint32(12, len, Endian.little);
        return PcapRecordCodec.concat(hdr, Uint8List.fromList(payload));
      }

      final r1 = record(<int>[1, 2, 3, 4]);
      final r2 = record(<int>[5, 6, 7]);
      final bytes = BytesBuilder(copy: false)
        ..add(global)
        ..add(r1)
        ..add(r2);
      await file.writeAsBytes(bytes.takeBytes());

      final raf = await file.open(mode: FileMode.read);
      try {
        final reader = PcapFileReader(raf);
        final globalRead = await reader.readGlobalHeader();
        final rec1 = await reader.readNextRecord();
        final rec2 = await reader.readNextRecord();
        final rec3 = await reader.readNextRecord();

        expect(globalRead.length, pcapGlobalHeaderLength);
        expect(rec1, isNotNull);
        expect(rec2, isNotNull);
        expect(rec3, isNull);
        expect(rec1!.length, 16 + 4);
        expect(rec2!.length, 16 + 3);
      } finally {
        await raf.close();
        await file.delete();
        await tmpDir.delete();
      }
    });
  });
}
