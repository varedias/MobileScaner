import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/file_manager_service.dart';
import '../../files/recorded_file.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';
import '../library/pcd_viewer_page.dart';
import '../widgets/panel_widgets.dart';
import '../widgets/pt_buttons.dart';
import 'file_dialogs.dart';
import 'file_state_views.dart';
import 'page_header.dart';
import 'recorded_file_card.dart';

/// 可选的文件选择器（测试注入）。
///
/// 返回所选文件的本地路径列表；用户取消返回 `null`；返回空列表表示
/// “选中了文件但没有可用路径”，页面会提示「未能获取文件路径」。
/// 省略时使用系统文件选择器（`FilePicker.platform.pickFiles`）。
typedef FilePathPicker = Future<List<String>?> Function();

/// 「文件」Tab：本机录包（`.zz` / `.pcap`）与点云成果（`.pcd`）管理器。
///
/// 功能（全部本地，无上传 / 登录 / 服务器）：
///  * 列出 `task.outputDirectory` 下的录包与点云，显示数量 / 总大小；
///  * 筛选：全部 / 录包 / 点云；下拉或点刷新重新扫描；
///  * 导入：系统文件选择器多选 → [FileManagerService.importFiles]，
///    仅接受 `.zz` / `.pcap` / `.pcd`，重名自动加 ` (2)` 后缀，结果用
///    SnackBar 汇总（成功 / 跳过 / 失败）；
///  * 点击 `.pcd` → [PcdViewerPage]；点击录包 → 底部信息弹层（分享 / 重命名 /
///    删除）；
///  * 卡片「更多」菜单：分享（`share_plus`）、重命名（内联校验）、删除
///    （二次确认）；
///  * 监听 [MappingTaskController.filesRevision]：建图任务写出新文件时自动
///    刷新，其它 tick 不触发重复扫描。
class FileManagerPage extends StatefulWidget {
  const FileManagerPage({super.key, required this.task, this.pickFiles});

  /// 全局建图任务控制器（只读取 `outputDirectory` / `filesRevision` 并监听变化）。
  final MappingTaskController task;

  /// 测试 / 嵌入用文件选择器覆盖；省略时使用 `FilePicker.platform`。
  final FilePathPicker? pickFiles;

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
        _error = '读取文件列表失败：${describeFileError(error)}';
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
    } catch (error) {
      if (mounted) _snack('选择文件失败：${describeFileError(error)}');
      return;
    }
    if (!mounted) return;
    if (selected == null) return; // 用户取消选择
    if (selected.isEmpty) {
      _snack('未能获取文件路径');
      return;
    }
    setState(() => _importing = true);
    try {
      final result = await _service.importFiles(selected);
      if (!mounted) return;
      final imported = result.importedCount;
      final skipped = result.skippedCount;
      final failed = result.failedPaths.length;
      if (failed > 0) {
        _snack('导入完成：成功 $imported，跳过 $skipped，失败 $failed');
      } else if (skipped > 0) {
        _snack('导入完成：成功 $imported，跳过 $skipped（仅支持 .zz / .pcap / .pcd）');
      } else if (imported > 0) {
        _snack('已导入 $imported 个文件');
      } else {
        _snack('没有可导入的文件');
      }
      await _reload();
    } catch (error) {
      if (mounted) _snack('导入失败：${describeFileError(error)}');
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

  /// 录包的底部信息弹层：名称、类型、大小、修改时间、路径 + 分享 / 重命名 / 删除。
  Future<void> _showArchiveSheet(RecordedFile file) async {
    final action = await showModalBottomSheet<RecordedFileAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF0F1E2A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: PtColors.borderStrong),
      ),
      builder: (_) => _ArchiveInfoSheet(file: file),
    );
    if (action == null || !mounted) return;
    await _onAction(file, action);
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
    final totalBytes = _all.fold<int>(
      0,
      (sum, entry) => sum + entry.file.bytes,
    );
    final showSummary = !_loading && _error == null;
    return ColoredBox(
      key: const ValueKey<String>('file-manager-page'),
      color: PtColors.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '文件管理',
              subtitle: '录包与点云 · 本地存储',
              trailing: PtIconButton(
                key: const ValueKey<String>('files-refresh'),
                icon: Icons.refresh_rounded,
                tooltip: '刷新文件列表',
                onPressed: _refreshing ? null : () => unawaited(_reload()),
                background: PtColors.surfaceRaised,
                borderColor: PtColors.border,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (showSummary) ...<Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.sd_storage_outlined,
                          size: 14,
                          color: PtColors.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '共 ${_all.length} 个文件 · 总大小 ${formatBytes(totalBytes)}',
                            key: const ValueKey<String>('files-summary'),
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
                    const SizedBox(height: 10),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      for (final filter in _FileFilter.values)
                        PtChoiceChip(
                          key: ValueKey<String>('files-filter-${filter.name}'),
                          label: filter.label,
                          selected: _filter == filter,
                          semanticLabel: '筛选：${filter.label}',
                          onTap: () => setState(() => _filter = filter),
                        ),
                      PtSmallButton(
                        key: const ValueKey<String>('files-import'),
                        label: _importing ? '导入中…' : '导入',
                        icon: Icons.file_download_outlined,
                        tone: PtButtonTone.accent,
                        onPressed: _importing
                            ? null
                            : () => unawaited(_pickAndImport()),
                      ),
                    ],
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
      return const LibraryLoadingView(message: '正在读取文件…');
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
      final (IconData icon, String title, String hint) = switch (_filter) {
        _FileFilter.all => (
          Icons.folder_open_rounded,
          '还没有文件',
          '到「建图」开始实时建图（.pcd）或保存录包（.zz），生成的成果会出现在这里。\n也可以从设备导入已有的 .zz / .pcap / .pcd 文件。',
        ),
        _FileFilter.archive => (
          Icons.inventory_2_outlined,
          '还没有录包文件',
          '在「建图」保存录包后，.zz 文件会出现在这里；也可以从设备导入 .zz / .pcap 文件。',
        ),
        _FileFilter.map => (
          Icons.scatter_plot_rounded,
          '还没有 PCD 点云',
          '到「建图」开始实时建图，完成后 .pcd 成果会出现在这里；也可以从设备导入 .pcd 文件。',
        ),
      };
      return LibraryEmptyView(
        key: const ValueKey<String>('files-empty'),
        icon: icon,
        title: title,
        hint: hint,
        actionLabel: _importing ? '导入中…' : '从设备导入',
        actionIcon: Icons.file_download_outlined,
        actionKey: const ValueKey<String>('files-empty-import'),
        onAction: _importing ? null : () => unawaited(_pickAndImport()),
        secondaryLabel: hasOtherKinds ? '查看全部文件' : null,
        secondaryKey: const ValueKey<String>('files-empty-show-all'),
        onSecondary: hasOtherKinds
            ? () => setState(() => _filter = _FileFilter.all)
            : null,
      );
    }
    final list = RefreshIndicator(
      onRefresh: _reload,
      color: PtColors.accent,
      backgroundColor: PtColors.surfaceRaised,
      child: ListView.separated(
        key: const ValueKey<String>('files-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 28),
        itemCount: visible.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final entry = visible[index];
          final file = entry.file;
          return RecordedFileCard(
            key: ValueKey<String>('file-card-${file.name}'),
            file: file,
            pointCount: entry.pointCount,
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

/// 录包详情底部弹层。选择操作后以 [RecordedFileAction] 关闭弹层，由页面执行。
class _ArchiveInfoSheet extends StatelessWidget {
  const _ArchiveInfoSheet({required this.file});

  final RecordedFile file;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: PtColors.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: PtColors.warningSurface,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: PtColors.warningBorder),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    size: 22,
                    color: PtColors.warning,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        file.name,
                        key: const ValueKey<String>('archive-sheet-name'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: PtText.tileTitle.copyWith(
                          fontSize: 15,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        file.detailedLabel,
                        style: PtText.muted.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                PtIconButton(
                  key: const ValueKey<String>('archive-sheet-close'),
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  semanticLabel: '关闭录包信息',
                  onPressed: () => Navigator.of(context).pop(),
                  size: 36,
                  iconSize: 20,
                  color: PtColors.textSoft,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              key: const ValueKey<String>('archive-info-card'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: PtColors.surfaceRaised,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: PtColors.border),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _SheetInfoRow(label: '类型', value: file.detailedLabel),
                  _SheetInfoRow(label: '大小', value: file.formattedSize),
                  _SheetInfoRow(label: '修改时间', value: file.detailedTime),
                  _SheetInfoRow(label: '位置', value: file.path, mono: true),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                PtSecondaryButton(
                  key: const ValueKey<String>('archive-sheet-share'),
                  label: '分享',
                  icon: Icons.ios_share_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.share),
                ),
                PtSecondaryButton(
                  key: const ValueKey<String>('archive-sheet-rename'),
                  label: '重命名',
                  icon: Icons.drive_file_rename_outline_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.rename),
                ),
                PtSecondaryButton(
                  key: const ValueKey<String>('archive-sheet-delete'),
                  label: '删除',
                  icon: Icons.delete_outline_rounded,
                  tone: PtButtonTone.danger,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: () =>
                      Navigator.of(context).pop(RecordedFileAction.delete),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              '录包是采集到的原始数据包；本页只做本地管理（分享 / 重命名 / 删除），不会上传到任何服务器。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: PtColors.faint,
              ),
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
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: mono
                  ? PtText.mono.copyWith(fontSize: 11.5, height: 1.5)
                  : PtText.body.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
