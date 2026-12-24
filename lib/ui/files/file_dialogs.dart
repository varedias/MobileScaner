import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../files/recorded_file.dart';
import '../../theme.dart';

/// 把文件 / 分享相关的异常转成可展示的中文短句。
///
/// `FileSystemException` 只取 message（不带 `OS Error` 噪音）；`Exception: `
/// 前缀会被去掉；其它情况原样返回。
String describeFileError(Object error) {
  if (error is FileSystemException) {
    final message = error.message.trim();
    return message.isNotEmpty ? message : '文件操作失败';
  }
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}

/// 弹出重命名对话框。
///
/// 返回去掉扩展名后的新主文件名；用户取消或名称未变化时返回 `null`。
/// 空名称、非法字符、保留名等会在输入框下方内联提示，不关闭对话框。
Future<String?> showRenameFileDialog(
  BuildContext context, {
  required RecordedFile file,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RenameFileDialog(file: file),
  );
}

class _RenameFileDialog extends StatefulWidget {
  const _RenameFileDialog({required this.file});

  final RecordedFile file;

  @override
  State<_RenameFileDialog> createState() => _RenameFileDialogState();
}

class _RenameFileDialogState extends State<_RenameFileDialog> {
  late final TextEditingController _controller;
  String? _error;

  RecordedFile get _file => widget.file;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _file.baseName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 去掉用户一并输入的原扩展名（`new.pcd` → `new`）。
  String _baseInput() {
    var base = _controller.text.trim();
    final ext = _file.extension;
    if (ext.isNotEmpty && base.toLowerCase().endsWith('.$ext')) {
      base = base.substring(0, base.length - ext.length - 1).trim();
    }
    return base;
  }

  void _submit() {
    final base = _baseInput();
    final message = recordedFileBaseNameError(base);
    if (message != null) {
      setState(() => _error = message);
      return;
    }
    if (base == _file.baseName) {
      // 名称未变化：视为取消，不触碰文件。
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(base);
  }

  @override
  Widget build(BuildContext context) {
    final ext = _file.extension;
    return AlertDialog(
      key: const ValueKey<String>('file-rename-dialog'),
      scrollable: true,
      title: const Text('重命名'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '原文件：${_file.name}',
            style: PtText.muted.copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('file-rename-input'),
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            maxLength: 140,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: PtColors.text,
              height: 1.3,
            ),
            decoration: InputDecoration(
              hintText: '输入新的文件名',
              errorText: _error,
              errorMaxLines: 3,
              counterText: '',
              suffixText: ext.isEmpty ? null : '.$ext',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            ext.isEmpty ? '请输入新的文件名。' : '扩展名 .$ext 保持不变，无需输入。',
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.4,
              color: PtColors.muted,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('file-rename-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('file-rename-confirm'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 弹出删除确认对话框；仅当用户明确点击「删除」时返回 `true`。
Future<bool> confirmDeleteFile(
  BuildContext context, {
  required RecordedFile file,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey<String>('file-delete-dialog'),
      scrollable: true,
      title: const Text('删除文件？'),
      content: Text(
        '确定删除「${file.name}」吗？\n\n文件将从本机移除，此操作不可恢复。',
        style: PtText.body.copyWith(fontSize: 14, height: 1.55),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('file-delete-cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('file-delete-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(foregroundColor: PtColors.danger),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// 通过系统分享面板分享一个本地文件（录包 / 点云）。
///
/// 失败时向上抛出，由页面捕获并展示 SnackBar。
Future<void> shareRecordedFile(RecordedFile file) async {
  await Share.shareXFiles(<XFile>[
    XFile(file.path, name: file.name, mimeType: 'application/octet-stream'),
  ], text: file.name);
}
