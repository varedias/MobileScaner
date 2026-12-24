// Ported from Capture
// (`Mid360_Pcap_Capture/lib/utils/pcap_record_codec.dart`).
// Attribution: Capture / zz_capture project. Adapted unchanged for PointTrail's
// self-contained fused acquisition module. Used to read back classic PCAP
// records (e.g. tests, archive verification).
import 'dart:io';
import 'dart:typed_data';

const int pcapGlobalHeaderLength = 24;
const int pcapRecordHeaderLength = 16;

class PcapRecordCodec {
  static Endian detectEndian(Uint8List globalHeader) {
    if (globalHeader.length < 4) {
      throw const FormatException('PCAP 全局头长度不足');
    }

    final b0 = globalHeader[0];
    final b1 = globalHeader[1];
    final b2 = globalHeader[2];
    final b3 = globalHeader[3];

    // a1 b2 c3 d4 / a1 b2 3c 4d
    if (b0 == 0xa1 && b1 == 0xb2) {
      return Endian.big;
    }
    // d4 c3 b2 a1 / 4d 3c b2 a1
    if (b2 == 0xb2 && b3 == 0xa1) {
      return Endian.little;
    }

    throw FormatException(
      '未知 PCAP 魔数: ${b0.toRadixString(16)} ${b1.toRadixString(16)} ${b2.toRadixString(16)} ${b3.toRadixString(16)}',
    );
  }

  static int readInclLen(Uint8List recordHeader, Endian endian) {
    if (recordHeader.length < pcapRecordHeaderLength) {
      throw const FormatException('PCAP 记录头长度不足');
    }
    final data = ByteData.sublistView(recordHeader);
    return data.getUint32(8, endian);
  }

  static Uint8List concat(Uint8List a, Uint8List b) {
    final out = Uint8List(a.length + b.length);
    out.setRange(0, a.length, a);
    out.setRange(a.length, out.length, b);
    return out;
  }
}

class PcapFileReader {
  final RandomAccessFile _reader;

  bool _globalRead = false;
  late Endian _endian;

  PcapFileReader(this._reader);

  Endian get endian => _endian;

  Future<Uint8List> readGlobalHeader() async {
    final bytes = await _reader.read(pcapGlobalHeaderLength);
    if (bytes.length != pcapGlobalHeaderLength) {
      throw const FormatException('文件不是有效 PCAP：缺少全局头');
    }
    final header = Uint8List.fromList(bytes);
    _endian = PcapRecordCodec.detectEndian(header);
    _globalRead = true;
    return header;
  }

  Future<Uint8List?> readNextRecord() async {
    if (!_globalRead) {
      throw StateError('必须先读取全局头');
    }

    final header = await _reader.read(pcapRecordHeaderLength);
    if (header.isEmpty) {
      return null;
    }
    if (header.length != pcapRecordHeaderLength) {
      throw const FormatException('PCAP 记录头不完整');
    }

    final inclLen = PcapRecordCodec.readInclLen(
      Uint8List.fromList(header),
      _endian,
    );
    if (inclLen < 0) {
      throw const FormatException('PCAP incl_len 非法');
    }

    final payload = await _reader.read(inclLen);
    if (payload.length != inclLen) {
      throw const FormatException('PCAP 记录体不完整');
    }

    return PcapRecordCodec.concat(
      Uint8List.fromList(header),
      Uint8List.fromList(payload),
    );
  }
}
