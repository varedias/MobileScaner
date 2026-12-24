/// Pure formatting helpers used by the task HUD, status panel and file lists.
library;

String _two(int value) => value.toString().padLeft(2, '0');

/// Inserts thousands separators into an integer: `1541504` → `1,541,504`.
String formatThousands(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}

/// Formats a count; `null` renders as an em dash.
String formatCount(int? value) => value == null ? '—' : formatThousands(value);

/// per-frame milliseconds: `18.2` → `18.2 ms`.
String formatMilliseconds(double milliseconds) {
  if (!milliseconds.isFinite) return '—';
  return '${milliseconds.toStringAsFixed(1)} ms';
}

/// Seconds with one decimal: `18.2` → `18.2 s`.
String formatSeconds(double seconds) {
  if (!seconds.isFinite) return '—';
  return '${seconds.toStringAsFixed(1)} s';
}

/// Duration as a stopwatch: `01:23:45` / `00:42`.
String formatClock(Duration duration) {
  final total = duration.isNegative ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  if (hours > 0) return '${_two(hours)}:${_two(minutes)}:${_two(seconds)}';
  return '${_two(minutes)}:${_two(seconds)}';
}

/// Compact number for sliders/labels: trims trailing zeros (`1.20` → `1.2`).
String formatCompactDouble(double value, {int maxDecimals = 2}) {
  if (!value.isFinite) return '—';
  var text = value.toStringAsFixed(maxDecimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
  }
  if (text == '-0') text = '0';
  return text;
}

/// Human readable byte size: `4.42 MB`, `812 KB`, `0 B`.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = <String>['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '${value.toStringAsFixed(0)} B';
  return '${value.toStringAsFixed(value >= 100
      ? 0
      : value >= 10
      ? 1
      : 2)} ${units[unit]}';
}

/// Transfer rate: `812 KB/s`, `3.2 MB/s`, `—` when unknown.
String formatBytesPerSecond(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '—';
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
}

/// Local date-time with seconds: `2026-12-24 14:08:31`.
String formatLocalDateTime(DateTime time) {
  final local = time.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
      '${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}:'
      '${_two(local.second)}';
}

/// Local date-time without seconds: `2026-12-24 14:08`.
String formatLocalDate(DateTime time) {
  final local = time.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
      '${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}';
}

/// Short local time of day: `14:08:31`.
String formatLocalTime(DateTime time) {
  final local = time.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}';
}

/// Formats a vector of 3 position values: `x 0.00 · y 0.00 · z 0.00 m`.
String formatPosition(List<double> position) {
  if (position.length < 3) return '—';
  return '(${position[0].toStringAsFixed(2)}, '
      '${position[1].toStringAsFixed(2)}, '
      '${position[2].toStringAsFixed(2)}) m';
}
