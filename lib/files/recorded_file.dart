/// 本地文件库的数据模型：录包（`.zz` / `.pcap`）与点云成果（`.pcd`）。
///
/// 文件库位于建图任务的输出目录（`MappingTaskController.outputDirectory`），
/// 页面只通过 [RecordedFile] 展示与操作文件，不直接解析路径。
library;

import 'dart:io';

import '../core/formatters.dart';

/// 文件库中支持的文件类别。
enum RecordedFileKind {
  /// 录包：`.zz`（PCAP 封装）或 `.pcap`（原始 PCAP）。
  archive,

  /// 点云成果：`.pcd`（可在 PCD 查看器中打开）。
  map,
}

/// [RecordedFileKind] 的中文短标签。
extension RecordedFileKindLabel on RecordedFileKind {
  /// `录包` / `点云`。
  String get label => switch (this) {
    RecordedFileKind.archive => '录包',
    RecordedFileKind.map => '点云',
  };
}

/// 文件库中的一个已落盘文件。
///
/// 由 [FileManagerService.listFiles] 创建；[bytes] / [modifiedAt] 来自文件
/// 系统 stat，列表刷新时会重新读取。
class RecordedFile {
  const RecordedFile({
    required this.path,
    required this.name,
    required this.kind,
    required this.bytes,
    required this.modifiedAt,
  });

  /// 绝对路径（用于打开查看器、分享、重命名、删除）。
  final String path;

  /// 文件名（含扩展名），例如 `L_20261224_140831_H.pcd`。
  final String name;

  /// 文件类别（录包 / 点云）。
  final RecordedFileKind kind;

  /// 文件大小（字节）。
  final int bytes;

  /// 最后修改时间（本地时区）。
  final DateTime modifiedAt;

  /// 小写扩展名（不含点），例如 `pcd`、`zz`、`pcap`。
  String get extension {
    final index = name.lastIndexOf('.');
    if (index <= 0 || index == name.length - 1) return '';
    return name.substring(index + 1).toLowerCase();
  }

  /// 不含扩展名的文件名（重命名对话框的初始值）。
  String get baseName {
    final index = name.lastIndexOf('.');
    if (index <= 0) return name;
    return name.substring(0, index);
  }

  /// 是否点云成果（`.pcd`）。
  bool get isMap => kind == RecordedFileKind.map;

  /// 是否录包（`.zz` / `.pcap`）。
  bool get isArchive => kind == RecordedFileKind.archive;

  /// 列表徽标文案：`点云 · PCD`、`录包 · ZZ`、`录包 · PCAP`。
  String get displayLabel => switch (kind) {
    RecordedFileKind.map => '点云 · PCD',
    RecordedFileKind.archive => extension == 'pcap' ? '录包 · PCAP' : '录包 · ZZ',
  };

  /// 详情说明（文件信息面板 / 底部弹层使用）。
  String get detailedLabel => switch (extension) {
    'zz' => '录包文件（PCAP 封装为 .zz）',
    'pcap' => '录包文件（原始 PCAP 数据）',
    'pcd' => 'PCD 点云成果',
    _ => '文件',
  };

  /// 人类可读大小，例如 `4.42 MB`。
  String get formattedSize => formatBytes(bytes);

  /// 紧凑修改时间，例如 `2026-12-24 14:08`。
  String get formattedTime => formatLocalDate(modifiedAt);

  /// 精确修改时间（含秒），例如 `2026-12-24 14:08:31`。
  String get detailedTime => formatLocalDateTime(modifiedAt);

  /// 根据文件名推断类别；不支持的扩展名返回 `null`。
  ///
  /// 只按扩展名判断（`.zz` / `.pcap` → 录包，`.pcd` → 点云），隐藏文件名
  /// （以 `.` 开头）与临时文件返回 `null`。
  static RecordedFileKind? kindForName(String name) {
    if (!isSupportedRecordedName(name)) return null;
    final lower = name.toLowerCase();
    if (lower.endsWith('.pcd')) return RecordedFileKind.map;
    return RecordedFileKind.archive;
  }

  /// 从真实文件构造模型；文件不存在或 stat 失败时返回 `null`。
  ///
  /// [kind] 省略时按文件名推断；仍无法判断时返回 `null`。
  static Future<RecordedFile?> fromFile(
    File file, {
    RecordedFileKind? kind,
  }) async {
    final name = fileNameOf(file.path);
    final resolvedKind = kind ?? kindForName(name);
    if (resolvedKind == null) return null;
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return RecordedFile(
        path: file.path,
        name: name,
        kind: resolvedKind,
        bytes: stat.size,
        modifiedAt: stat.modified,
      );
    } on FileSystemException {
      return null;
    }
  }

  @override
  String toString() => 'RecordedFile($name, $kind, $bytes bytes)';
}

/// 取路径最后一段（兼容 `/` 与 `\`）。
String fileNameOf(String path) {
  final normalized = path.replaceAll('\\', '/');
  final trimmed = normalized.endsWith('/')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  final index = trimmed.lastIndexOf('/');
  return index < 0 ? trimmed : trimmed.substring(index + 1);
}

/// 是否为文件库支持的文件名：`.zz` / `.pcap`（录包）或 `.pcd`（点云）。
///
/// 纯函数，不访问文件系统。要求：非空、不以 `.` 开头（隐藏文件）、包含
/// 非空主文件名、扩展名精确为三者之一（大小写不敏感）。
bool isSupportedRecordedName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed != name) return false;
  final lower = trimmed.toLowerCase();
  final String ext;
  if (lower.endsWith('.pcd')) {
    ext = 'pcd';
  } else if (lower.endsWith('.zz')) {
    ext = 'zz';
  } else if (lower.endsWith('.pcap')) {
    ext = 'pcap';
  } else {
    return false;
  }
  if (lower.startsWith('.') || lower.startsWith('~') || lower.endsWith('~')) {
    return false;
  }
  // 主文件名必须非空（排除 `.pcd` / `..pcd` 之类的隐藏 / 异常名称）。
  final stem = lower.substring(0, lower.length - ext.length - 1);
  if (stem.trim().isEmpty) return false;
  // 临时文件后缀（如 `x.tmp.pcd` / `x.part.pcd`）不属于文件库。
  if (stem.endsWith('.tmp') || stem.endsWith('.part')) return false;
  return true;
}

/// 校验"重命名后的主文件名"（不含扩展名）是否合法；合法返回 `null`，
/// 否则返回可直接展示的中文错误文案。
///
/// 规则：非空；不超过 120 个字符；不能是 `.` / `..`；不能以 `.` 开头或
/// 以空格 / 点结尾；不能包含 Windows / Android 文件系统非法字符
/// `\ / : * ? " < > |` 或控制字符；不能是 Windows 保留设备名。
String? recordedFileBaseNameError(String rawBaseName) {
  final base = rawBaseName.trim();
  if (base.isEmpty) return '请输入文件名';
  if (base == '.' || base == '..') return '文件名无效';
  if (base.startsWith('.')) return '文件名不能以点开头';
  if (base.endsWith('.') || base.endsWith(' ')) return '文件名不能以空格或点结尾';
  if (base.length > 120) return '文件名不能超过 120 个字符';
  if (RegExp(r'[\\/:*?"<>|]').hasMatch(base)) {
    return r'文件名不能包含 \ / : * ? " < > |';
  }
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(base)) return '文件名不能包含控制字符';
  final stem = base.contains('.') ? base.substring(0, base.indexOf('.')) : base;
  const reserved = <String>{
    'CON', 'PRN', 'AUX', 'NUL', //
    'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
    'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
  };
  if (reserved.contains(stem.toUpperCase())) return '该文件名不可用，请更换名称';
  return null;
}

/// [recordedFileBaseNameError] 的布尔形式。
bool isValidRecordedBaseName(String rawBaseName) =>
    recordedFileBaseNameError(rawBaseName) == null;
