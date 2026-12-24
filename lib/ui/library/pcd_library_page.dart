import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/file_manager_service.dart';
import '../../files/recorded_file.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';
import '../files/file_dialogs.dart';
import '../files/file_state_views.dart';
import '../files/page_header.dart';
import '../files/recorded_file_card.dart';
import '../widgets/pt_buttons.dart';
import 'pcd_viewer_page.dart';

/// 「地图」Tab：本地点云成果（`.pcd`）库。
///
/// 数据来源：`task.outputDirectory` 下的 PCD 文件，通过 [FileManagerService]
/// 读取；监听 [MappingTaskController.filesRevision] —— 建图任务写出新成果时
/// 自动刷新，其它状态 tick 不会触发重复扫描。页面每次出现 / 下拉 / 点击刷新
/// 也会重新读取，并根据 PCD 文件头展示 `POINTS` 数量。
///
/// 卡片操作：点击进入 [PcdViewerPage]；「更多」菜单支持分享、重命名、删除
/// （删除有二次确认）。所有操作只涉及本机文件，不包含上传 / 登录 / 服务器。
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

  /// 最近一次扫描时任务的输出目录与文件版本号（用于避免无关重建触发刷新）。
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

  /// 重新扫描地图库（首屏 / 刷新按钮 / 下拉 / 版本变化 / 查看器返回）。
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
        _error = '读取地图库失败：${describeFileError(error)}';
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
    // 返回后刷新一次（文件可能在别处被改动；当前查看器本身不删除文件）。
    if (mounted) await _reload();
  }

  Future<void> _onAction(RecordedFile file, RecordedFileAction action) async {
    switch (action) {
      case RecordedFileAction.share:
        await _share(file);
      case RecordedFileAction.rename:
        await _rename(file);
      case RecordedFileAction.delete:
        await _delete(file);
    }
  }

  Future<void> _share(RecordedFile file) async {
    try {
      await shareRecordedFile(file);
    } catch (error) {
      if (mounted) _snack('分享失败：${describeFileError(error)}');
    }
  }

  Future<void> _rename(RecordedFile file) async {
    final newBase = await showRenameFileDialog(context, file: file);
    if (newBase == null || !mounted) return;
    final renamed = await _service.renameFile(file, newBase);
    if (!mounted) return;
    if (renamed == null) {
      _snack('重命名失败：名称已存在或文件不可用');
      return;
    }
    _snack('已重命名为 ${renamed.name}');
    await _reload();
  }

  Future<void> _delete(RecordedFile file) async {
    final confirmed = await confirmDeleteFile(context, file: file);
    if (!confirmed || !mounted) return;
    final deleted = await _service.deleteFile(file);
    if (!mounted) return;
    if (!deleted) {
      _snack('删除失败：文件可能已被移动或删除');
      return;
    }
    _snack('已删除 ${file.name}');
    await _reload();
  }

  void _snack(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
      ),
    );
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
      color: PtColors.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '地图库',
              subtitle: 'PCD 成果 · 本地点云地图',
              trailing: PtIconButton(
                key: const ValueKey<String>('pcd-refresh'),
                icon: Icons.refresh_rounded,
                tooltip: '刷新地图库',
                onPressed: _refreshing ? null : () => unawaited(_reload()),
                background: PtColors.surfaceRaised,
                borderColor: PtColors.border,
              ),
            ),
            if (showSummary)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.layers_outlined,
                      size: 14,
                      color: PtColors.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_entries.length} 个成果 · 共 ${formatBytes(totalBytes)}',
                        key: const ValueKey<String>('pcd-library-summary'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PtText.muted.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: PtColors.textSoft,
                        ),
                      ),
                    ),
                    if (_refreshing) ...<Widget>[
                      const SizedBox(width: 8),
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                    ],
                  ],
                ),
              ),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const LibraryLoadingView(message: '正在读取地图库…');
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
      return LibraryEmptyView(
        key: const ValueKey<String>('pcd-empty'),
        icon: Icons.terrain_rounded,
        title: '还没有 PCD 建图成果',
        hint: '到「建图」开始实时建图，完成后 PCD 成果会出现在这里。\n也可以到「文件」页从设备导入 .pcd 文件。',
        actionLabel: '刷新',
        actionIcon: Icons.refresh_rounded,
        actionKey: const ValueKey<String>('pcd-empty-refresh'),
        onAction: () => unawaited(_reload()),
      );
    }
    final list = RefreshIndicator(
      onRefresh: _reload,
      color: PtColors.accent,
      backgroundColor: PtColors.surfaceRaised,
      child: ListView.separated(
        key: const ValueKey<String>('pcd-library-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 28),
        itemCount: _entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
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
