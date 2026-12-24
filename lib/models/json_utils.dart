/// Small, defensive JSON coercion helpers shared by the bridge models.
///
/// The Android side occasionally evolves ahead of the Flutter client and
/// numbers may arrive as strings (or `null`) in older builds. Every helper
/// returns a sensible fallback instead of throwing, so a single unexpected
/// field can never take down the whole status poll.
library;

/// Coerces [value] to a `bool`, accepting `true`/`false`, `0`/`1` and strings.
bool jsonBool(Object? value, {bool fallback = false}) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    switch (value.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'yes':
        return true;
      case 'false':
      case '0':
      case 'no':
        return false;
    }
  }
  return fallback;
}

/// Coerces [value] to an `int`; non-finite numbers and garbage use [fallback].
int jsonInt(Object? value, {int fallback = 0}) {
  final result = jsonIntOrNull(value);
  return result ?? fallback;
}

/// Like [jsonInt] but returns `null` when the value cannot be interpreted.
int? jsonIntOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.isFinite ? value.round() : null;
  if (value is String) {
    final text = value.trim();
    final asInt = int.tryParse(text);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(text);
    if (asDouble != null && asDouble.isFinite) return asDouble.round();
  }
  return null;
}

/// Coerces [value] to a finite `double`; anything else uses [fallback].
double jsonDouble(Object? value, {double fallback = 0}) {
  return jsonDoubleOrNull(value) ?? fallback;
}

/// Like [jsonDouble] but returns `null` for missing / non-finite values.
///
/// This is the right choice for optional telemetry such as `scanSeconds`,
/// where "absent" must stay distinguishable from `0`.
double? jsonDoubleOrNull(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

/// Coerces [value] to a `String`, falling back for maps and lists.
String jsonString(Object? value, {String fallback = ''}) {
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  return fallback;
}

/// Returns [value] as a string-keyed map, or an empty map.
Map<String, dynamic> jsonMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  return const <String, dynamic>{};
}

/// Returns [value] as a list, or an empty list.
List<dynamic> jsonList(Object? value) =>
    value is List ? value : const <dynamic>[];

/// Coerces a list of numbers (e.g. a 3D position) to finite doubles.
List<double> jsonDoubleList(Object? value) {
  final result = <double>[];
  for (final item in jsonList(value)) {
    final number = jsonDoubleOrNull(item);
    if (number != null) result.add(number);
  }
  return result;
}
