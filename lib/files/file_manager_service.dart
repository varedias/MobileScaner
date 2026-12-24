/// 本地文件库服务：列出 / 统计 / 导入 / 重命名 / 删除录包与点云成果。
///
/// 从 Capture 原版 `services/file_manager_service.dart` 精简移植：
///  * 只管理任务输出目录下的 `.zz` / `.pcap`（录包）与 `.pcd`（点云）；
///  * 不包含任何上传、登录、服务器或网络逻辑；
///  * 所有操作直接作用于本地文件系统，失败时返回 `false` / `null` 或记录到
///    [FileImportResult.failedPaths]，不向调用方抛异常（目录列举异常除外）。
library;

import 'dart:convert';
import 'dart:io';

import 'recorded_file.dart';

/// 一次批量导入的结果。
///
/// 恒有 `importedCount + skippedCount + failedPaths.length == 请求路径数`。
class FileImportResult {
  const FileImportResult({
    required this.importedCount,
    required this.skippedCount,
    required this.failedPaths,
    this.importedNames = const <String>[],
  });

  /// 成功复制到文件库的文件数量。
  final int importedCount;

  /// 被跳过的数量：空路径、文件不存在、不支持的扩展名或临时文件。
  final int skippedCount;

  /// 复制过程中出错的源路径。
  final List<String> failedPaths;

  /// 成功导入后的目标文件名（可能因重名而带 ` (2)` 后缀）。
  final List<String> importedNames;

  /// 是否有复制失败的文件。
  bool get hasFailures => failedPaths.isNotEmpty;

  /// 请求导入的总路径数。
  int get totalRequested => importedCount + skippedCount + failedPaths.length;

  @override
  String toString() =>
      'FileImportResult(imported: $importedCount, skipped: $skippedCount, '
      'failed: ${failedPaths.length})';
}

/// 是否为可导入文件库的文件名（`.zz` / `.pcap` / `.pcd`，忽略大小写）。
///
/// 纯函数：不访问文件系统。隐藏文件、临时文件与其它扩展名返回 `false`。
bool isSupportedImportName(String name) => isSupportedRecordedName(name);

/// 从 PCD 文件头文本中解析 `POINTS` 数量；找不到或格式异常时返回 `null`。
///
/// 纯函数，供 [FileManagerService.readPcdPointCount] 与单元测试使用。
int? parsePcdPointCountFromHeader(String headerText) {
  final match = RegExp(
    r'^\s*POINTS\s+(\d+)\s*$',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(headerText);
  if (match == null) return null;
  final value = int.tryParse(match.group(1)!);
  if (value == null || value < 0) return null;
  return value;
}

/// 文件库操作服务。每个实例绑定一个固定目录（[directory]）。
///
/// 页面在 `task.outputDirectory` 变化时会重新创建实例；目录不存在时
/// [listFiles] 返回空列表，[importFiles] 会按需创建目录。
class FileManagerService {
  FileManagerService(this.directory);

  /// 文件库根目录（任务输出目录）。
  final String directory;

  /// 读取 PCD 文件头时最多探测的字节数（PCD 头通常只有几百字节）。
  static const int _pcdHeaderProbeBytes = 16 * 1024;

  // ---------------------------------------------------------------------------
  // 列表 / 统计
  // ---------------------------------------------------------------------------

  /// 列出文件库中的录包与点云文件，按修改时间从新到旧排序（同时间按名称）。
  ///
  /// * 目录不存在（尚未建图 / 尚未初始化）时返回空列表；
  /// * 只返回普通文件，忽略子目录、隐藏文件、临时文件与不支持的扩展名；
  /// * [kind] 非空时只返回该类文件（地图库只取 `.pcd`，录包筛选只取录包）。
  Future<List<RecordedFile>> listFiles({RecordedFileKind? kind}) async {
    final dir = Directory(directory);
    if (directory.trim().isEmpty || !await dir.exists()) {
      return const <RecordedFile>[];
    }
    final files = <RecordedFile>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = fileNameOf(entity.path);
      if (!_isVisibleLibraryName(name)) continue;
      final fileKind = RecordedFile.kindForName(name);
      if (fileKind == null) continue;
      if (kind != null && fileKind != kind) continue;
      final file = await RecordedFile.fromFile(entity, kind: fileKind);
      if (file != null) files.add(file);
    }
    files.sort((a, b) {
      final byTime = b.modifiedAt.compareTo(a.modifiedAt);
      return byTime != 0 ? byTime : a.name.compareTo(b.name);
    });
    return files;
  }

  /// 文件库中所有受支持文件的总字节数。
  Future<int> totalBytes() async {
    final files = await listFiles();
    return files.fold<int>(0, (sum, file) => sum + file.bytes);
  }

  // ---------------------------------------------------------------------------
  // 导入
  // ---------------------------------------------------------------------------

  /// 把 [sourcePaths] 指向的受支持文件复制到文件库。
  ///
  /// * 只接受 `.zz` / `.pcap` / `.pcd`；其它扩展名、空路径或不存在的文件
  ///   计入 `skippedCount`，不会中断批次；
  /// * 目标重名时自动改名为 `name (2).ext`、`name (3).ext` …；
  /// * 单个文件复制失败记入 `failedPaths`，继续处理其余文件；
  /// * 保留原始扩展名与文件内容；源文件保持不动（复制而非移动）。
  Future<FileImportResult> importFiles(List<String> sourcePaths) async {
    if (directory.trim().isEmpty) {
      return FileImportResult(
        importedCount: 0,
        skippedCount: 0,
        failedPaths: List<String>.unmodifiable(sourcePaths),
      );
    }
    final targetDir = Directory(directory);
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    var imported = 0;
    var skipped = 0;
    final failed = <String>[];
    final importedNames = <String>[];

    for (final sourcePath in sourcePaths) {
      try {
        final trimmed = sourcePath.trim();
        if (trimmed.isEmpty) {
          skipped++;
          continue;
        }
        final sourceFile = File(trimmed);
        if (!await sourceFile.exists()) {
          skipped++;
          continue;
        }
        final sourceName = fileNameOf(trimmed);
        if (!_isVisibleLibraryName(sourceName) ||
            !isSupportedImportName(sourceName)) {
          skipped++;
          continue;
        }
        final targetPath = await _resolveNonConflictPath(sourceName);
        await sourceFile.copy(targetPath);
        imported++;
        importedNames.add(fileNameOf(targetPath));
      } catch (_) {
        failed.add(sourcePath);
      }
    }

    return FileImportResult(
      importedCount: imported,
      skippedCount: skipped,
      failedPaths: List<String>.unmodifiable(failed),
      importedNames: List<String>.unmodifiable(importedNames),
    );
  }

  // ---------------------------------------------------------------------------
  // 删除 / 重命名
  // ---------------------------------------------------------------------------

  /// 删除 [file]；文件不存在或删除失败返回 `false`。
  Future<bool> deleteFile(RecordedFile file) async {
    try {
      final target = File(file.path);
      if (!await target.exists()) return false;
      await target.delete();
      return true;
    } on FileSystemException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 用 [newBaseName] 重命名 [file]，保留原扩展名。
  ///
  /// 行为：
  ///  * 自动去掉用户误输入的原扩展名（`new.pcd` → `new.pcd`，而不是
  ///    `new.pcd.pcd`）；扩展名本身保持原有大小写；
  ///  * 主文件名为空、含非法字符（`\ / : * ? " < > |`）等 → 返回 `null`；
  ///  * 与现有其它文件重名 → 返回 `null`（不覆盖）；目标就是自己（同名）
  ///    视为成功，原样返回 [file]；
  ///  * 文件不存在或重命名失败 → 返回 `null`；
  ///  * 成功时返回更新后的 [RecordedFile]（名称、路径、修改时间为最新值）。
  Future<RecordedFile?> renameFile(
    RecordedFile file,
    String newBaseName,
  ) async {
    final source = File(file.path);
    if (!await source.exists()) return null;

    final dot = file.name.lastIndexOf('.');
    final rawExtension = dot > 0 ? file.name.substring(dot + 1) : '';
    var base = newBaseName.trim();

    // 用户把扩展名也输进来了：先剥掉，再统一按原扩展名拼回。
    if (rawExtension.isNotEmpty &&
        base.toLowerCase().endsWith('.${rawExtension.toLowerCase()}')) {
      base = base.substring(0, base.length - rawExtension.length - 1).trim();
    }
    if (!isValidRecordedBaseName(base)) return null;

    // 同名：直接视为成功（幂等），不触碰文件系统。
    if (base == file.baseName) return file;

    final targetName = rawExtension.isEmpty ? base : '$base.$rawExtension';
    final targetPath = _join(directory, targetName);
    if (targetPath != source.path) {
      final target = File(targetPath);
      if (await target.exists() || await Directory(targetPath).exists()) {
        return null;
      }
    }
    try {
      final renamed = await source.rename(targetPath);
      final updated = await RecordedFile.fromFile(renamed, kind: file.kind);
      return updated ?? file;
    } on FileSystemException {
      return null;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // PCD 头解析
  // ---------------------------------------------------------------------------

  /// 读取 PCD 文件头中的 `POINTS` 数量（最多读取前 16 KB 头部）。
  ///
  /// 文件不存在、不是 PCD 或没有 `POINTS` 行时返回 `null`。
  Future<int?> readPcdPointCount(String path) async {
    RandomAccessFile? reader;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      reader = await file.open();
      final length = await reader.length();
      if (length <= 0) return null;
      final toRead = length < _pcdHeaderProbeBytes
          ? length
          : _pcdHeaderProbeBytes;
      final bytes = await reader.read(toRead);
      // PCD 头是 ASCII 文本；用 latin1 无损解码前 16 KB（即使后面是二进制数据）。
      return parsePcdPointCountFromHeader(
        latin1.decode(bytes, allowInvalid: true),
      );
    } catch (_) {
      return null;
    } finally {
      try {
        await reader?.close();
      } catch (_) {
        // 关闭失败无需影响结果。
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 内部辅助
  // ---------------------------------------------------------------------------

  /// 是否为文件库应展示 / 可导入的普通文件名（排除隐藏与临时文件）。
  bool _isVisibleLibraryName(String name) {
    if (name.isEmpty || name.startsWith('.') || name.startsWith('~')) {
      return false;
    }
    final lower = name.toLowerCase();
    if (lower.endsWith('~') ||
        lower.endsWith('.tmp') ||
        lower.endsWith('.part') ||
        lower.endsWith('.download') ||
        lower.endsWith('.crdownload')) {
      return false;
    }
    return true;
  }

  /// 返回不冲突的目标路径：重名时依次尝试 `name (2).ext`、`name (3).ext` …
  Future<String> _resolveNonConflictPath(String originalName) async {
    final dot = originalName.lastIndexOf('.');
    final base = dot > 0 ? originalName.substring(0, dot) : originalName;
    final extension = dot > 0 ? originalName.substring(dot) : '';

    var candidate = _join(directory, originalName);
    var index = 2;
    while (await File(candidate).exists() ||
        await Directory(candidate).exists()) {
      candidate = _join(directory, '$base ($index)$extension');
      index++;
    }
    return candidate;
  }

  String _join(String dir, String name) {
    if (dir.endsWith('/') || dir.endsWith('\\')) return '$dir$name';
    final separator = Platform.pathSeparator;
    return '$dir$separator$name';
  }
}
