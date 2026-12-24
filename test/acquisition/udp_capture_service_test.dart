// Real-isolate, real-UDP-socket tests for [UdpCaptureService].
//
// No fixed ports are used: radar ports and loopback forward ports are picked
// dynamically from the OS ephemeral range, tests bind the forward listeners
// before starting the service, and every wait is bounded.
//
// Timing note: Capture resolves timestamps in *ingestion* order across the two
// radar sockets, so packets from the point socket and the IMU socket are not
// ordered relative to each other. These tests therefore phase their traffic
// per socket and sync on observable signals (stats events / forwarded
// datagrams) instead of assuming cross-socket arrival order.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/capture_acquisition.dart';
import 'package:pointtrail_flutter/acquisition/pcap_record_codec.dart';
import 'package:pointtrail_flutter/acquisition/udp_capture_service.dart';

/// Builds a synthetic Livox Mid-360 payload: the 36-byte header carries
/// [timestampNs] at offset 28 and `length` at offset 1; the bytes after the
/// header encode [marker] so every payload is unique and round-trippable.
Uint8List livoxPayload({
  required int timestampNs,
  required int marker,
  int length = 88,
  int timeType = 4,
}) {
  assert(length >= 36 && length <= 1400);
  final payload = Uint8List(length);
  final data = ByteData.sublistView(payload);
  payload[0] = 0; // version
  payload[11] = timeType;
  data.setUint16(1, length, Endian.little);
  data.setUint64(28, timestampNs, Endian.little);
  payload[36] = marker & 0xFF;
  payload[37] = (marker >> 8) & 0xFF;
  for (var i = 38; i < length; i++) {
    payload[i] = (marker + i * 31) & 0xFF;
  }
  return payload;
}

int markerOf(Uint8List payload) => payload[36] | (payload[37] << 8);

/// Reserves [count] distinct free UDP ports on anyIPv4, then releases them so
/// the service can bind them.
Future<List<int>> freeUdpPorts(int count) async {
  final sockets = <RawDatagramSocket>[];
  try {
    for (var i = 0; i < count; i++) {
      sockets.add(await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0));
    }
    return <int>[for (final socket in sockets) socket.port];
  } finally {
    for (final socket in sockets) {
      socket.close();
    }
  }
}

Future<void> waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 6),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'Timed out after ${timeout.inMilliseconds} ms waiting for '
        '${reason ?? 'condition'}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Waits until a throttled stats snapshot matching [predicate] has been
/// emitted and returns the last matching snapshot.
Future<CaptureStats> waitForStats(
  List<CaptureStats> events,
  bool Function(CaptureStats) predicate, {
  String? reason,
  Duration timeout = const Duration(seconds: 8),
}) async {
  await waitFor(() => events.any(predicate), reason: reason, timeout: timeout);
  return events.lastWhere(predicate);
}

/// Byte-for-byte comparison without matcher overhead (used for multi-MB tests).
void expectSameBytes(Uint8List actual, Uint8List expected, {String? reason}) {
  final label = reason ?? 'payload';
  expect(actual.length, expected.length, reason: '$label: length differs');
  for (var i = 0; i < expected.length; i++) {
    if (actual[i] != expected[i]) {
      fail(
        '$label: byte $i differs (actual ${actual[i]}, expected ${expected[i]})',
      );
    }
  }
}

void expectPayloads(List<Uint8List> actual, List<Uint8List> expected) {
  expect(
    actual.length,
    expected.length,
    reason: 'unexpected number of forwarded datagrams',
  );
  for (var i = 0; i < expected.length; i++) {
    expectSameBytes(
      actual[i],
      expected[i],
      reason: 'payload #$i differs from the datagram that was sent',
    );
  }
}

/// Sends one UDP datagram from the test. Loopback bursts on Windows can return
/// a short write (0 = WSAEWOULDBLOCK) while the receiver is still draining, so
/// retry until the OS accepted the whole datagram (bounded).
Future<void> sendDatagram(
  RawDatagramSocket sender,
  Uint8List payload,
  int port,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    final sent = sender.send(payload, InternetAddress.loopbackIPv4, port);
    if (sent == payload.length) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('test sender could not enqueue a ${payload.length}-byte datagram');
}

Future<void> sendPaced(
  RawDatagramSocket sender,
  Uint8List payload,
  int port, {
  Duration gap = const Duration(milliseconds: 8),
}) async {
  await sendDatagram(sender, payload, port);
  await Future<void>.delayed(gap);
}

/// Loopback UDP listener standing in for Java's `LiveIngestReceiver`.
class ForwardListener {
  ForwardListener._(this.socket) {
    _subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) {
        return;
      }
      while (true) {
        final datagram = socket.receive();
        if (datagram == null) {
          break;
        }
        payloads.add(datagram.data);
        sourcePorts.add(datagram.port);
      }
    });
  }

  static Future<ForwardListener> bind() async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      reuseAddress: true,
    );
    return ForwardListener._(socket);
  }

  final RawDatagramSocket socket;
  final List<Uint8List> payloads = <Uint8List>[];
  final List<int> sourcePorts = <int>[];
  late final StreamSubscription<RawSocketEvent> _subscription;

  int get port => socket.port;

  Future<void> close() async {
    await _subscription.cancel();
    socket.close();
  }
}

/// Binds a loopback listener whose port is not in [taken] (and adds it).
Future<ForwardListener> bindListenerAvoiding(Set<int> taken) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    final listener = await ForwardListener.bind();
    if (!taken.contains(listener.port)) {
      taken.add(listener.port);
      return listener;
    }
    await listener.close();
  }
  throw StateError('could not allocate a loopback forward port');
}

/// All non-loopback IPv4 addresses of this host (what the isolate may pick as
/// the PCAP destination IP), plus the 0.0.0.0 fallback.
Future<Set<String>> localIpv4Candidates() async {
  final result = <String>{'0.0.0.0'};
  try {
    for (final interface in await NetworkInterface.list()) {
      for (final address in interface.addresses) {
        if (address.type == InternetAddressType.IPv4 && !address.isLoopback) {
          result.add(address.address);
        }
      }
    }
  } catch (_) {
    // Fall back to 0.0.0.0 only.
  }
  return result;
}

class PcapRecord {
  PcapRecord(this.tsSeconds, this.tsMicros, this.rawPacket);

  final int tsSeconds;
  final int tsMicros;
  final Uint8List rawPacket;

  int get timestampMicros => tsSeconds * 1000000 + tsMicros;

  ByteData get _ip => ByteData.sublistView(rawPacket);

  int get ipVersionAndIhl => rawPacket[0];
  int get ipTotalLength => _ip.getUint16(2, Endian.big);
  int get ipProtocol => rawPacket[9];
  int get ipChecksum => _ip.getUint16(10, Endian.big);
  String get srcIp => rawPacket.sublist(12, 16).join('.');
  String get dstIp => rawPacket.sublist(16, 20).join('.');

  int get udpSrcPort => _ip.getUint16(20, Endian.big);
  int get udpDstPort => _ip.getUint16(22, Endian.big);
  int get udpLength => _ip.getUint16(24, Endian.big);
  int get udpChecksum => _ip.getUint16(26, Endian.big);

  /// Raw UDP payload carried by this record (IP/UDP headers stripped).
  Uint8List get payload => Uint8List.sublistView(rawPacket, 28);
}

/// Parses and validates the classic little-endian PCAP written by `saveArchive`:
/// 24-byte global header (magic 0xa1b2c3d4, v2.4, snaplen 65535, linktype 101)
/// followed by 16-byte record headers + raw-IP frames, with no trailing bytes.
List<PcapRecord> parseCapturePcap(Uint8List bytes) {
  expect(bytes.length, greaterThanOrEqualTo(24));
  final data = ByteData.sublistView(bytes);
  expect(data.getUint32(0, Endian.little), 0xa1b2c3d4, reason: 'PCAP magic');
  expect(
    bytes.sublist(0, 4),
    orderedEquals(<int>[0xd4, 0xc3, 0xb2, 0xa1]),
    reason: 'little-endian classic PCAP magic on disk',
  );
  expect(data.getUint16(4, Endian.little), 2, reason: 'version major');
  expect(data.getUint16(6, Endian.little), 4, reason: 'version minor');
  expect(data.getInt32(8, Endian.little), 0, reason: 'thiszone');
  expect(data.getUint32(12, Endian.little), 0, reason: 'sigfigs');
  expect(data.getUint32(16, Endian.little), 65535, reason: 'snaplen');
  expect(data.getUint32(20, Endian.little), 101, reason: 'linktype raw IP');

  final records = <PcapRecord>[];
  var offset = 24;
  while (offset < bytes.length) {
    expect(
      offset + 16,
      lessThanOrEqualTo(bytes.length),
      reason: 'truncated PCAP record header at offset $offset',
    );
    final tsSeconds = data.getUint32(offset, Endian.little);
    final tsMicros = data.getUint32(offset + 4, Endian.little);
    final inclLen = data.getUint32(offset + 8, Endian.little);
    final origLen = data.getUint32(offset + 12, Endian.little);
    offset += 16;
    expect(inclLen, origLen, reason: 'incl_len must equal orig_len');
    expect(
      offset + inclLen,
      lessThanOrEqualTo(bytes.length),
      reason: 'truncated PCAP record body at offset $offset',
    );
    final rawPacket = Uint8List.sublistView(bytes, offset, offset + inclLen);
    offset += inclLen;
    records.add(PcapRecord(tsSeconds, tsMicros, rawPacket));
  }
  expect(offset, bytes.length, reason: 'no trailing bytes after last record');
  return records;
}

/// Validates the raw IPv4/UDP framing of one PCAP record and returns its UDP
/// payload. `rawPacket` must be IP(20) + UDP(8) + payload.
Uint8List validateRawIpUdpRecord(
  PcapRecord record, {
  required int payloadLength,
}) {
  final raw = record.rawPacket;
  expect(raw.length, 28 + payloadLength);
  expect(record.ipVersionAndIhl, 0x45, reason: 'IPv4, IHL 5');
  expect(record.ipTotalLength, raw.length, reason: 'IP total length');
  expect(record.ipProtocol, 17, reason: 'UDP protocol');
  expect(record.udpLength, 8 + payloadLength, reason: 'UDP length');
  expect(record.udpChecksum, 0, reason: 'UDP checksum left unset (optional)');

  // The IP header checksum must verify to 0xFFFF when folded.
  var sum = 0;
  for (var i = 0; i < 20; i += 2) {
    sum += ByteData.sublistView(raw, i, i + 2).getUint16(0, Endian.big);
  }
  while (sum > 0xFFFF) {
    sum = (sum & 0xFFFF) + (sum >> 16);
  }
  expect(sum, 0xFFFF, reason: 'IPv4 header checksum');

  return Uint8List.sublistView(raw, 28);
}

/// Asserts every record's framing/ports/payload, returning nothing. Used for
/// the small archive tests and sampled in the multi-megabyte test.
void validateArchiveRecord({
  required PcapRecord record,
  required Uint8List expectedPayload,
  required int expectedSrcPort,
  required int expectedDstPort,
  required Set<String> dstIpCandidates,
}) {
  final payload = validateRawIpUdpRecord(
    record,
    payloadLength: expectedPayload.length,
  );
  expectSameBytes(payload, expectedPayload, reason: 'PCAP payload round-trip');
  expect(record.udpDstPort, expectedDstPort, reason: 'UDP destination port');
  expect(record.udpSrcPort, expectedSrcPort, reason: 'UDP source port');
  expect(record.srcIp, '127.0.0.1', reason: 'UDP source IP');
  expect(
    dstIpCandidates,
    contains(record.dstIp),
    reason: 'destination IP should be a local IPv4 address',
  );
}

void main() {
  group('UdpCaptureService', () {
    test(
      'saveArchive writes classic raw-IP PCAP with ordered records, raw payload round-trip and final stats',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final pointPort = radarPorts[0];
        final imuPort = radarPorts[1];

        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_archive_test_',
        );
        final archivePath = '${tmpDir.path}${Platform.pathSeparator}capture.zz';
        final service = UdpCaptureService();
        final statsEvents = <CaptureStats>[];
        final errors = <String>[];
        final statsSub = service.statsStream.listen(statsEvents.add);
        final errorSub = service.errorStream.listen(errors.add);
        addTearDown(() async {
          await statsSub.cancel();
          await errorSub.cancel();
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        await service.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.saveArchive,
            archivePath: archivePath,
            pointPort: pointPort,
            imuPort: imuPort,
            flushInterval: const Duration(milliseconds: 60),
          ),
        );

        final pointSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final imuSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() {
          pointSender.close();
          imuSender.close();
        });

        const baseUs = 10000000; // 10 s on the sensor clock
        int ns(int micros) => micros * 1000;

        // Warm-up, IMU socket only (one socket => FIFO, so the phase is
        // deterministic):
        //  I0 raw +0          -> fallback L0 (pre-roll)
        //  I1 raw +1 ms       -> locks the sensor clock (pre-roll, L0+1)
        //  I2 raw +2.001 s    -> first packet >= 2 s after alignment start:
        //                        opens the degraded cutoff at its own timestamp
        //  I3..I6             -> later IMU packets; I6 advances maxObserved so
        //                        I2..I5 are released and counted while running.
        final i0 = livoxPayload(timestampNs: ns(baseUs + 0), marker: 1);
        final i1 = livoxPayload(timestampNs: ns(baseUs + 1000), marker: 2);
        final i2 = livoxPayload(timestampNs: ns(baseUs + 2001000), marker: 3);
        final i3 = livoxPayload(timestampNs: ns(baseUs + 2100000), marker: 4);
        final i4 = livoxPayload(
          timestampNs: ns(baseUs + 2100500),
          marker: 5,
          length: 60,
        );
        final i5 = livoxPayload(timestampNs: ns(baseUs + 2180000), marker: 6);
        final i6 = livoxPayload(timestampNs: ns(baseUs + 2280000), marker: 7);

        for (final payload in <Uint8List>[i0, i1, i2, i3, i4, i5, i6]) {
          await sendPaced(imuSender, payload, imuPort);
        }
        // imuPackets == 4 means I2, I3, I4, I5 were released, which requires
        // I6 to have been processed: the cutoff is fixed at I2 and the heap
        // now holds only I6 (L0 + 2,279,001 us).
        await waitForStats(
          statsEvents,
          (s) => s.pointPackets == 0 && s.imuPackets == 4,
          reason: 'IMU warm-up records released while I6 is held by the window',
        );

        // Point phase, sent only after the cutoff is established. All three
        // packets are accepted regardless of the (single-socket, FIFO) order.
        final p0 = livoxPayload(
          timestampNs: ns(baseUs + 2300000),
          marker: 8,
          length: 1380,
        );
        final p1 = livoxPayload(
          timestampNs: ns(baseUs + 2301000),
          marker: 9,
          length: 60,
        );
        final p2 = livoxPayload(
          timestampNs: ns(baseUs + 2302000),
          marker: 10,
          length: 1380,
        );
        for (final payload in <Uint8List>[p0, p1, p2]) {
          await sendPaced(pointSender, payload, pointPort);
        }

        // maxObserved is P2's timestamp; I6, P0, P1 and P2 are all inside its
        // 80 ms window, so archive mode (Capture cadence) must not have
        // released any of them yet. stop() has to force-flush them.
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(statsEvents, isNotEmpty);
        expect(
          statsEvents.every((s) => s.pointPackets == 0 && s.imuPackets <= 4),
          isTrue,
          reason: 'held records stay buffered until stop()',
        );

        final finalStats = await service.stop();

        // Expected ordered output (deterministic timestamps):
        //  I2 L0+2,000,001 | I3 +99,000 | I4 +99,500 | I5 +179,000
        //  I6 +279,000 | P0 +299,000 | P1 +300,000 | P2 +301,000
        final expectedPayloads = <Uint8List>[i2, i3, i4, i5, i6, p0, p1, p2];
        final expectedMarkers = <int>[3, 4, 5, 6, 7, 8, 9, 10];
        final expectedDstPorts = <int>[
          imuPort,
          imuPort,
          imuPort,
          imuPort,
          imuPort,
          pointPort,
          pointPort,
          pointPort,
        ];
        final expectedSrcPorts = <int>[
          imuSender.port,
          imuSender.port,
          imuSender.port,
          imuSender.port,
          imuSender.port,
          pointSender.port,
          pointSender.port,
          pointSender.port,
        ];
        const expectedOffsetsUs = <int>[
          0,
          99000,
          99500,
          179000,
          279000,
          299000,
          300000,
          301000,
        ];

        expect(finalStats.pointPackets, 3);
        expect(finalStats.imuPackets, 5);
        expect(finalStats.droppedPackets, 0);
        expect(
          finalStats.pointBytes,
          p0.length + p1.length + p2.length,
          reason: 'bytes = raw payload bytes of written point records',
        );
        expect(
          finalStats.imuBytes,
          i2.length + i3.length + i4.length + i5.length + i6.length,
          reason: 'bytes = raw payload bytes of written IMU records',
        );
        expect(
          finalStats.totalPackets,
          8,
          reason: 'I0 and I1 are pre-roll and must not be counted',
        );

        final fileBytes = await File(archivePath).readAsBytes();
        final records = parseCapturePcap(fileBytes);

        expect(records.length, 8);
        expect(records.length, finalStats.totalPackets);

        final candidates = await localIpv4Candidates();
        for (var i = 0; i < records.length; i++) {
          final record = records[i];
          final expected = expectedPayloads[i];

          expect(
            record.timestampMicros - records[0].timestampMicros,
            expectedOffsetsUs[i],
            reason: 'ordered resolved timestamp offset of record #$i',
          );
          expect(record.tsMicros, inInclusiveRange(0, 999999));

          final payload = validateRawIpUdpRecord(
            record,
            payloadLength: expected.length,
          );
          expect(
            markerOf(payload),
            expectedMarkers[i],
            reason: 'record #$i must carry the expected payload',
          );
          expectSameBytes(payload, expected, reason: 'record #$i raw payload');
          expect(record.udpDstPort, expectedDstPorts[i]);
          expect(record.udpSrcPort, expectedSrcPorts[i]);
          expect(record.srcIp, '127.0.0.1');
          expect(
            candidates,
            contains(record.dstIp),
            reason: 'destination IP should be a local IPv4 address',
          );
        }

        // Strictly increasing timestamps in heap order.
        for (var i = 1; i < records.length; i++) {
          expect(
            records[i].timestampMicros,
            greaterThan(records[i - 1].timestampMicros),
          );
        }

        // bytes in stats == sum of raw payload bytes actually written.
        final payloadBytesWritten = records.fold<int>(
          0,
          (sum, record) => sum + record.payload.length,
        );
        expect(payloadBytesWritten, finalStats.totalBytes);

        // 24-byte global header + 16-byte record header + raw IP packet.
        expect(
          fileBytes.length,
          24 +
              records.fold<int>(
                0,
                (sum, record) => sum + 16 + record.rawPacket.length,
              ),
        );

        expect(errors, isEmpty, reason: 'no fatal errors during archive run');

        // On Windows a still-open handle would make this delete fail, proving
        // stop() flushed, closed and released the .zz before returning.
        await tmpDir.delete(recursive: true);
        expect(await tmpDir.exists(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'saveArchive keeps writing across many stats ticks for a multi-second, multi-megabyte burst without sink errors',
      () async {
        // Regression for the archive sink failures seen on the emulator:
        //  (1) IOSink "StreamSink is bound to a stream" when a periodic flush
        //      raced with add(), and
        //  (2) IOSink silently dropping the tail of a large recording at final
        //      flush/close (52.4 MB on disk vs 66.8 MB counted).
        // ~9,000 mixed-size records (~7.7 MB) over ~7 s, i.e. dozens of stats
        // ticks and several 1 MB RandomAccessFile pump writes; the last records
        // are held by the 80 ms window and must survive the final flush/close.
        const iterations = 3000; // 2 point + 1 IMU packet per iteration
        final radarPorts = await freeUdpPorts(2);
        final pointPort = radarPorts[0];
        final imuPort = radarPorts[1];

        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_archive_big_test_',
        );
        final archivePath = '${tmpDir.path}${Platform.pathSeparator}big.zz';
        final service = UdpCaptureService();
        final statsEvents = <CaptureStats>[];
        final errors = <String>[];
        final statsSub = service.statsStream.listen(statsEvents.add);
        final errorSub = service.errorStream.listen(errors.add);
        addTearDown(() async {
          await statsSub.cancel();
          await errorSub.cancel();
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        await service.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.saveArchive,
            archivePath: archivePath,
            pointPort: pointPort,
            imuPort: imuPort,
            flushInterval: const Duration(milliseconds: 100),
          ),
        );

        final pointSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final imuSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() {
          pointSender.close();
          imuSender.close();
        });

        const baseUs = 10000000;
        int ns(int micros) => micros * 1000;

        // Warm-up on the IMU socket only: w2 opens the 2 s fallback cutoff,
        // w3/w4 are later IMU packets that must appear before the bulk.
        final w0 = livoxPayload(timestampNs: ns(baseUs + 0), marker: 1);
        final w1 = livoxPayload(timestampNs: ns(baseUs + 1000), marker: 2);
        final w2 = livoxPayload(timestampNs: ns(baseUs + 2001000), marker: 3);
        final w3 = livoxPayload(timestampNs: ns(baseUs + 2100000), marker: 4);
        final w4 = livoxPayload(timestampNs: ns(baseUs + 2100500), marker: 5);
        for (final payload in <Uint8List>[w0, w1, w2, w3, w4]) {
          await sendPaced(imuSender, payload, imuPort);
        }
        // imuPackets == 1 means w2 was released, so the cutoff is fixed at
        // w2's timestamp; w3/w4 and every later packet are accepted.
        await waitForStats(
          statsEvents,
          (s) => s.pointPackets == 0 && s.imuPackets == 1,
          reason: 'IMU warm-up cutoff established',
        );

        final pointExpected = <Uint8List>[];
        final imuBulkExpected = <Uint8List>[];
        final burstWatch = Stopwatch()..start();
        for (var k = 0; k < iterations; k++) {
          final tsUs = baseUs + 2200000 + k * 1000;
          // Mixed sizes: near-MTU point packets, variable mid-size point
          // packets (900..1300 B) and short IMU packets (64..88 B).
          final pA = livoxPayload(
            timestampNs: ns(tsUs),
            marker: 10000 + k,
            length: 1380,
          );
          final pB = livoxPayload(
            timestampNs: ns(tsUs + 400),
            marker: 20000 + k,
            length: 900 + (k % 5) * 100,
          );
          final im = livoxPayload(
            timestampNs: ns(tsUs + 800),
            marker: 30000 + k,
            length: 64 + (k % 3) * 12,
          );
          pointExpected
            ..add(pA)
            ..add(pB);
          imuBulkExpected.add(im);
          await sendDatagram(pointSender, pA, pointPort);
          await sendDatagram(pointSender, pB, pointPort);
          await sendDatagram(imuSender, im, imuPort);
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        burstWatch.stop();
        expect(
          burstWatch.elapsedMilliseconds,
          greaterThan(1500),
          reason: 'burst must span many 100 ms stats ticks',
        );

        // Wait until the running capture has flushed most of the burst (the
        // tail stays inside the 80 ms reorder window), across multiple ticks.
        await waitForStats(
          statsEvents,
          (s) => s.pointPackets >= 1500,
          reason: 'bulk point records flushed over multiple stats ticks',
        );
        final positiveTicks = statsEvents
            .where((s) => s.totalPackets > 0)
            .length;
        expect(
          positiveTicks,
          greaterThanOrEqualTo(3),
          reason: 'archive must keep writing across many stats ticks',
        );
        expect(
          statsEvents.every((s) => s.droppedPackets == 0),
          isTrue,
          reason: 'no records dropped during continuous archive writing',
        );
        expect(
          errors,
          isEmpty,
          reason:
              'no StreamSink/concurrent-flush error while writing ~7.7 MB over many stats ticks',
        );
        expect(await File(archivePath).exists(), isTrue);

        final finalStats = await service.stop();
        expect(errors, isEmpty, reason: 'stop() must not surface sink errors');

        final expectedPointBytes = pointExpected.fold<int>(
          0,
          (sum, payload) => sum + payload.length,
        );
        final expectedImuPayloads = <Uint8List>[w2, w3, w4, ...imuBulkExpected];
        final expectedImuBytes = expectedImuPayloads.fold<int>(
          0,
          (sum, payload) => sum + payload.length,
        );

        expect(finalStats.pointPackets, iterations * 2);
        expect(finalStats.imuPackets, iterations + 3);
        expect(finalStats.totalPackets, iterations * 3 + 3);
        expect(finalStats.pointBytes, expectedPointBytes);
        expect(finalStats.imuBytes, expectedImuBytes);
        expect(finalStats.droppedPackets, 0);

        final fileBytes = await File(archivePath).readAsBytes();
        final records = parseCapturePcap(fileBytes);
        expect(
          records.length,
          finalStats.totalPackets,
          reason: 'every record written to the .zz must be counted in stats',
        );

        // Heap order => strictly increasing resolved timestamps.
        for (var i = 1; i < records.length; i++) {
          expect(
            records[i].timestampMicros,
            greaterThan(records[i - 1].timestampMicros),
            reason: 'record #$i timestamp must increase',
          );
        }

        // Split by stream: relative order inside each stream is deterministic
        // (single socket FIFO), even though point and IMU may interleave.
        final pointRecords = <PcapRecord>[];
        final imuRecords = <PcapRecord>[];
        for (final record in records) {
          if (record.udpDstPort == pointPort) {
            pointRecords.add(record);
          } else if (record.udpDstPort == imuPort) {
            imuRecords.add(record);
          } else {
            fail('unexpected UDP destination port ${record.udpDstPort}');
          }
        }
        expect(pointRecords.length, pointExpected.length);
        expect(imuRecords.length, expectedImuPayloads.length);

        // Full raw-payload round-trip for every record in both streams.
        for (var i = 0; i < pointRecords.length; i++) {
          final expected = pointExpected[i];
          final payload = Uint8List.sublistView(pointRecords[i].rawPacket, 28);
          expectSameBytes(payload, expected, reason: 'point record #$i');
          expect(pointRecords[i].udpSrcPort, pointSender.port);
        }
        for (var i = 0; i < imuRecords.length; i++) {
          final expected = expectedImuPayloads[i];
          final payload = Uint8List.sublistView(imuRecords[i].rawPacket, 28);
          expectSameBytes(payload, expected, reason: 'IMU record #$i');
          expect(imuRecords[i].udpSrcPort, imuSender.port);
        }

        // IP/UDP framing, checksum, ports and addresses on sampled records.
        final candidates = await localIpv4Candidates();
        final sampleIndices = <int>{
          0,
          1,
          2,
          3,
          4,
          5,
          6,
          records.length ~/ 2,
          records.length - 3,
          records.length - 2,
          records.length - 1,
        };
        for (final index in sampleIndices) {
          final record = records[index];
          final expected = record.udpDstPort == pointPort
              ? pointExpected[pointRecords.indexOf(record)]
              : expectedImuPayloads[imuRecords.indexOf(record)];
          validateArchiveRecord(
            record: record,
            expectedPayload: expected,
            expectedSrcPort: record.udpDstPort == pointPort
                ? pointSender.port
                : imuSender.port,
            expectedDstPort: record.udpDstPort,
            dstIpCandidates: candidates,
          );
        }

        // bytes in stats == raw payload bytes actually on disk.
        final payloadBytesWritten = records.fold<int>(
          0,
          (sum, record) => sum + record.payload.length,
        );
        expect(payloadBytesWritten, finalStats.totalBytes);
        expect(
          fileBytes.length,
          24 +
              records.fold<int>(
                0,
                (sum, record) => sum + 16 + record.rawPacket.length,
              ),
        );

        // The archive is complete and closed: temp dir removal succeeds.
        await tmpDir.delete(recursive: true);
        expect(await tmpDir.exists(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'liveMapping forwards raw payloads to the matching loopback ports in order, once, and flushes the last packets on stop',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final pointPort = radarPorts[0];
        final imuPort = radarPorts[1];

        final taken = <int>{pointPort, imuPort};
        final pointListener = await bindListenerAvoiding(taken);
        final imuListener = await bindListenerAvoiding(taken);
        addTearDown(() async {
          await pointListener.close();
          await imuListener.close();
        });

        final tmpDir = await Directory.systemTemp.createTemp('acq_live_test_');
        final archivePath =
            '${tmpDir.path}${Platform.pathSeparator}must_not_exist.zz';
        final service = UdpCaptureService();
        final statsEvents = <CaptureStats>[];
        final errors = <String>[];
        final statsSub = service.statsStream.listen(statsEvents.add);
        final errorSub = service.errorStream.listen(errors.add);
        addTearDown(() async {
          await statsSub.cancel();
          await errorSub.cancel();
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        await service.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.liveMapping,
            // Ignored in liveMapping mode: must neither be required nor created.
            archivePath: archivePath,
            pointPort: pointPort,
            imuPort: imuPort,
            forwardPointPort: pointListener.port,
            forwardImuPort: imuListener.port,
            flushInterval: const Duration(milliseconds: 60),
          ),
        );
        await waitFor(
          () => statsEvents.isNotEmpty,
          reason: 'throttled stats while running',
        );

        final pointSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final imuSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() {
          pointSender.close();
          imuSender.close();
        });

        const baseUs = 10000000;
        int ns(int micros) => micros * 1000;

        // Phase 1 — point stream only (one socket, FIFO, deterministic).
        //  P0 raw +0        -> fallback L0 (pre-roll)
        //  P1 raw +1 ms     -> locks the sensor clock (pre-roll, L0+1)
        //  P2 raw +2.001 s  -> first packet >= 2 s after alignment start:
        //                      opens the fallback cutoff at L0+2,000,001
        //  P3 raw +2.1 s    -> L0+2,099,001; advances maxObserved so P2 leaves
        //                      the 80 ms window while P3 itself is held
        final p0 = livoxPayload(timestampNs: ns(baseUs + 0), marker: 1);
        final p1 = livoxPayload(timestampNs: ns(baseUs + 1000), marker: 2);
        final p2 = livoxPayload(timestampNs: ns(baseUs + 2001000), marker: 3);
        final p3 = livoxPayload(timestampNs: ns(baseUs + 2100000), marker: 4);
        for (final payload in <Uint8List>[p0, p1, p2, p3]) {
          await sendPaced(pointSender, payload, pointPort);
        }
        await waitFor(
          () => pointListener.payloads.isNotEmpty,
          reason: 'P2 forwarded once P3 advanced maxObserved (2 s fallback)',
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(
          pointListener.payloads.map(markerOf).toList(),
          <int>[3],
          reason:
              'only P2 is past the point-only alignment cutoff; P3 is still held by the 80 ms window',
        );
        expect(imuListener.payloads, isEmpty);

        // Phase 2 — IMU batch, sent only after P2 was received (which proves
        // P3 was processed, so the cutoff is fixed and the heap holds only P3).
        //  I0..I2 -> L0+2,199,001 .. L0+2,200,001
        //  I3     -> L0+2,399,001; advances maxObserved enough to release
        //            P3 and I0..I2, while I3 itself stays held.
        final i0 = livoxPayload(
          timestampNs: ns(baseUs + 2200000),
          marker: 5,
          length: 60,
        );
        final i1 = livoxPayload(timestampNs: ns(baseUs + 2200500), marker: 6);
        final i2 = livoxPayload(timestampNs: ns(baseUs + 2201000), marker: 7);
        final i3 = livoxPayload(timestampNs: ns(baseUs + 2400000), marker: 8);
        for (final payload in <Uint8List>[i0, i1, i2, i3]) {
          await sendPaced(imuSender, payload, imuPort);
        }
        await waitFor(
          () =>
              pointListener.payloads.length >= 2 &&
              imuListener.payloads.length >= 3,
          reason: 'P3 and I0..I2 released after I3 advanced maxObserved',
        );
        await waitForStats(
          statsEvents,
          (s) => s.pointPackets == 2 && s.imuPackets == 3,
          reason: 'stats tick reflecting P2,P3 and I0..I2',
        );
        expect(pointListener.payloads.map(markerOf).toList(), <int>[3, 4]);
        expect(imuListener.payloads.map(markerOf).toList(), <int>[5, 6, 7]);

        // Phase 3 — P4 (L0+2,399,501) and the already-held I3 (L0+2,399,001)
        // both sit inside the 80 ms window of maxObserved and must stay held
        // until stop() force-flushes the heap.
        final p4 = livoxPayload(
          timestampNs: ns(baseUs + 2400500),
          marker: 9,
          length: 1380,
        );
        await sendPaced(pointSender, p4, pointPort);
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(
          pointListener.payloads.map(markerOf).toList(),
          <int>[3, 4],
          reason: 'P4 is still held inside the reorder window',
        );
        expect(
          imuListener.payloads.map(markerOf).toList(),
          <int>[5, 6, 7],
          reason: 'I3 is still held inside the reorder window',
        );
        expect(
          statsEvents.every((s) => s.pointPackets <= 2 && s.imuPackets <= 3),
          isTrue,
          reason: 'held packets must not be counted as forwarded',
        );
        expect(statsEvents.last.pointPackets, 2);
        expect(statsEvents.last.imuPackets, 3);

        // stop() must force-drain the ingest queue / force-flush the heap so
        // the last ordered packets (I3 then P4) still reach the engine.
        final finalStats = await service.stop();

        await waitFor(
          () => pointListener.payloads.length >= 3,
          reason:
              'P4 forwarded by stop() [stats p=${finalStats.pointPackets} '
              'i=${finalStats.imuPackets} dropped=${finalStats.droppedPackets}; '
              'pointGot=${pointListener.payloads.map(markerOf).toList()}; '
              'errors=$errors]',
        );
        await waitFor(
          () => imuListener.payloads.length >= 4,
          reason:
              'I3 forwarded by stop() [stats p=${finalStats.pointPackets} '
              'i=${finalStats.imuPackets} dropped=${finalStats.droppedPackets}; '
              'imuGot=${imuListener.payloads.map(markerOf).toList()}; '
              'errors=$errors]',
        );

        expectPayloads(pointListener.payloads, <Uint8List>[p2, p3, p4]);
        expectPayloads(imuListener.payloads, <Uint8List>[i0, i1, i2, i3]);
        expect(
          pointListener.payloads.map(markerOf).toList(),
          <int>[3, 4, 9],
          reason:
              'point packets forwarded exactly once, in order (P0/P1 pre-roll)',
        );
        expect(
          imuListener.payloads.map(markerOf).toList(),
          <int>[5, 6, 7, 8],
          reason: 'IMU packets forwarded exactly once, in order',
        );

        expect(finalStats.pointPackets, 3);
        expect(finalStats.imuPackets, 4);
        expect(finalStats.pointBytes, p2.length + p3.length + p4.length);
        expect(
          finalStats.imuBytes,
          i0.length + i1.length + i2.length + i3.length,
        );
        expect(finalStats.droppedPackets, 0);
        expect(finalStats.totalPackets, 7);

        expect(errors, isEmpty, reason: 'no fatal errors during live run');
        expect(
          await File(archivePath).exists(),
          isFalse,
          reason: 'liveMapping must not create a PCAP file',
        );
        // Nothing else was written into the temp directory either.
        expect(await tmpDir.list().toList(), isEmpty);

        // The final stats are returned by stop(); no stats event is pushed
        // after stop() returned.
        final statsCountAtStop = statsEvents.length;
        await Future<void>.delayed(const Duration(milliseconds: 160));
        expect(
          statsEvents.length,
          statsCountAtStop,
          reason: 'statsStream is not pushed after stop() returned',
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'liveMapping degrades alignment after 2 s when only the point stream is present',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final pointPort = radarPorts[0];
        final imuPort = radarPorts[1];

        final taken = <int>{pointPort, imuPort};
        final pointListener = await bindListenerAvoiding(taken);
        final imuListener = await bindListenerAvoiding(taken);
        addTearDown(() async {
          await pointListener.close();
          await imuListener.close();
        });

        final service = UdpCaptureService();
        final errors = <String>[];
        final errorSub = service.errorStream.listen(errors.add);
        addTearDown(() async {
          await errorSub.cancel();
          await service.dispose();
        });

        await service.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.liveMapping,
            // archivePath is optional (and ignored) in liveMapping mode.
            pointPort: pointPort,
            imuPort: imuPort,
            forwardPointPort: pointListener.port,
            forwardImuPort: imuListener.port,
            flushInterval: const Duration(milliseconds: 60),
          ),
        );
        await service.statsStream.first.timeout(const Duration(seconds: 3));

        final pointSender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(pointSender.close);

        const baseUs = 10000000;
        int ns(int micros) => micros * 1000;

        // Only point packets. P0/P1 are inside the 2 s alignment grace period
        // (no IMU ever arrives); P2 is the first packet whose resolved
        // timestamp is >= 2 s after alignment start, which triggers the
        // degraded cutoff and is itself included. P3 follows 1 ms later.
        final p0 = livoxPayload(timestampNs: ns(baseUs + 0), marker: 1);
        final p1 = livoxPayload(timestampNs: ns(baseUs + 1000), marker: 2);
        final p2 = livoxPayload(timestampNs: ns(baseUs + 2001000), marker: 3);
        final p3 = livoxPayload(timestampNs: ns(baseUs + 2002000), marker: 4);

        for (final payload in <Uint8List>[p0, p1, p2, p3]) {
          await sendPaced(pointSender, payload, pointPort);
        }

        // P2/P3 are within 80 ms of maxObserved, so they are still held; the
        // pre-roll P0/P1 must never show up.
        await Future<void>.delayed(const Duration(milliseconds: 160));
        expect(
          pointListener.payloads,
          isEmpty,
          reason: 'pre-roll dropped; P2/P3 are still inside the reorder window',
        );
        expect(imuListener.payloads, isEmpty);

        final finalStats = await service.stop();
        await waitFor(
          () => pointListener.payloads.length >= 2,
          reason:
              'P2 and P3 forwarded by stop() [stats p=${finalStats.pointPackets} '
              'i=${finalStats.imuPackets} dropped=${finalStats.droppedPackets} '
              'bytes=${finalStats.pointBytes}; got=${pointListener.payloads.map(markerOf).toList()}; '
              'errors=$errors]',
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expectPayloads(pointListener.payloads, <Uint8List>[p2, p3]);
        expect(
          pointListener.payloads.map(markerOf).toList(),
          <int>[3, 4],
          reason: 'only packets at/after the 2 s fallback cutoff are forwarded',
        );
        expect(imuListener.payloads, isEmpty);
        expect(finalStats.pointPackets, 2);
        expect(finalStats.imuPackets, 0);
        expect(finalStats.pointBytes, p2.length + p3.length);
        expect(finalStats.droppedPackets, 0);
        expect(errors, isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'rejects invalid configurations with ArgumentError before spawning',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_validation_test_',
        );
        final unusedArchive =
            '${tmpDir.path}${Platform.pathSeparator}unused.zz';
        const pointPort = 45101;
        const imuPort = 45102;
        const fwdPoint = 45111;
        const fwdImu = 45112;

        final invalid = <(String, CaptureStartConfig)>[
          (
            'saveArchive without archivePath',
            const CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              pointPort: pointPort,
              imuPort: imuPort,
            ),
          ),
          (
            'saveArchive with blank archivePath',
            const CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: '   ',
              pointPort: pointPort,
              imuPort: imuPort,
            ),
          ),
          (
            'saveArchive with equal radar ports',
            CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: unusedArchive,
              pointPort: pointPort,
              imuPort: pointPort,
            ),
          ),
          (
            'saveArchive with pointPort 0',
            CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: unusedArchive,
              pointPort: 0,
              imuPort: imuPort,
            ),
          ),
          (
            'saveArchive with imuPort 70000',
            CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: unusedArchive,
              pointPort: pointPort,
              imuPort: 70000,
            ),
          ),
          (
            'saveArchive with zero flushInterval',
            CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: unusedArchive,
              pointPort: pointPort,
              imuPort: imuPort,
              flushInterval: Duration.zero,
            ),
          ),
          (
            'saveArchive with negative receiveBufferBytes',
            CaptureStartConfig(
              mode: CaptureOutputMode.saveArchive,
              archivePath: unusedArchive,
              pointPort: pointPort,
              imuPort: imuPort,
              receiveBufferBytes: -1,
            ),
          ),
          (
            'liveMapping with forwardPointPort 0',
            const CaptureStartConfig(
              mode: CaptureOutputMode.liveMapping,
              pointPort: pointPort,
              imuPort: imuPort,
              forwardPointPort: 0,
              forwardImuPort: fwdImu,
            ),
          ),
          (
            'liveMapping with forwardImuPort 70000',
            const CaptureStartConfig(
              mode: CaptureOutputMode.liveMapping,
              pointPort: pointPort,
              imuPort: imuPort,
              forwardPointPort: fwdPoint,
              forwardImuPort: 70000,
            ),
          ),
          (
            'liveMapping with equal forward ports',
            const CaptureStartConfig(
              mode: CaptureOutputMode.liveMapping,
              pointPort: pointPort,
              imuPort: imuPort,
              forwardPointPort: fwdPoint,
              forwardImuPort: fwdPoint,
            ),
          ),
          (
            'liveMapping with forwardPointPort equal to pointPort',
            const CaptureStartConfig(
              mode: CaptureOutputMode.liveMapping,
              pointPort: pointPort,
              imuPort: imuPort,
              forwardPointPort: pointPort,
              forwardImuPort: fwdImu,
            ),
          ),
          (
            'liveMapping with forwardImuPort equal to imuPort',
            const CaptureStartConfig(
              mode: CaptureOutputMode.liveMapping,
              pointPort: pointPort,
              imuPort: imuPort,
              forwardPointPort: fwdPoint,
              forwardImuPort: imuPort,
            ),
          ),
        ];

        final service = UdpCaptureService();
        addTearDown(() async {
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        expect(service.statsStream.isBroadcast, isTrue);
        expect(service.errorStream.isBroadcast, isTrue);

        for (final (label, config) in invalid) {
          await expectLater(
            service.start(config),
            throwsA(isA<ArgumentError>()),
            reason: label,
          );
          // Nothing was spawned or opened by a rejected config.
          expect((await service.stop()).totalPackets, 0, reason: label);
        }

        expect(
          await File(unusedArchive).exists(),
          isFalse,
          reason: 'rejected configs must not create the archive file',
        );
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test(
      'start throws a readable CaptureStartException when the archive cannot be opened, then the service can start again',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_open_fail_test_',
        );
        final missingArchive =
            '${tmpDir.path}${Platform.pathSeparator}no_such_dir'
            '${Platform.pathSeparator}out.zz';
        final service = UdpCaptureService();
        final errors = <String>[];
        final errorSub = service.errorStream.listen(errors.add);
        addTearDown(() async {
          await errorSub.cancel();
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        final badConfig = CaptureStartConfig(
          mode: CaptureOutputMode.saveArchive,
          archivePath: missingArchive,
          pointPort: radarPorts[0],
          imuPort: radarPorts[1],
          flushInterval: const Duration(milliseconds: 50),
        );

        await expectLater(
          service.start(badConfig),
          throwsA(
            isA<CaptureStartException>().having(
              (e) => e.toString(),
              'message',
              allOf(contains('无法创建录包文件'), contains('out.zz')),
            ),
          ),
        );
        expect(
          errors,
          isEmpty,
          reason:
              'startup failures are thrown by start(), not pushed to errorStream',
        );
        expect(await File(missingArchive).exists(), isFalse);

        // The failed session was cleaned up: stop() is a harmless no-op...
        expect((await service.stop()).totalPackets, 0);

        // ...and the same radar ports can be bound by a fresh session.
        final archivePath = '${tmpDir.path}${Platform.pathSeparator}ok.zz';
        await service.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.saveArchive,
            archivePath: archivePath,
            pointPort: radarPorts[0],
            imuPort: radarPorts[1],
            flushInterval: const Duration(milliseconds: 50),
          ),
        );
        final finalStats = await service.stop();
        expect(finalStats.totalPackets, 0);
        expect(finalStats.droppedPackets, 0);

        final bytes = await File(archivePath).readAsBytes();
        expect(bytes.length, 24, reason: 'header only, no records');
        expect(
          PcapRecordCodec.detectEndian(Uint8List.fromList(bytes.sublist(0, 4))),
          Endian.little,
        );
        expect(errors, isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'lifecycle: second start throws StateError, stop is idempotent, restart works and dispose is idempotent',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_lifecycle_test_',
        );
        final archivePath = '${tmpDir.path}${Platform.pathSeparator}life.zz';
        final service = UdpCaptureService();
        addTearDown(() async {
          await service.dispose();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });
        final config = CaptureStartConfig(
          mode: CaptureOutputMode.saveArchive,
          archivePath: archivePath,
          pointPort: radarPorts[0],
          imuPort: radarPorts[1],
          flushInterval: const Duration(milliseconds: 50),
        );

        await service.start(config);
        await expectLater(
          service.start(config),
          throwsA(isA<StateError>()),
          reason: 'a running service refuses a second start',
        );

        final first = await service.stop();
        expect(first.totalPackets, 0);
        // Calling stop again returns the same final statistics.
        final second = await service.stop();
        expect(second.totalPackets, 0);
        expect(second.totalBytes, first.totalBytes);

        // Restart after stop is supported (same ports, archive truncated).
        await service.start(config);
        // Concurrent stop() callers share one stop operation / future.
        final stopA = service.stop();
        final stopB = service.stop();
        expect(identical(stopA, stopB), isTrue);
        final third = await stopA;
        expect((await stopB).totalPackets, 0);
        expect(third.totalPackets, 0);
        expect(await File(archivePath).length(), 24);

        await service.dispose();
        // Idempotent: a second dispose returns normally.
        await service.dispose();
        await expectLater(
          service.start(config),
          throwsA(isA<StateError>()),
          reason: 'a disposed service cannot be restarted',
        );
        // dispose() closed both broadcast controllers.
        expect(
          await service.statsStream.toList().timeout(
            const Duration(seconds: 2),
          ),
          isEmpty,
        );
        expect(
          await service.errorStream.toList().timeout(
            const Duration(seconds: 2),
          ),
          isEmpty,
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'dispose while running stops the session, closes the archive and releases the controllers',
      () async {
        final radarPorts = await freeUdpPorts(2);
        final tmpDir = await Directory.systemTemp.createTemp(
          'acq_dispose_running_test_',
        );
        final archivePath = '${tmpDir.path}${Platform.pathSeparator}run.zz';
        final service = UdpCaptureService();
        addTearDown(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });
        final config = CaptureStartConfig(
          mode: CaptureOutputMode.saveArchive,
          archivePath: archivePath,
          pointPort: radarPorts[0],
          imuPort: radarPorts[1],
          flushInterval: const Duration(milliseconds: 50),
        );

        await service.start(config);
        await service.statsStream.first.timeout(const Duration(seconds: 3));

        // dispose() stops the running capture (like stop()) and closes streams.
        await service.dispose();
        expect(await File(archivePath).length(), 24);
        // The archive handle is closed: the temp dir can be removed on Windows.
        await tmpDir.delete(recursive: true);
        expect(await tmpDir.exists(), isFalse);

        await expectLater(service.start(config), throwsA(isA<StateError>()));
        // stop() after dispose remains a harmless no-op.
        expect((await service.stop()).totalPackets, 0);
        // Controllers are closed: a new listener completes immediately.
        expect(
          await service.statsStream.toList().timeout(
            const Duration(seconds: 2),
          ),
          isEmpty,
        );
        expect(
          await service.errorStream.toList().timeout(
            const Duration(seconds: 2),
          ),
          isEmpty,
        );
        // Disposing again is still safe.
        await service.dispose();
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });
}
