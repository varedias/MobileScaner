import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/file_manager_service.dart';
import '../../files/recorded_file.dart';
import '../../task/mapping_task_controller.dart';
import '../files/capture_style.dart';
import '../files/file_dialogs.dart';
import '../files/file_state_views.dart';
import '../files/page_header.dart';
import '../files/recorded_file_card.dart';
import 'pcd_viewer_page.dart';

/// 「地图」Tab：本地点云成果（`.pcd`）库（Capture 浅色列表风格）。
///
/// 结构（无说明文案，仅标签 / 数值 / 按钮）：
///  * 白色页头：`地图` + 紧凑摘要（`N 个成果 · 共 X`）+ 刷新；
///  * 白色圆角卡片：点阵图标、文件名、`POINTS n` · 大小 · 修改时间、3 点菜单
///    （分享 / 重命名 / 删除，删除二次确认）；点卡片进入 [PcdViewerPage]；
///  * 空状态：`暂无 PCD 文件`；加载中转圈；失败时 `加载失败` + 重试；
///  * 监听 [MappingTaskController.filesRevision] 自动刷新（普通 tick 不重扫）。
class PcdLibraryPage extends StatefulWidget {
  const PcdLibraryPage({super.key, required this.task});

  /// 全局建图任务控制器（只读取 `outputDirectory` / `filesRevision` 并监听变化）。
  final MappingTaskController task;

  @override
  State<PcdLibraryPage> createState() => _PcdLibraryPageState();
}

class _PcdLibraryPageState extends State<PcdLibraryPage> {
  List<_PcdEntry> _entries = const <_PcdEntry>[];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  String? _directory;
  int _revision = 0;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _directory = widget.task.outputDirectory;
    _revision = widget.task.filesRevision;
    widget.task.addListener(_onTaskChanged);
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant PcdLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.task, widget.task)) {
      oldWidget.task.removeListener(_onTaskChanged);
      widget.task.addListener(_onTaskChanged);
      _directory = widget.task.outputDirectory;
      _revision = widget.task.filesRevision;
      unawaited(_reload());
    }
  }

  @override
  void dispose() {
    widget.task.removeListener(_onTaskChanged);
    super.dispose();
  }

  /// 任务通知：仅当输出目录变化或 `filesRevision` 增加时才重新扫描。
  void _onTaskChanged() {
    if (!mounted) return;
    final dir = widget.task.outputDirectory;
    final revision = widget.task.filesRevision;
    if (dir == _directory && revision == _revision) return;
    _directory = dir;
    _revision = revision;
    unawaited(_reload());
  }

  // ---------------------------------------------------------------------------
  // 数据
  // ---------------------------------------------------------------------------

  /// 重新扫描地图库（首屏 / 刷新 / 下拉 / 版本变化 / 查看器返回）。
  Future<void> _reload() async {
    final seq = ++_loadSeq;
    final directory = widget.task.outputDirectory;
    _directory = directory;
    if (!mounted) return;
    setState(() {
      _error = null;
      if (_entries.isEmpty) {
        _loading = true;
      } else {
        _refreshing = true;
      }
    });
    if (directory == null || directory.trim().isEmpty) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _entries = const <_PcdEntry>[];
        _loading = false;
        _refreshing = false;
      });
      return;
    }
    try {
      final service = FileManagerService(directory);
      final files = await service.listFiles(kind: RecordedFileKind.map);
      final counts = await Future.wait<int?>(
        files.map((file) => service.readPcdPointCount(file.path)),
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _entries = <_PcdEntry>[
          for (var i = 0; i < files.length; i++)
            _PcdEntry(file: files[i], pointCount: counts[i]),
        ];
        _loading = false;
        _refreshing = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = describeFileError(error);
      });
    }
  }

  FileManagerService get _service =>
      FileManagerService(widget.task.outputDirectory ?? _directory ?? '');

  // ---------------------------------------------------------------------------
  // 操作
  // ---------------------------------------------------------------------------

  Future<void> _openViewer(RecordedFile file) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PcdViewerPage(filePath: file.path, fileName: file.name),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _onAction(RecordedFile file, RecordedFileAction action) async {
    switch (action) {
      case RecordedFileAction.share:
        await _share(file);
      case RecordedFileAction.replay:
      case RecordedFileAction.fastPcd:
        break;
      case RecordedFileAction.rename:
        await _rename(file);
      case RecordedFileAction.delete:
        await _delete(file);
    }
  }

  Future<void> _share(RecordedFile file) async {
    try {
      await shareRecordedFile(file);
    } catch (_) {
      if (mounted) showCaptureSnack(context, '分享失败');
    }
  }

  Future<void> _rename(RecordedFile file) async {
    final newBase = await showRenameFileDialog(context, file: file);
    if (newBase == null || !mounted) return;
    final renamed = await _service.renameFile(file, newBase);
    if (!mounted) return;
    if (renamed == null) {
      showCaptureSnack(context, '重命名失败：名称已存在或文件不可用');
      return;
    }
    showCaptureSnack(context, '已重命名为 ${renamed.name}');
    await _reload();
  }

  Future<void> _delete(RecordedFile file) async {
    final confirmed = await confirmDeleteFile(context, file: file);
    if (!confirmed || !mounted) return;
    final deleted = await _service.deleteFile(file);
    if (!mounted) return;
    if (!deleted) {
      showCaptureSnack(context, '删除失败');
      return;
    }
    showCaptureSnack(context, '已删除 ${file.name}');
    await _reload();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final totalBytes = _entries.fold<int>(
      0,
      (sum, entry) => sum + entry.file.bytes,
    );
    final showSummary = !_loading && _error == null;
    return ColoredBox(
      key: const ValueKey<String>('pcd-library-page'),
      color: CaptureColors.surface,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '地图',
              summary: showSummary
                  ? '${_entries.length} 个成果 · 共 ${formatBytes(totalBytes)}'
                  : null,
              summaryKey: const ValueKey<String>('pcd-library-summary'),
              actions: <Widget>[
                CaptureIconButton(
                  key: const ValueKey<String>('pcd-refresh'),
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新地图',
                  onPressed: _refreshing ? null : () => unawaited(_reload()),
                  busy: _refreshing,
                ),
              ],
            ),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const LibraryLoadingView();
    }
    if (_error != null && _entries.isEmpty) {
      return LibraryErrorView(
        key: const ValueKey<String>('pcd-library-error'),
        message: _error!,
        onRetry: () => unawaited(_reload()),
        retryKey: const ValueKey<String>('pcd-error-retry'),
      );
    }
    if (_entries.isEmpty) {
      return const LibraryEmptyView(
        key: ValueKey<String>('pcd-empty'),
        icon: CaptureDotsIcon(size: 40, color: CaptureColors.faint),
        title: '暂无 PCD 文件',
        hint: '建图完成后将显示在这里',
      );
    }
    final list = RefreshIndicator(
      onRefresh: _reload,
      color: CaptureColors.primary,
      backgroundColor: CaptureColors.surface,
      child: ListView.separated(
        key: const ValueKey<String>('pcd-library-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
        itemCount: _entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final entry = _entries[index];
          final file = entry.file;
          return RecordedFileCard(
            key: ValueKey<String>('pcd-card-${file.name}'),
            file: file,
            pointCount: entry.pointCount,
            onTap: () => unawaited(_openViewer(file)),
            onAction: (action) => unawaited(_onAction(file, action)),
          );
        },
      ),
    );
    if (_error == null) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InlineErrorBanner(
          message: _error!,
          onRetry: () => unawaited(_reload()),
          retryKey: const ValueKey<String>('pcd-error-retry'),
        ),
        Expanded(child: list),
      ],
    );
  }
}

/// 地图库列表项：文件模型 + 从 PCD 头解析出的 POINTS 数量（解析失败为 `null`）。
class _PcdEntry {
  const _PcdEntry({required this.file, required this.pointCount});

  final RecordedFile file;
  final int? pointCount;
}
