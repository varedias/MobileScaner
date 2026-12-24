/// Pure formatting helpers (no Flutter / intl dependency).
library;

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

/// Formats a count for the metrics card; `null` renders as an em dash.
String formatCount(int? value) => value == null ? '—' : formatThousands(value);

/// Formats per-frame milliseconds: `18.2` → `18.2 ms`.
String formatMilliseconds(double milliseconds) {
  if (!milliseconds.isFinite) return '—';
  return '${milliseconds.toStringAsFixed(1)} ms';
}

/// Formats seconds with one decimal: `18.2` → `18.2 s`.
String formatSeconds(double seconds) {
  if (!seconds.isFinite) return '—';
  return '${seconds.toStringAsFixed(1)} s';
}

/// Formats a replay rate with two decimals: `0.25` → `0.25×`.
String formatRate(double rate) {
  final safe = rate.isFinite ? rate : 0.25;
  return '${safe.toStringAsFixed(2)}×';
}

/// Compact rate label for quick chips: `0.25` → `0.25×`, `1.0` → `1×`.
String formatRateCompact(double rate) {
  if (!rate.isFinite) return '—';
  var text = rate.toStringAsFixed(2);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
  }
  return '$text×';
}

/// Formats a slider value with at most [maxDecimals] digits, trimming zeros.
String formatCompactDouble(double value, {int maxDecimals = 2}) {
  if (!value.isFinite) return '—';
  var text = value.toStringAsFixed(maxDecimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
  }
  // Normalise "-0" to "0".
  if (text == '-0') text = '0';
  return text;
}

String _two(int value) => value.toString().padLeft(2, '0');

/// Local date-time with seconds: `2026-12-22 22:23:01`.
String formatLocalDateTime(DateTime time) {
  final local = time.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
      '${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}:'
      '${_two(local.second)}';
}

/// Local date-time without seconds: `2026-12-22 22:23`.
String formatLocalDate(DateTime time) {
  final local = time.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
      '${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}';
}

/// Formats a wall-clock timestamp in milliseconds; non-positive → `—`.
String formatTimestamp(int milliseconds) {
  if (milliseconds <= 0) return '—';
  return formatLocalDateTime(
    DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: false),
  );
}

/// Parses a text field as a finite double within [min]..[max].
double? parseFiniteNumber(
  String text, {
  double min = -10000,
  double max = 10000,
}) {
  final value = double.tryParse(text.trim());
  if (value == null || !value.isFinite) return null;
  if (value < min || value > max) return null;
  return value;
}
