import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../files/recorded_file.dart';
import 'capture_style.dart';

/// 把文件 / 分享相关的异常转成可展示的简短中文提示。
String describeFileError(Object error) {
  if (error is FileSystemException) {
    final message = error.message.trim();
    return message.isNotEmpty ? message : '文件操作失败';
  }
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}

/// 弹出浅色重命名对话框。
///
/// 返回去掉扩展名后的新主文件名；用户取消或名称未变化时返回 `null`。
/// 空名称、非法字符、保留名等会在输入框下方内联提示，不关闭对话框。
Future<String?> showRenameFileDialog(
  BuildContext context, {
  required RecordedFile file,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: const Color(0x42000000),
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
    return captureDialog(
      key: const ValueKey<String>('file-rename-dialog'),
      title: '重命名',
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              _file.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.4,
                color: CaptureColors.muted,
              ),
            ),
            const SizedBox(height: 10),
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
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: CaptureColors.text,
                height: 1.3,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: CaptureColors.surface,
                hintText: '新文件名',
                hintStyle: const TextStyle(color: CaptureColors.faint),
                errorText: _error,
                errorMaxLines: 3,
                counterText: '',
                suffixText: ext.isEmpty ? null : '.$ext',
                suffixStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: CaptureColors.muted,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 13,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: CaptureColors.borderStrong,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: CaptureColors.borderStrong,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: CaptureColors.primary,
                    width: 1.6,
                  ),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: CaptureColors.danger),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: CaptureColors.danger,
                    width: 1.6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('file-rename-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          style: captureDialogButtonStyle(color: CaptureColors.muted),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('file-rename-confirm'),
          onPressed: _submit,
          style: captureDialogButtonStyle(),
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
    barrierColor: const Color(0x42000000),
    builder: (dialogContext) => captureDialog(
      key: const ValueKey<String>('file-delete-dialog'),
      title: '删除文件？',
      content: Text(
        '确定删除「${file.name}」吗？此操作不可恢复。',
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.55,
          color: CaptureColors.textSoft,
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('file-delete-cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          style: captureDialogButtonStyle(color: CaptureColors.muted),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('file-delete-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: captureDialogButtonStyle(color: CaptureColors.danger),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// 通过系统分享面板分享一个本地文件（录包 / 点云）。
///
/// 失败时向上抛出，由页面捕获并展示简短 Toast。
Future<void> shareRecordedFile(RecordedFile file) async {
  await Share.shareXFiles(<XFile>[
    XFile(file.path, name: file.name, mimeType: 'application/octet-stream'),
  ], text: file.name);
}
