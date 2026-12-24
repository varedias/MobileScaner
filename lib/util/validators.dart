/// Input validation shared by the project and radar-connection forms.
library;

final RegExp _ipv4Pattern = RegExp(
  r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$',
);

/// Whether [value] is a dotted-quad IPv4 address (each octet 0–255).
bool isValidIpv4(String value) {
  final match = _ipv4Pattern.firstMatch(value.trim());
  if (match == null) return false;
  for (var i = 1; i <= 4; i++) {
    final octet = int.tryParse(match.group(i)!);
    if (octet == null || octet < 0 || octet > 255) return false;
  }
  return true;
}

/// Returns a Chinese validation message for a radar IP field, or `null` when
/// valid. The Mid-360 address is required.
String? validateLidarIp(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return '请输入雷达 IP';
  if (!isValidIpv4(text)) return '请输入有效的 IPv4 地址，例如 192.168.1.100';
  return null;
}

/// Returns a Chinese validation message for the optional phone IPv4 field.
/// Blank means "auto-select"; `null` means valid.
String? validateOptionalHostIp(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return null;
  if (!isValidIpv4(text)) return '请输入有效的 IPv4 地址，或留空自动选择';
  return null;
}

/// Maximum allowed project-name length (characters after trimming).
const int kMaxProjectNameLength = 80;

/// Returns a Chinese validation message for a project name, or `null`.
String? validateProjectName(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return '请输入工程名称';
  if (text.length > kMaxProjectNameLength) {
    return '工程名称不能超过 $kMaxProjectNameLength 个字符';
  }
  return null;
}
