import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/file_manager_service.dart';
import '../../files/recorded_file.dart';
import '../../task/mapping_task_controller.dart';
import '../library/pcd_viewer_page.dart';
import 'capture_style.dart';
import 'file_dialogs.dart';
import 'file_state_views.dart';
import 'page_header.dart';
import 'recorded_file_card.dart';

/// 可选的文件选择器（测试注入）。
///
/// 返回所选文件的本地路径列表；用户取消返回 `null`；返回空列表表示
/// “选中了文件但没有可用路径”，页面会提示「未能获取文件路径」。
typedef FilePathPicker = Future<List<String>?> Function();

/// 回放测试回调：参数为 `.zz` / `.pcap` 文件的本地路径。
///
/// 由 AppShell 提供：切换到「建图」并开始回放；为 `null` 时隐藏「回放测试」。
typedef ReplayFileCallback = Future<void> Function(String path);

/// 「文件」Tab：本机录包（`.zz` / `.pcap`）与点云成果（`.pcd`）管理器。
///
/// Capture 浅色列表风格（无说明文案）：
///  * 白色页头：`文件` + 紧凑摘要 + 导入 / 刷新图标；
///  * 紧凑筛选：全部 / 录包 / 点云；白色圆角卡片（点阵 / 录包图标、文件名、
///    类别徽标、`POINTS n`、大小、修改时间、3 点菜单）；
///  * 导入：系统文件选择器多选 → [FileManagerService.importFiles]（仅
///    `.zz` / `.pcap` / `.pcd`，重名自动 ` (2)`），结果用短 Toast 提示；
///  * 点 `.pcd` → [PcdViewerPage]；点录包 → 紧凑底部信息弹层（分享 /
///    回放测试 / 重命名 / 删除）；
///  * **回放测试**：仅当传入 [onReplayFile] 时，`.zz` / `.pcap` 卡片的 3 点
///    菜单与信息弹层出现「回放测试」，点击后关闭菜单 / 弹层并 `await` 回调；
///  * 监听 [MappingTaskController.filesRevision] 自动刷新。
class FileManagerPage extends StatefulWidget {
  const FileManagerPage({
    super.key,
    required this.task,
    this.pickFiles,
    this.onReplayFile,
  });

  /// 全局建图任务控制器（只读取 `outputDirectory` / `filesRevision` 并监听变化）。
  final MappingTaskController task;

  /// 测试 / 嵌入用文件选择器覆盖；省略时使用 `FilePicker.platform`。
  final FilePathPicker? pickFiles;

  /// 可选的「回放测试」回调；为 `null` 时隐藏该操作。
  final ReplayFileCallback? onReplayFile;

  @override
  State<FileManagerPage> createState() => _FileManagerPageState();
}

/// 文件列表筛选条件。
enum _FileFilter {
  all('全部', null),
  archive('录包', RecordedFileKind.archive),
  map('点云', RecordedFileKind.map);

  const _FileFilter(this.label, this.kind);

  final String label;
  final RecordedFileKind? kind;
}

class _FileManagerPageState extends State<FileManagerPage> {
  List<_FileEntry> _all = const <_FileEntry>[];
  _FileFilter _filter = _FileFilter.all;

  bool _loading = true;
  bool _refreshing = false;
  bool _importing = false;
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
  void didUpdateWidget(covariant FileManagerPage oldWidget) {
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

  FileManagerService get _service =>
      FileManagerService(widget.task.outputDirectory ?? _directory ?? '');

  bool get _canReplay => widget.onReplayFile != null;

  // ---------------------------------------------------------------------------
  // 数据
  // ---------------------------------------------------------------------------

  /// 重新扫描文件库（首屏 / 刷新 / 下拉 / 版本变化 / 导入后 / 查看器返回）。
  Future<void> _reload() async {
    final seq = ++_loadSeq;
    final directory = widget.task.outputDirectory;
    _directory = directory;
    if (!mounted) return;
    setState(() {
      _error = null;
      if (_all.isEmpty) {
        _loading = true;
      } else {
        _refreshing = true;
      }
    });
    if (directory == null || directory.trim().isEmpty) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _all = const <_FileEntry>[];
        _loading = false;
        _refreshing = false;
      });
      return;
    }
    try {
      final service = FileManagerService(directory);
      final files = await service.listFiles();
      final counts = await Future.wait<int?>(
        files.map(
          (file) => file.isMap
              ? service.readPcdPointCount(file.path)
              : Future<int?>.value(null),
        ),
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _all = <_FileEntry>[
          for (var i = 0; i < files.length; i++)
            _FileEntry(file: files[i], pointCount: counts[i]),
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

  List<_FileEntry> get _visible => _filter.kind == null
      ? _all
      : _all
            .where((entry) => entry.file.kind == _filter.kind)
            .toList(growable: false);

  // ---------------------------------------------------------------------------
  // 导入
  // ---------------------------------------------------------------------------

  /// 调起系统文件选择器（多选、任意类型；入库前再按扩展名过滤）。
  Future<List<String>?> _pickPathsWithPlugin() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.any,
    );
    if (result == null) return null;
    return <String>[
      for (final file in result.files)
        if ((file.path ?? '').trim().isNotEmpty) file.path!.trim(),
    ];
  }

  Future<void> _pickAndImport() async {
    if (_importing) return;
    List<String>? selected;
    try {
      final picker = widget.pickFiles;
      selected = picker != null ? await picker() : await _pickPathsWithPlugin();
    } catch (_) {
      if (mounted) showCaptureSnack(context, '选择文件失败');
      return;
    }
    if (!mounted) return;
    if (selected == null) return; // 用户取消选择
    if (selected.isEmpty) {
      showCaptureSnack(context, '未能获取文件路径');
      return;
    }
    setState(() => _importing = true);
    try {
      final result = await _service.importFiles(selected);
      if (!mounted) return;
      final imported = result.importedCount;
      final skipped = result.skippedCount;
      final failed = result.failedPaths.length;
      final String message;
      if (failed > 0) {
        message = skipped > 0
            ? '导入完成：成功 $imported，失败 $failed，跳过 $skipped'
            : '导入完成：成功 $imported，失败 $failed';
      } else if (imported == 0) {
        message = '没有可导入的文件';
      } else if (skipped > 0) {
        message = '已导入 $imported 个文件，跳过 $skipped 个';
      } else {
        message = '已导入 $imported 个文件';
      }
      showCaptureSnack(context, message);
      await _reload();
    } catch (_) {
      if (mounted) showCaptureSnack(context, '导入失败');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // 文件操作
  // ---------------------------------------------------------------------------

  Future<void> _openViewer(RecordedFile file) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PcdViewerPage(filePath: file.path, fileName: file.name),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _onTapFile(RecordedFile file) async {
    if (file.isMap) {
      await _openViewer(file);
      return;
    }
    await _showArchiveSheet(file);
  }

  Future<void> _onAction(RecordedFile file, RecordedFileAction action) async {
    switch (action) {
      case RecordedFileAction.share:
        await _share(file);
      case RecordedFileAction.replay:
        await _replay(file);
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

  /// 回放测试：把录包路径交给宿主（AppShell 切到「建图」并开始回放）。
  Future<void> _replay(RecordedFile file) async {
    final callback = widget.onReplayFile;
    if (callback == null || !file.isArchive) return;
    try {
      await callback(file.path);
    } catch (_) {
      if (mounted) showCaptureSnack(context, '回放失败');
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

  /// 录包的底部信息弹层：名称、大小、修改时间、位置 + 分享 / 回放测试 /
  /// 重命名 / 删除。
  Future<void> _showArchiveSheet(RecordedFile file) async {
    final action = await showModalBottomSheet<RecordedFileAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: CaptureColors.surface,
      barrierColor: const Color(0x42000000),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ArchiveInfoSheet(file: file, showReplay: _canReplay),
    );
    if (action == null || !mounted) return;
    await _onAction(file, action);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final totalBytes = _all.fold<int>(
      0,
      (sum, entry) => sum + entry.file.bytes,
    );
    final showSummary = !_loading && _error == null;
    return ColoredBox(
      key: const ValueKey<String>('file-manager-page'),
      color: CaptureColors.surface,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '文件',
              summary: showSummary
                  ? '共 ${_all.length} 个文件 · ${formatBytes(totalBytes)}'
                  : null,
              summaryKey: const ValueKey<String>('files-summary'),
              actions: <Widget>[
                CaptureIconButton(
                  key: const ValueKey<String>('files-import'),
                  icon: Icons.file_download_outlined,
                  tooltip: '导入文件',
                  semanticLabel: '导入文件（.zz / .pcap / .pcd）',
                  onPressed: _importing
                      ? null
                      : () => unawaited(_pickAndImport()),
                  busy: _importing,
                ),
                CaptureIconButton(
                  key: const ValueKey<String>('files-refresh'),
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新文件',
                  onPressed: _refreshing ? null : () => unawaited(_reload()),
                  busy: _refreshing,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final filter in _FileFilter.values)
                    _FilterChip(
                      key: ValueKey<String>('files-filter-${filter.name}'),
                      label: filter.label,
                      selected: _filter == filter,
                      onTap: () => setState(() => _filter = filter),
                    ),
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
      return const LibraryLoadingView();
    }
    if (_error != null && _all.isEmpty) {
      return LibraryErrorView(
        key: const ValueKey<String>('files-error'),
        message: _error!,
        onRetry: () => unawaited(_reload()),
        retryKey: const ValueKey<String>('files-error-retry'),
      );
    }
    final visible = _visible;
    if (visible.isEmpty) {
      final hasOtherKinds = _filter != _FileFilter.all && _all.isNotEmpty;
      final String emptyTitle = switch (_filter) {
        _FileFilter.all => '暂无文件',
        _FileFilter.archive => '暂无录包文件',
        _FileFilter.map => '暂无 PCD 文件',
      };
      return LibraryEmptyView(
        key: const ValueKey<String>('files-empty'),
        title: emptyTitle,
        secondaryLabel: hasOtherKinds ? '查看全部' : null,
        secondaryKey: const ValueKey<String>('files-empty-show-all'),
        onSecondary: hasOtherKinds
            ? () => setState(() => _filter = _FileFilter.all)
            : null,
      );
    }
    final list = RefreshIndicator(
      onRefresh: _reload,
      color: CaptureColors.primary,
      backgroundColor: CaptureColors.surface,
      child: ListView.separated(
        key: const ValueKey<String>('files-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
        itemCount: visible.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final entry = visible[index];
          final file = entry.file;
          return RecordedFileCard(
            key: ValueKey<String>('file-card-${file.name}'),
            file: file,
            pointCount: entry.pointCount,
            showReplay: _canReplay,
            onTap: () => unawaited(_onTapFile(file)),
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
          retryKey: const ValueKey<String>('files-error-retry'),
        ),
        Expanded(child: list),
      ],
    );
  }
}

/// 文件列表项：文件模型 + 点云文件的 POINTS 数量（录包为 `null`）。
class _FileEntry {
  const _FileEntry({required this.file, required this.pointCount});

  final RecordedFile file;
  final int? pointCount;
}

/// 紧凑 Capture 筛选胶囊（选中：浅蓝底 + 主色粗体；未选中：白底灰字）。
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '筛选：$label',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? CaptureColors.activeFill : CaptureColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CaptureRadii.chip),
            side: BorderSide(
              color: selected ? CaptureColors.activeFill : CaptureColors.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  height: 1.2,
                  color: selected ? CaptureColors.primary : CaptureColors.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 录包详情底部弹层（Capture 浅色、紧凑）。选择操作后以
/// [RecordedFileAction] 关闭弹层，由页面执行。
class _ArchiveInfoSheet extends StatelessWidget {
  const _ArchiveInfoSheet({required this.file, required this.showReplay});

  final RecordedFile file;
  final bool showReplay;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 8, 18, 14 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: CaptureColors.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: CaptureColors.bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    size: 21,
                    color: CaptureColors.text,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    file.name,
                    key: const ValueKey<String>('archive-sheet-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: CaptureColors.text,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                CaptureIconButton(
                  key: const ValueKey<String>('archive-sheet-close'),
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  semanticLabel: '关闭录包信息',
                  onPressed: () => Navigator.of(context).pop(),
                  size: 38,
                  iconSize: 21,
                  color: CaptureColors.muted,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              key: const ValueKey<String>('archive-info-card'),
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              decoration: BoxDecoration(
                color: CaptureColors.bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _SheetInfoRow(label: '大小', value: file.formattedSize),
                  _SheetInfoRow(label: '修改时间', value: file.detailedTime),
                  _SheetInfoRow(label: '位置', value: file.path, mono: true),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                CapturePillButton(
                  key: const ValueKey<String>('archive-sheet-share'),
                  label: '分享',
                  icon: Icons.ios_share_rounded,
                  tone: CaptureButtonTone.surface,
                  height: 40,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.share),
                ),
                if (showReplay && file.isArchive)
                  CapturePillButton(
                    key: const ValueKey<String>('archive-sheet-replay'),
                    label: '回放测试',
                    icon: Icons.play_circle_outline_rounded,
                    height: 40,
                    onPressed: () =>
                        Navigator.of(context).pop(RecordedFileAction.replay),
                  ),
                CapturePillButton(
                  key: const ValueKey<String>('archive-sheet-rename'),
                  label: '重命名',
                  icon: Icons.drive_file_rename_outline_rounded,
                  tone: CaptureButtonTone.surface,
                  height: 40,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.rename),
                ),
                CapturePillButton(
                  key: const ValueKey<String>('archive-sheet-delete'),
                  label: '删除',
                  icon: Icons.delete_outline_rounded,
                  tone: CaptureButtonTone.danger,
                  height: 40,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 弹层内的「标签 : 值」信息行；长路径自动换行。
class _SheetInfoRow extends StatelessWidget {
  const _SheetInfoRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 70,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: CaptureColors.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: mono
                  ? const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                      color: CaptureColors.textSoft,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    )
                  : const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                      color: CaptureColors.text,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
