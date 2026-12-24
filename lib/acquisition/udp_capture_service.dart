// UDP acquisition ported from Capture
// (`Mid360_Pcap_Capture/lib/services/udp_capture_service.dart`).
// Attribution: Capture / zz_capture project.
//
// Capture's isolate receiver is kept intact (single isolate owns the radar UDP
// ports, bounded ingest queue, timestamp alignment, 80 ms min-heap reorder
// window, 1 MB write threshold / 8 MB hard flush, 25 ms drain timer) and is
// adapted to a second output mode:
//
//  * [CaptureOutputMode.saveArchive] – exact Capture sink: classic PCAP (`.zz`)
//    with a global header and raw-IP records at `config.archivePath`.
//  * [CaptureOutputMode.liveMapping] – no file is written; every ordered raw
//    payload (`datagram.data`, unchanged) is sent over a loopback UDP socket
//    owned by the isolate to `127.0.0.1:forwardPointPort` /
//    `127.0.0.1:forwardImuPort` for the Java `LiveIngestReceiver`.
//
// Semantics that are easy to get wrong (and are covered by
// `test/acquisition/udp_capture_service_test.dart`):
//
//  * Alignment pre-roll: packets older than the alignment cutoff are dropped
//    on purpose (Capture behaviour) and are NOT counted in
//    [CaptureStats.droppedPackets].
//  * [CaptureStats] only counts packets that actually reached the sink
//    (records added to the archive / datagrams accepted by the loopback
//    socket). `*Bytes` are raw UDP payload bytes of those packets (without
//    PCAP/IP/UDP framing), so both modes are directly comparable.
//  * `droppedPackets` counts real sink failures only: a failed archive write,
//    or a loopback datagram that is still not accepted after a few short
//    retries. A loopback `send` that reports a short write/0 (Windows returns
//    WSAEWOULDBLOCK when a burst outruns the loopback receiver) or throws has
//    NOT transmitted the datagram, so it is retried after a short pause (up
//    to 25 attempts / 2 ms apart); a datagram the kernel accepted
//    (`sent == payload.length`) is never sent again, so the engine never sees
//    a duplicate. After 8 consecutive packets fail completely, retries are
//    skipped until a send succeeds again, which keeps stop() bounded when the
//    receiver is absent.
//  * The 80 ms reorder window is a *minimum* release delay. In live-mapping
//    mode the 25 ms drain tick also performs a non-forced flush, so packets
//    leave within roughly 80–105 ms. In save-archive mode Capture's original
//    flush cadence is kept (1 MB threshold, stats tick, 8 MB hard flush,
//    stop), which produces the exact same ordered records in the `.zz` file.
//  * `stop()` force-drains the ingest queue and force-flushes the heap, so the
//    last packets held by the reorder window reach the sink before the
//    `stopped` ack. Datagrams that already reached the OS receive buffer when
//    stop was requested are ingested as well (bounded). The `.zz` file is
//    flushed and closed before `stop()` returns.
//  * `start()` only completes after the isolate acknowledged that all sockets
//    are bound and the archive sink is open; bind/open failures are thrown as
//    [CaptureStartException] with a message suitable for the task UI.
//
// This module depends only on `dart:async`, `dart:collection`, `dart:io`,
// `dart:isolate`, `dart:math` and `dart:typed_data` — no Flutter imports.
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'capture_acquisition.dart';
import 'livox_timestamp_resolver.dart';
import 'pcap_writer.dart';

/// Thrown by [UdpCaptureService.start] when the acquisition isolate could not
/// bind the radar/forward sockets or could not open the `.zz` archive sink.
///
/// [message] is a readable, already-localised description that the task UI can
/// display as-is (`toString()` returns the message without a prefix).
class CaptureStartException implements Exception {
  const CaptureStartException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Constants of Capture's reorder / buffering pipeline.
const int _writeBufferThreshold = 1024 * 1024; // 1 MB
const int _reorderWindowMicros = 80 * 1000; // 80 ms
const int _hardFlushBytesLimit = 8 * 1024 * 1024; // 8 MB
const int _ingestPressureBytes = 4 * 1024 * 1024; // 4 MB
const int _ingestHardLimitBytes = 16 * 1024 * 1024; // 16 MB
const int _drainIntervalMs = 25;
const int _startAlignmentMaxWaitMicros = 2 * 1000 * 1000; // 2 s
const int _minReceiveBufferBytes = 512 * 1024;
const int _maxDatagramsDrainedOnStop = 16384;

/// Loopback forward pacing. A UDP `send` that returns less than the payload
/// length was not transmitted (Windows reports 0 / WSAEWOULDBLOCK when a
/// burst outruns the loopback receiver), so the same datagram is retried a
/// bounded number of times with a short pause. Accepted datagrams are never
/// re-sent.
const int _maxForwardSendAttempts = 25;
const int _forwardRetryDelayMs = 2;

/// After this many consecutive completely-failed packets the receiver is
/// treated as absent and retries are skipped (one attempt per packet) until a
/// send succeeds again, so `stop()` stays bounded.
const int _forwardFailureCircuitThreshold = 8;

const Duration _startAckTimeout = Duration(seconds: 10);
const Duration _stopAckTimeout = Duration(seconds: 5);
const Duration _exitWaitTimeout = Duration(seconds: 1);

/// [UdpCaptureService] is the production [CaptureAcquisition]: one background
/// isolate owns the radar UDP sockets and feeds either the `.zz` archive or
/// the live-mapping loopback forwarders (see the library comment above).
class UdpCaptureService implements CaptureAcquisition {
  final StreamController<CaptureStats> _statsController =
      StreamController<CaptureStats>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  _CaptureSession? _session;
  CaptureStats? _finalStats;
  Future<CaptureStats>? _stopInFlight;
  Future<void>? _disposeInFlight;
  bool _disposed = false;

  @override
  Stream<CaptureStats> get statsStream => _statsController.stream;

  @override
  Stream<String> get errorStream => _errorController.stream;

  /// Validates [config], spawns the acquisition isolate and waits until the
  /// isolate confirmed that the radar sockets are bound and the sink is open.
  ///
  /// Throws [ArgumentError] for an invalid configuration (before any socket is
  /// touched) and [CaptureStartException] for bind/open/timeout failures.
  @override
  Future<void> start(CaptureStartConfig config) async {
    if (_disposed) {
      throw StateError('UdpCaptureService 已释放（dispose），无法再次启动');
    }
    if (_session != null) {
      throw StateError('UdpCaptureService 已在运行，请先调用 stop() 再重新启动');
    }
    _validateConfig(config);

    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final session = _CaptureSession(
      receivePort: receivePort,
      errorPort: errorPort,
      exitPort: exitPort,
    );
    _session = session;
    _finalStats = null;

    receivePort.listen((message) => _onIsolateMessage(session, message));
    errorPort.listen((message) => _onIsolateUncaughtError(session, message));
    exitPort.listen((_) {
      if (!session.exited.isCompleted) session.exited.complete();
      _onIsolateExit(session);
    });

    try {
      session.isolate = await Isolate.spawn<_IsolateArgs>(
        _udpCaptureIsolate,
        _IsolateArgs(sendPort: receivePort.sendPort, config: config),
        debugName: 'udp-capture',
        errorsAreFatal: true,
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
      );
    } catch (e) {
      await _releaseSession(session);
      throw CaptureStartException('无法启动采集线程: ${_describeError(e)}');
    }

    try {
      await session.started.future.timeout(_startAckTimeout);
    } on TimeoutException {
      await _releaseSession(session);
      throw CaptureStartException(
        '采集器启动超时（${_startAckTimeout.inSeconds} 秒）：未能绑定雷达端口或打开录包文件',
      );
    } catch (e) {
      await _releaseSession(session);
      if (e is CaptureStartException) {
        rethrow;
      }
      throw CaptureStartException('采集器启动失败: ${_describeError(e)}');
    }
  }

  /// Stops receiving, drains both buffers, flushes/closes the archive (or
  /// sends the last loopback datagrams) and waits for the isolate's `stopped`
  /// ack before returning the final statistics.
  ///
  /// Safe to call when not running (returns the last final stats, or
  /// [CaptureStats.zero]) and safe to call concurrently (callers share one
  /// stop operation). Never throws for a normal shutdown; a stop timeout is
  /// reported on [errorStream] and the isolate is killed.
  @override
  Future<CaptureStats> stop() {
    final inFlight = _stopInFlight;
    if (inFlight != null) {
      return inFlight;
    }
    final completer = Completer<CaptureStats>();
    _stopInFlight = completer.future;
    _doStop().then(
      (stats) {
        _stopInFlight = null;
        completer.complete(stats);
      },
      onError: (Object error, StackTrace stackTrace) {
        _stopInFlight = null;
        completer.completeError(error, stackTrace);
      },
    );
    return completer.future;
  }

  /// Stops a running capture and closes the statistics/error controllers.
  /// Idempotent; after disposal [start] throws [StateError].
  @override
  Future<void> dispose() => _disposeInFlight ??= _doDispose();

  Future<void> _doDispose() async {
    _disposed = true;
    try {
      await stop();
    } catch (_) {
      // stop() is designed not to throw; keep dispose idempotent regardless.
    }
    if (!_statsController.isClosed) {
      await _statsController.close();
    }
    if (!_errorController.isClosed) {
      await _errorController.close();
    }
  }

  Future<CaptureStats> _doStop() async {
    final session = _session;
    if (session == null) {
      return _finalStats ?? CaptureStats.zero;
    }
    session.stopRequested = true;
    final commandSendPort = session.commandSendPort;
    if (commandSendPort != null) {
      try {
        commandSendPort.send(const _StopCommand());
      } catch (_) {
        // Isolate already gone: its `stopped` future is already completed or
        // will time out below.
      }
    }
    // If the isolate has not announced its command port yet, the
    // `_IsolateCommandPort` handler sends the stop as soon as it arrives.

    CaptureStats finalStats;
    try {
      finalStats = await session.stopped.future.timeout(_stopAckTimeout);
    } on TimeoutException {
      if (!session.reportedFatalError) {
        session.reportedFatalError = true;
        _emitError(
          '停止采集超时（${_stopAckTimeout.inSeconds} 秒），已强制结束采集线程；录包/转发可能不完整',
        );
      }
      finalStats = session.lastStats;
    }

    // The isolate sends `stopped` after the sink is closed / final datagrams
    // are handed to the OS. Wait for the isolate itself to exit so nothing
    // outlives stop(); kill it if it lingers.
    if (!session.exited.isCompleted) {
      try {
        await session.exited.future.timeout(_exitWaitTimeout);
      } on TimeoutException {
        // Fall through and kill the isolate in _releaseSession.
      }
    }

    if (identical(_session, session)) {
      _finalStats = finalStats;
      await _releaseSession(session);
    }
    return finalStats;
  }

  Future<void> _releaseSession(_CaptureSession session) async {
    if (session.released) {
      return;
    }
    session.released = true;
    session.exitGraceTimer?.cancel();
    session.exitGraceTimer = null;
    if (identical(_session, session)) {
      _session = null;
    }
    try {
      session.isolate?.kill(priority: Isolate.immediate);
    } catch (_) {
      // Already exited.
    }
    session.receivePort.close();
    session.errorPort.close();
    session.exitPort.close();
  }

  void _onIsolateMessage(_CaptureSession session, Object? message) {
    if (session.released) {
      return;
    }
    if (message is _IsolateCommandPort) {
      session.commandSendPort = message.sendPort;
      if (session.stopRequested) {
        // stop() was called before the isolate announced its command port.
        try {
          message.sendPort.send(const _StopCommand());
        } catch (_) {
          // Isolate already gone; the stopped timeout handles it.
        }
      }
      return;
    }
    if (message is _IsolateStarted) {
      if (!session.started.isCompleted) {
        session.started.complete();
      }
      return;
    }
    if (message is _IsolateStartFailed) {
      if (!session.started.isCompleted) {
        session.started.completeError(CaptureStartException(message.message));
      }
      // start() will release the session; if a concurrent stop() is waiting,
      // release it as well so it does not sit on the 5 s timeout.
      if (session.stopRequested && !session.stopped.isCompleted) {
        session.stopped.complete(CaptureStats.zero);
      }
      return;
    }
    if (message is _IsolateStats) {
      session.lastStats = message.stats;
      if (!session.stopRequested && !_statsController.isClosed) {
        _statsController.add(message.stats);
      }
      return;
    }
    if (message is _IsolateError) {
      session.reportedFatalError = true;
      _emitError(message.message);
      return;
    }
    if (message is _IsolateStopped) {
      session.lastStats = message.stats;
      if (!session.stopped.isCompleted) {
        session.stopped.complete(message.stats);
      }
      if (!session.stopRequested && identical(_session, session)) {
        // The isolate ended on its own (fatal error while running): release
        // its resources now; stop() will return the stored final stats.
        _finalStats = message.stats;
        unawaited(_releaseSession(session));
      }
      return;
    }
  }

  void _onIsolateUncaughtError(_CaptureSession session, Object? message) {
    if (session.released) {
      return;
    }
    final detail = message is List && message.isNotEmpty
        ? '${message.first}'
        : '$message';
    if (!session.started.isCompleted) {
      session.started.completeError(CaptureStartException('采集线程启动失败: $detail'));
      return;
    }
    if (session.reportedFatalError) {
      return;
    }
    session.reportedFatalError = true;
    _emitError('采集线程异常: $detail');
  }

  void _onIsolateExit(_CaptureSession session) {
    if (session.released || session.stopped.isCompleted) {
      return;
    }
    // `stopped` is sent on the main port just before the isolate returns,
    // while the exit notification arrives on a separate port; delivery order
    // is not guaranteed. Give the stop ack a moment before treating the exit
    // as a crash.
    session.exitGraceTimer = Timer(const Duration(milliseconds: 300), () {
      session.exitGraceTimer = null;
      if (session.released || session.stopped.isCompleted) {
        return;
      }
      session.stopped.complete(session.lastStats);
      if (!session.reportedFatalError) {
        session.reportedFatalError = true;
        _emitError('采集线程意外退出（未收到停止确认）');
      }
      if (!session.stopRequested && identical(_session, session)) {
        _finalStats = session.lastStats;
        unawaited(_releaseSession(session));
      }
    });
  }

  void _emitError(String message) {
    if (!_errorController.isClosed) {
      _errorController.add(message);
    }
  }

  static void _validateConfig(CaptureStartConfig config) {
    _requirePort('pointPort（点云雷达端口）', config.pointPort);
    _requirePort('imuPort（IMU 雷达端口）', config.imuPort);
    if (config.pointPort == config.imuPort) {
      throw ArgumentError('点云端口与 IMU 端口不能相同: ${config.pointPort}');
    }
    if (config.receiveBufferBytes < 0) {
      throw ArgumentError(
        'receiveBufferBytes 不能为负数: ${config.receiveBufferBytes}',
      );
    }
    if (config.flushInterval <= Duration.zero) {
      throw ArgumentError('flushInterval 必须大于 0: ${config.flushInterval}');
    }
    switch (config.mode) {
      case CaptureOutputMode.saveArchive:
        final path = config.archivePath;
        if (path == null || path.trim().isEmpty) {
          throw ArgumentError(
            '保存录包模式（saveArchive）必须提供非空的 archivePath（.zz 文件路径）',
          );
        }
        break;
      case CaptureOutputMode.liveMapping:
        _requirePort('forwardPointPort（点云回环转发端口）', config.forwardPointPort);
        _requirePort('forwardImuPort（IMU 回环转发端口）', config.forwardImuPort);
        if (config.forwardPointPort == config.forwardImuPort) {
          throw ArgumentError(
            '点云转发端口与 IMU 转发端口不能相同: ${config.forwardPointPort}',
          );
        }
        if (config.forwardPointPort == config.pointPort ||
            config.forwardPointPort == config.imuPort) {
          throw ArgumentError(
            '点云转发端口 ${config.forwardPointPort} 不能与雷达接收端口'
            '（${config.pointPort}/${config.imuPort}）相同',
          );
        }
        if (config.forwardImuPort == config.pointPort ||
            config.forwardImuPort == config.imuPort) {
          throw ArgumentError(
            'IMU 转发端口 ${config.forwardImuPort} 不能与雷达接收端口'
            '（${config.pointPort}/${config.imuPort}）相同',
          );
        }
        break;
    }
  }

  static void _requirePort(String label, int port) {
    if (port < 1 || port > 65535) {
      throw ArgumentError('$label 无效: $port（有效范围 1–65535）');
    }
  }
}

/// Parent-side state of one isolate session.
class _CaptureSession {
  _CaptureSession({
    required this.receivePort,
    required this.errorPort,
    required this.exitPort,
  });

  final ReceivePort receivePort;
  final ReceivePort errorPort;
  final ReceivePort exitPort;
  final Completer<void> started = Completer<void>();
  final Completer<CaptureStats> stopped = Completer<CaptureStats>();
  final Completer<void> exited = Completer<void>();

  Isolate? isolate;

  /// Parent -> isolate command channel, announced by the isolate as its very
  /// first message (before any socket is opened).
  SendPort? commandSendPort;
  CaptureStats lastStats = CaptureStats.zero;
  bool stopRequested = false;
  bool reportedFatalError = false;
  bool released = false;
  Timer? exitGraceTimer;
}

/// Parameters passed to the acquisition isolate on spawn.
class _IsolateArgs {
  const _IsolateArgs({required this.sendPort, required this.config});

  /// Isolate -> parent messages (command port/started/stats/error/stopped).
  final SendPort sendPort;

  final CaptureStartConfig config;
}

/// Isolate -> parent: the SendPort that delivers [_StopCommand]s to the
/// isolate. Sent first, before any resource is opened, so `stop()` can always
/// reach the isolate even while it is still starting.
class _IsolateCommandPort {
  const _IsolateCommandPort(this.sendPort);

  final SendPort sendPort;
}

/// Isolate -> parent: all sockets are bound and the sink is open.
class _IsolateStarted {
  const _IsolateStarted();
}

/// Isolate -> parent: startup failed (bind/open); [message] is UI-readable.
class _IsolateStartFailed {
  const _IsolateStartFailed(this.message);

  final String message;
}

/// Isolate -> parent: periodic or final statistics snapshot.
class _IsolateStats {
  const _IsolateStats(this.stats);

  final CaptureStats stats;
}

/// Isolate -> parent: fatal capture error (already stopped / about to stop).
class _IsolateError {
  const _IsolateError(this.message);

  final String message;
}

/// Isolate -> parent: final stats sent after the sink is flushed and closed.
class _IsolateStopped {
  const _IsolateStopped(this.stats);

  final CaptureStats stats;
}

/// Parent -> isolate: stop receiving and perform the final force flush.
class _StopCommand {
  const _StopCommand();
}

/// Internal startup failure with a ready-to-display message.
class _StartupException implements Exception {
  const _StartupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Packet waiting in the min-heap for the reorder window to pass.
class _PendingPacket {
  const _PendingPacket({
    required this.sequence,
    required this.timestampMicros,
    required this.isPoint,
    required this.payloadLength,
    required this.byteLength,
    this.recordBytes,
    this.payload,
  });

  final int sequence;
  final int timestampMicros;
  final bool isPoint;

  /// Raw UDP payload length (what [CaptureStats] bytes count).
  final int payloadLength;

  /// Bytes accounted against the heap thresholds (PCAP record size for the
  /// archive sink, raw payload size for the live sink).
  final int byteLength;

  /// Save-archive sink payload: complete PCAP record (header + raw IP + UDP +
  /// original payload).
  final Uint8List? recordBytes;

  /// Live-mapping sink payload: the original `datagram.data`, unchanged.
  final Uint8List? payload;
}

/// Datagram waiting in the bounded ingest queue.
class _BufferedDatagram {
  const _BufferedDatagram({
    required this.isPoint,
    required this.dstPort,
    required this.srcPort,
    required this.payload,
    required this.srcIpBytes,
  });

  final bool isPoint;
  final int dstPort;
  final int srcPort;
  final Uint8List payload;
  final Uint8List srcIpBytes;
}

/// Isolate entry point.
Future<void> _udpCaptureIsolate(_IsolateArgs args) async {
  await _UdpCaptureRunner(args).run();
}

/// Owns every native resource of one capture session: radar sockets, the
/// archive sink (or the two loopback forwarders), the ingest queue, the
/// reorder heap and the statistics counters. Runs inside the acquisition
/// isolate only.
class _UdpCaptureRunner {
  _UdpCaptureRunner(this._args) : _config = _args.config;

  final _IsolateArgs _args;
  final CaptureStartConfig _config;

  final ReceivePort _commandPort = ReceivePort();
  StreamSubscription<dynamic>? _commandSubscription;

  final Map<int, RawDatagramSocket> _radarSockets = <int, RawDatagramSocket>{};
  final List<StreamSubscription<RawSocketEvent>> _socketSubscriptions =
      <StreamSubscription<RawSocketEvent>>[];
  RawDatagramSocket? _forwardPointSocket;
  RawDatagramSocket? _forwardImuSocket;
  _ArchiveSink? _fileSink;

  final List<_PendingPacket> _heap = <_PendingPacket>[];
  final ListQueue<_BufferedDatagram> _ingestQueue =
      ListQueue<_BufferedDatagram>();
  int _ingestQueuedBytes = 0;
  int _pendingBytes = 0;
  int _packetSequence = 0;
  int _maxObservedTimestampUs = -1;

  final LivoxTimestampResolver _timestampResolver = LivoxTimestampResolver();
  final Uint8List _zeroIpBytes = Uint8List(4);
  Uint8List _localIpBytes = Uint8List(4);

  int? _firstPointTimestampUs;
  int? _firstImuTimestampUs;
  int? _alignmentStartTimestampUs;
  int? _alignmentCutoffTimestampUs;

  int _pointPackets = 0;
  int _pointBytes = 0;
  int _imuPackets = 0;
  int _imuBytes = 0;
  int _droppedPackets = 0;
  int _consecutiveForwardFailures = 0;

  Timer? _drainTimer;
  Timer? _statsTimer;
  final Completer<void> _stopSignal = Completer<void>();
  bool _running = false;
  bool _fatalReported = false;

  CaptureOutputMode get _mode => _config.mode;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> run() async {
    _commandSubscription = _commandPort.listen((message) {
      if (message is _StopCommand) {
        _running = false;
        if (!_stopSignal.isCompleted) {
          _stopSignal.complete();
        }
      }
    });
    // Announce the command channel first so the parent can stop us at any
    // point, including while sockets are still being bound.
    _send(_IsolateCommandPort(_commandPort.sendPort));

    try {
      await _openResources();
    } catch (e) {
      final message = e is _StartupException
          ? e.message
          : '采集器启动失败: ${_describeError(e)}';
      // Release everything already opened BEFORE reporting the failure: the
      // parent may kill the isolate as soon as it sees the failure message.
      await _cleanup(notify: false);
      _send(_IsolateStartFailed(message));
      return;
    }

    _running = true;
    try {
      _attachListenersAndTimers();
    } catch (e) {
      _running = false;
      await _cleanup(notify: false);
      _send(_IsolateStartFailed('采集器启动失败: ${_describeError(e)}'));
      return;
    }

    _send(const _IsolateStarted());
    await _stopSignal.future;
    await _cleanup(notify: true);
  }

  /// Binds the radar sockets and opens the mode-specific sink.
  Future<void> _openResources() async {
    await _resolveLocalIp();

    for (final port in <int>[_config.pointPort, _config.imuPort]) {
      _radarSockets[port] = await _bindRadarSocket(port);
    }

    if (_mode == CaptureOutputMode.liveMapping) {
      _forwardPointSocket = await _bindForwardSocket(
        label: '点云',
        targetPort: _config.forwardPointPort,
      );
      _forwardImuSocket = await _bindForwardSocket(
        label: 'IMU',
        targetPort: _config.forwardImuPort,
      );
    } else {
      await _openArchiveSink();
    }
  }

  Future<RawDatagramSocket> _bindRadarSocket(int port) async {
    RawDatagramSocket socket;
    try {
      // 与 Capture 一致：优先 SO_REUSEADDR + SO_REUSEPORT。Windows 不支持
      // SO_REUSEPORT（dart:io 会打 stderr 日志后忽略），因此仅在非 Windows
      // 上传 reusePort；其它平台若拒绝 reusePort 则回退到仅 reuseAddress。
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );
    } catch (e) {
      // Android 部分内核 / 其它平台不支持 reusePort：降级后继续采集。
      try {
        socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          port,
          reuseAddress: true,
        );
      } catch (e2) {
        throw _StartupException(
          '无法绑定雷达 UDP 端口 $port（可能被其他采集/建图会话占用，或端口不可用）: '
          '${_describeError(e2)}',
        );
      }
    }
    socket.readEventsEnabled = true;
    _tryConfigureReceiveBuffer(socket);
    return socket;
  }

  Future<RawDatagramSocket> _bindForwardSocket({
    required String label,
    required int targetPort,
  }) async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        reuseAddress: true,
      );
      // 只发送，不需要读事件；避免未监听的事件在 socket 上堆积。
      socket.readEventsEnabled = false;
      return socket;
    } catch (e) {
      throw _StartupException(
        '无法创建$label回环转发 socket（→ 127.0.0.1:$targetPort）: '
        '${_describeError(e)}',
      );
    }
  }

  Future<void> _openArchiveSink() async {
    final path = _config.archivePath!;
    try {
      // 打开（截断）文件、写入并落盘 24 字节 PCAP 全局头：路径不存在 / 无
      // 权限 / 磁盘错误都在这里暴露，保证 start() 的 ack 只在文件真正可写
      // 之后才发出。（不再使用 IOSink，见 _ArchiveSink。）
      _fileSink = await _ArchiveSink.open(path);
    } catch (e) {
      throw _StartupException('无法创建录包文件 $path: ${_describeError(e)}');
    }
  }

  void _attachListenersAndTimers() {
    for (final entry in _radarSockets.entries) {
      final port = entry.key;
      final socket = entry.value;
      final subscription = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) {
            return;
          }
          _handleSocketRead(port, socket);
        },
        onError: (Object error) {
          _reportFatalError('socket_stream:$port', error);
        },
      );
      _socketSubscriptions.add(subscription);
    }

    // 高优先级排空入站队列，避免在 read 回调里做重处理导致收包抖动。
    _drainTimer = Timer.periodic(
      const Duration(milliseconds: _drainIntervalMs),
      (_) {
        if (!_running) {
          return;
        }
        try {
          _drainBufferedDatagrams(force: false);
          if (_mode == CaptureOutputMode.liveMapping && _pendingBytes > 0) {
            // 实时建图：让 80 ms 重排窗口以 ~25 ms 粒度真正生效，避免等待
            // 500 ms 的统计 tick 才转发。仅非强制 flush，不改变窗口语义。
            _flushPendingPackets(force: false);
          }
        } catch (e) {
          _reportFatalError('drain_timer', e);
        }
      },
    );

    // 定时发送统计数据，并按 Capture 的节奏刷新缓冲区（1 MB 阈值 / 8 MB
    // 强制落盘 / 统计 tick 非强制 flush）。
    _statsTimer = Timer.periodic(_config.flushInterval, (_) {
      if (!_running) {
        return;
      }
      try {
        if (_ingestQueue.isNotEmpty) {
          _drainBufferedDatagrams(force: false);
        }
        if (_pendingBytes > 0) {
          _flushPendingPackets(force: false);
        }
        // 注意：这里只把有序记录从堆搬到 _ArchiveSink 的内存缓冲区（add），
        // 不做任何周期性 flush / close。达到 1 MB 阈值时由 `_ArchiveSink`
        // 自己的单泵异步写入 RandomAccessFile；stop() 时 await close() 确保
        // 缓冲区全部落盘后才发出 stopped ack。旧的 IOSink 方案正是在这里
        // 周期性 flush + 持续 add，导致 "StreamSink is bound to a stream"。
        _send(_IsolateStats(_snapshotStats()));
      } catch (e) {
        _reportFatalError('flush_timer', e);
      }
    });
  }

  /// Final shutdown: stop producers, ingest what already reached the OS
  /// receive buffers, force-drain the ingest queue and force-flush the heap,
  /// then flush/close the archive or close the forwarders.
  Future<void> _cleanup({required bool notify}) async {
    _running = false;
    _drainTimer?.cancel();
    _drainTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;

    for (final subscription in _socketSubscriptions) {
      try {
        await subscription.cancel();
      } catch (_) {
        // Ignore: the socket is closed below regardless.
      }
    }
    _socketSubscriptions.clear();

    // Datagrams that were already delivered to the OS receive buffer before
    // stop was requested but whose read event has not fired yet would
    // otherwise be lost. Drain them (bounded, so a still-flooding radar cannot
    // stall shutdown).
    _drainSocketReceiveBuffers();

    try {
      _drainBufferedDatagrams(force: true);
      _flushPendingPackets(force: true);
    } catch (e) {
      _sendErrorOnce('采集中断(final_flush): ${_describeError(e)}');
    }

    final sink = _fileSink;
    _fileSink = null;
    if (sink != null) {
      try {
        // close() = await 正在进行的写入泵 + 把剩余缓冲全部写入 + 关闭文件
        // 句柄。只有它正常返回后才会发送 stopped ack，因此 stop() 返回时
        // `.zz` 已完整落盘并关闭，不会丢失尾部记录。
        await sink.close();
      } catch (e) {
        _sendErrorOnce('采集中断(file_close): ${_describeError(e)}');
      }
    }

    // 回环 UDP 的 sendto 是同步进入协议栈的；所有最终包已在上面的强制 flush
    // 中发送完毕，此时关闭转发 socket 不会丢失已发送的数据报。
    for (final socket in <RawDatagramSocket?>[
      _forwardPointSocket,
      _forwardImuSocket,
    ]) {
      if (socket == null) {
        continue;
      }
      try {
        socket.close();
      } catch (_) {
        // Ignore close errors during shutdown.
      }
    }
    _forwardPointSocket = null;
    _forwardImuSocket = null;

    for (final socket in _radarSockets.values) {
      try {
        socket.close();
      } catch (_) {
        // Ignore close errors during shutdown.
      }
    }
    _radarSockets.clear();

    try {
      await _commandSubscription?.cancel();
    } catch (_) {
      // Ignore.
    }
    _commandSubscription = null;
    try {
      _commandPort.close();
    } catch (_) {
      // Ignore double close.
    }

    if (notify) {
      final finalStats = _snapshotStats();
      _send(_IsolateStats(finalStats));
      _send(_IsolateStopped(finalStats));
    }
  }

  void _drainSocketReceiveBuffers() {
    for (final entry in _radarSockets.entries) {
      final socket = entry.value;
      var drained = 0;
      try {
        while (drained < _maxDatagramsDrainedOnStop) {
          final datagram = socket.receive();
          if (datagram == null) {
            break;
          }
          drained++;
          _ingestDatagram(entry.key, datagram);
        }
      } catch (_) {
        // Socket unusable: whatever was read so far is still flushed.
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Socket read -> bounded ingest queue
  // ---------------------------------------------------------------------------

  void _handleSocketRead(int port, RawDatagramSocket socket) {
    if (!_running) {
      return;
    }
    try {
      // 持续读取直到没有数据。
      while (_running) {
        final datagram = socket.receive();
        if (datagram == null) {
          break;
        }
        _ingestDatagram(port, datagram);
      }
    } catch (e) {
      _reportFatalError('socket_read:$port', e);
    }
  }

  void _ingestDatagram(int port, Datagram datagram) {
    final isPoint = port == _config.pointPort;
    if (!isPoint && port != _config.imuPort) {
      return;
    }
    final rawAddress = datagram.address.rawAddress;
    final srcIpBytes = rawAddress.length == 4 ? rawAddress : _zeroIpBytes;
    final payload = datagram.data;
    _ingestQueue.addLast(
      _BufferedDatagram(
        isPoint: isPoint,
        dstPort: port,
        srcPort: datagram.port,
        payload: payload,
        srcIpBytes: srcIpBytes,
      ),
    );
    _ingestQueuedBytes += payload.length;

    if (_ingestQueuedBytes >= _ingestHardLimitBytes) {
      // 保护内存上限，必要时同步排空一次（与 Capture 一致）。
      _drainBufferedDatagrams(force: true);
    }
  }

  void _drainBufferedDatagrams({bool force = false}) {
    if (_ingestQueue.isEmpty) {
      return;
    }

    final pressureMode =
        _ingestQueuedBytes >= _ingestPressureBytes ||
        _pendingBytes >= _hardFlushBytesLimit;
    final maxBatch = force ? _ingestQueue.length : (pressureMode ? 4096 : 2048);

    var processed = 0;
    while (processed < maxBatch && _ingestQueue.isNotEmpty) {
      final packet = _ingestQueue.removeFirst();
      _ingestQueuedBytes -= packet.payload.length;
      if (_ingestQueuedBytes < 0) {
        _ingestQueuedBytes = 0;
      }
      _processBufferedDatagram(packet);
      processed++;
    }

    final shouldForceFlush =
        force ||
        _ingestQueuedBytes >= _ingestPressureBytes ||
        _pendingBytes >= _hardFlushBytesLimit;
    if (_pendingBytes >= _writeBufferThreshold || shouldForceFlush) {
      _flushPendingPackets(force: shouldForceFlush);
    }
  }

  /// Timestamp alignment + reorder enqueue (Capture logic, sink-agnostic).
  void _processBufferedDatagram(_BufferedDatagram packet) {
    final packetTimestampUs = _timestampResolver.resolve(packet.payload);

    _alignmentStartTimestampUs ??= packetTimestampUs;
    if (packet.isPoint && _firstPointTimestampUs == null) {
      _firstPointTimestampUs = packetTimestampUs;
    } else if (!packet.isPoint && _firstImuTimestampUs == null) {
      _firstImuTimestampUs = packetTimestampUs;
    }

    if (_alignmentCutoffTimestampUs == null) {
      final firstPoint = _firstPointTimestampUs;
      final firstImu = _firstImuTimestampUs;
      final alignmentStart = _alignmentStartTimestampUs;
      if (firstPoint != null && firstImu != null) {
        // 双流都已出现：从两者较晚时间点开始，减少起始姿态偏置。
        _alignmentCutoffTimestampUs = math.max(firstPoint, firstImu);
      } else if (alignmentStart != null &&
          packetTimestampUs - alignmentStart >= _startAlignmentMaxWaitMicros) {
        // 某一路长时间缺失时自动降级，避免一直不输出。
        _alignmentCutoffTimestampUs = packetTimestampUs;
      }
    }

    final cutoff = _alignmentCutoffTimestampUs;
    if (cutoff == null || packetTimestampUs < cutoff) {
      // 对齐前导包：按 Capture 语义有意丢弃，不计入 droppedPackets。
      return;
    }

    final sequence = _packetSequence++;
    if (_mode == CaptureOutputMode.saveArchive) {
      final record = PcapWriter.generatePacketFromIpBytesWithUnixMicros(
        payload: packet.payload,
        srcIpBytes: packet.srcIpBytes,
        dstIpBytes: _localIpBytes,
        srcPort: packet.srcPort,
        dstPort: packet.dstPort,
        timestampMicrosSinceEpoch: packetTimestampUs,
      );
      _enqueuePendingPacket(
        _PendingPacket(
          sequence: sequence,
          timestampMicros: packetTimestampUs,
          isPoint: packet.isPoint,
          payloadLength: packet.payload.length,
          byteLength: record.length,
          recordBytes: record,
        ),
      );
    } else {
      _enqueuePendingPacket(
        _PendingPacket(
          sequence: sequence,
          timestampMicros: packetTimestampUs,
          isPoint: packet.isPoint,
          payloadLength: packet.payload.length,
          byteLength: packet.payload.length,
          payload: packet.payload,
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Min-heap ordered by (timestampMicros, sequence) — same as Capture.
  // ---------------------------------------------------------------------------

  int _comparePackets(_PendingPacket a, _PendingPacket b) {
    final tsCompare = a.timestampMicros.compareTo(b.timestampMicros);
    if (tsCompare != 0) {
      return tsCompare;
    }
    return a.sequence.compareTo(b.sequence);
  }

  void _swapHeapNode(int i, int j) {
    final tmp = _heap[i];
    _heap[i] = _heap[j];
    _heap[j] = tmp;
  }

  void _siftUp(int index) {
    var child = index;
    while (child > 0) {
      final parent = (child - 1) >> 1;
      if (_comparePackets(_heap[child], _heap[parent]) >= 0) {
        break;
      }
      _swapHeapNode(child, parent);
      child = parent;
    }
  }

  void _siftDown(int index) {
    var parent = index;
    final length = _heap.length;
    while (true) {
      final left = (parent << 1) + 1;
      if (left >= length) {
        break;
      }
      final right = left + 1;
      var smallest = left;
      if (right < length && _comparePackets(_heap[right], _heap[left]) < 0) {
        smallest = right;
      }
      if (_comparePackets(_heap[smallest], _heap[parent]) >= 0) {
        break;
      }
      _swapHeapNode(parent, smallest);
      parent = smallest;
    }
  }

  void _heapPush(_PendingPacket packet) {
    _heap.add(packet);
    _siftUp(_heap.length - 1);
  }

  _PendingPacket? _heapPeek() => _heap.isEmpty ? null : _heap.first;

  _PendingPacket? _heapPop() {
    if (_heap.isEmpty) {
      return null;
    }
    final top = _heap.first;
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      _heap[0] = last;
      _siftDown(0);
    }
    return top;
  }

  void _enqueuePendingPacket(_PendingPacket packet) {
    _heapPush(packet);
    _pendingBytes += packet.byteLength;
    if (packet.timestampMicros > _maxObservedTimestampUs) {
      _maxObservedTimestampUs = packet.timestampMicros;
    }

    // 连续性优先：当缓冲区过大时跳过重排窗口，直接强制落盘/转发。
    if (_pendingBytes >= _hardFlushBytesLimit) {
      _flushPendingPackets(force: true);
    }
  }

  /// Releases packets whose timestamp is older than the 80 ms reorder window
  /// (or everything when [force] is true) in timestamp order.
  void _flushPendingPackets({bool force = false}) {
    if (_pendingBytes <= 0) {
      return;
    }

    final maxObserved = _maxObservedTimestampUs;
    if (!force && maxObserved < 0) {
      return;
    }

    final cutoffTimestampMicros = force
        ? maxObserved
        : maxObserved - _reorderWindowMicros;
    if (!force && cutoffTimestampMicros <= 0) {
      return;
    }

    while (true) {
      final top = _heapPeek();
      if (top == null) {
        break;
      }
      if (!force && top.timestampMicros > cutoffTimestampMicros) {
        break;
      }
      final packet = _heapPop();
      if (packet == null) {
        break;
      }
      _pendingBytes -= packet.byteLength;
      _emitOrdered(packet);
    }

    if (_pendingBytes < 0) {
      _pendingBytes = 0;
    }
    if (_heap.isEmpty) {
      _maxObservedTimestampUs = -1;
    }
  }

  // ---------------------------------------------------------------------------
  // Sink: archive record -> PCAP file, live payload -> loopback UDP
  // ---------------------------------------------------------------------------

  void _emitOrdered(_PendingPacket packet) {
    if (_mode == CaptureOutputMode.saveArchive) {
      final sink = _fileSink;
      final record = packet.recordBytes;
      if (sink == null || record == null) {
        _droppedPackets++;
        return;
      }
      try {
        sink.add(record);
      } catch (e) {
        _droppedPackets++;
        _reportFatalError('file_write', e);
        return;
      }
      _recordEmitted(packet);
      return;
    }

    // liveMapping: forward the raw original payload. A datagram the kernel
    // accepted is never sent again. A `send` that reports a short write/0 or
    // throws has NOT transmitted the payload (Windows returns 0 /
    // WSAEWOULDBLOCK when a burst outruns the loopback receiver), so the same
    // datagram is retried after a short pause, a bounded number of times.
    final socket = packet.isPoint ? _forwardPointSocket : _forwardImuSocket;
    final targetPort = packet.isPoint
        ? _config.forwardPointPort
        : _config.forwardImuPort;
    final payload = packet.payload;
    if (socket == null || payload == null) {
      _droppedPackets++;
      return;
    }
    final circuitOpen =
        _consecutiveForwardFailures >= _forwardFailureCircuitThreshold;
    final maxAttempts = circuitOpen ? 1 : _maxForwardSendAttempts;
    var accepted = false;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final sent = socket.send(
          payload,
          InternetAddress.loopbackIPv4,
          targetPort,
        );
        if (sent == payload.length) {
          accepted = true;
          break;
        }
      } catch (_) {
        // Treated like a short write: the datagram was not accepted.
      }
      if (attempt + 1 < maxAttempts) {
        // Synchronous pause in this dedicated acquisition isolate: gives the
        // OS / loopback receiver time to drain so the retry is accepted.
        sleep(const Duration(milliseconds: _forwardRetryDelayMs));
      }
    }
    if (!accepted) {
      // Retries exhausted (or circuit open): count the real drop and move on.
      // The other stream / later packets keep flowing; a later success closes
      // the circuit again.
      _consecutiveForwardFailures++;
      _droppedPackets++;
      return;
    }
    _consecutiveForwardFailures = 0;
    _recordEmitted(packet);
  }

  void _recordEmitted(_PendingPacket packet) {
    if (packet.isPoint) {
      _pointPackets++;
      _pointBytes += packet.payloadLength;
    } else {
      _imuPackets++;
      _imuBytes += packet.payloadLength;
    }
  }

  CaptureStats _snapshotStats() => CaptureStats(
    pointPackets: _pointPackets,
    pointBytes: _pointBytes,
    imuPackets: _imuPackets,
    imuBytes: _imuBytes,
    droppedPackets: _droppedPackets,
  );

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _reportFatalError(String phase, Object error) {
    _running = false;
    _sendErrorOnce('采集中断($phase): ${_describeError(error)}');
    if (!_stopSignal.isCompleted) {
      _stopSignal.complete();
    }
  }

  void _sendErrorOnce(String message) {
    if (_fatalReported) {
      return;
    }
    _fatalReported = true;
    _send(_IsolateError(message));
  }

  void _send(Object message) {
    try {
      _args.sendPort.send(message);
    } catch (_) {
      // Parent port already closed (e.g. isolate was force-released).
    }
  }

  Future<void> _resolveLocalIp() async {
    var localIp = '0.0.0.0';
    try {
      final interfaces = await NetworkInterface.list();
      outer:
      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            localIp = addr.address;
            break outer;
          }
        }
      }
    } catch (_) {
      // 保持 0.0.0.0：PCAP 仍可写，只是目标 IP 为占位值。
    }
    final parts = localIp.split('.');
    _localIpBytes = parts.length == 4
        ? Uint8List.fromList(
            parts.map((e) => int.tryParse(e) ?? 0).toList(growable: false),
          )
        : Uint8List(4);
  }

  void _tryConfigureReceiveBuffer(RawDatagramSocket socket) {
    final desiredBytes = math
        .max(_config.receiveBufferBytes, _minReceiveBufferBytes)
        .toInt();
    // Linux/Android 常量：SOL_SOCKET = 1, SO_RCVBUF = 8。
    const unixSocketLevel = 1;
    const unixSoRcvBuf = 8;
    // Windows 常量：SOL_SOCKET = 0xFFFF, SO_RCVBUF = 0x1002。
    const winSocketLevel = 0xFFFF;
    const winSoRcvBuf = 0x1002;

    try {
      socket.setRawOption(
        RawSocketOption.fromInt(unixSocketLevel, unixSoRcvBuf, desiredBytes),
      );
    } catch (_) {
      // 平台不支持该常量对时忽略：仅影响内核接收缓冲大小。
    }
    try {
      socket.setRawOption(
        RawSocketOption.fromInt(winSocketLevel, winSoRcvBuf, desiredBytes),
      );
    } catch (_) {
      // 同上。
    }
  }
}

String _describeError(Object error) {
  if (error is SocketException) {
    final os = error.osError;
    final detail = os != null && os.message.trim().isNotEmpty
        ? ' (${os.message.trim()})'
        : '';
    return '${error.message.trim()}$detail';
  }
  if (error is FileSystemException) {
    final os = error.osError;
    final detail = os != null && os.message.trim().isNotEmpty
        ? ' (${os.message.trim()})'
        : '';
    final message = error.message.trim();
    return message.isEmpty ? detail : '$message$detail';
  }
  return error.toString();
}

/// Deterministic archive sink: appends complete PCAP records to an in-memory
/// buffer and writes them to a [RandomAccessFile] through a single serialized
/// pump. It replaces `IOSink`, whose stream semantics both rejected `add()`
/// while a periodic `flush()` was in flight ("StreamSink is bound to a
/// stream") and silently dropped the tail of a large recording at final
/// flush/close (52.4 MB on disk vs 66.8 MB counted in an emulator run).
///
///  * [add] is synchronous and only appends to the buffer; when the buffer
///    reaches [_flushThresholdBytes] an asynchronous pump is started (unless
///    one is already running). The pump keeps looping until the buffer is
///    empty, so records added while a write is in flight are written by the
///    same pump afterwards — there is never more than one writer.
///  * [flush]/[close] await the pump and then write any remaining bytes.
///    When [close] returns, every record accepted by [add] is in the file and
///    the handle is closed (also when a write failed).
///  * A write error is latched in [_error]; later [add] calls throw and
///    [flush]/[close] rethrow it, so the acquisition isolate can report a
///    fatal `file_write`/`file_close` error instead of silently truncating.
class _ArchiveSink {
  _ArchiveSink._(this._file);

  /// Size of the in-memory record buffer before an async write is started.
  static const int _flushThresholdBytes = 1024 * 1024; // 1 MB

  final RandomAccessFile _file;
  final BytesBuilder _pending = BytesBuilder(copy: false);
  int _pendingBytes = 0;
  Future<void>? _pumpFuture;
  Object? _error;
  StackTrace? _errorStack;
  bool _closed = false;

  /// Opens (truncates) [path], writes the 24-byte PCAP global header and
  /// flushes it to the OS, so `start()` only acknowledges a writable archive.
  static Future<_ArchiveSink> open(String path) async {
    final file = await File(path).open(mode: FileMode.write);
    final sink = _ArchiveSink._(file);
    try {
      sink.add(PcapWriter.generateGlobalHeader());
      await sink.flush();
    } catch (_) {
      try {
        await file.close();
      } catch (_) {
        // Ignore: the original open/write error is reported.
      }
      rethrow;
    }
    return sink;
  }

  /// Appends one complete PCAP record. Never awaits and never drops silently:
  /// if a previous write failed, the latched error is rethrown.
  void add(Uint8List bytes) {
    if (_closed) {
      throw StateError('录包文件已关闭');
    }
    final error = _error;
    if (error != null) {
      Error.throwWithStackTrace(error, _errorStack ?? StackTrace.current);
    }
    _pending.add(bytes);
    _pendingBytes += bytes.length;
    if (_pendingBytes >= _flushThresholdBytes && _pumpFuture == null) {
      // Errors are latched in _error and surfaced by add()/flush()/close().
      _pumpFuture = _pump();
    }
  }

  Future<void> _pump() async {
    try {
      while (_pendingBytes > 0) {
        final chunk = _pending.takeBytes();
        _pendingBytes = 0;
        // writeFrom writes the complete chunk; awaiting it gives completion
        // ordering and backpressure against the OS.
        await _file.writeFrom(chunk);
      }
    } catch (e, st) {
      _error = e;
      _errorStack = st;
    } finally {
      _pumpFuture = null;
    }
  }

  /// Waits until every byte accepted so far has been written to the file.
  /// Re-throws the latched write error, if any.
  Future<void> flush() async {
    while (true) {
      final pump = _pumpFuture;
      if (pump != null) {
        await pump;
      }
      final error = _error;
      if (error != null) {
        Error.throwWithStackTrace(error, _errorStack ?? StackTrace.current);
      }
      if (_pendingBytes == 0 && _pumpFuture == null) {
        return;
      }
      // Bytes were added while the pump was finishing: start another pump.
      _pumpFuture = _pump();
    }
  }

  /// Flushes every pending byte and closes the file handle. The handle is
  /// closed even when a write failed; the first error is rethrown afterwards.
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    Object? firstError;
    StackTrace? firstStack;
    try {
      await flush();
    } catch (e, st) {
      firstError = e;
      firstStack = st;
    }
    try {
      await _file.close();
    } catch (e, st) {
      firstError ??= e;
      firstStack ??= st;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack ?? StackTrace.current);
    }
  }
}
