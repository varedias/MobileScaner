import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';
import 'live_widgets.dart';

/// Idle left control card (Capture-style white card): status + 状态, mode
/// segmented control (实时建图 / 保存录包), engine chip (live only), green
/// 开始建图/开始录包, outlined 导入测试. No explanatory prose.
class LiveStartCard extends StatelessWidget {
  const LiveStartCard({
    super.key,
    required this.task,
    required this.onModeSelected,
    required this.onStart,
    required this.onEngineTap,
    required this.onImportTest,
    required this.onStatusTap,
    this.importing = false,
  });

  final MappingTaskController task;
  final ValueChanged<CaptureOutputMode> onModeSelected;
  final VoidCallback onStart;
  final VoidCallback onEngineTap;
  final VoidCallback onImportTest;
  final VoidCallback onStatusTap;
  final bool importing;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final canStart = task.canStart && !task.bootstrapping && !importing;

    return Container(
      key: const ValueKey<String>('live-start-card'),
      decoration: liveCardDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Flexible(
                child: LiveStatusPill(
                  label: task.statusLabel,
                  tone: LiveTone.neutral,
                ),
              ),
              const Spacer(),
              const SizedBox(width: 6),
              LivePillButton(
                key: const ValueKey<String>('live-status-button'),
                label: '状态',
                icon: Icons.article_outlined,
                semanticLabel: '打开任务状态面板',
                onTap: onStatusTap,
              ),
            ],
          ),
          const SizedBox(height: 10),
          LiveModeSwitch(
            mode: task.mode,
            enabled: !task.isActive && !importing,
            onSelected: onModeSelected,
          ),
          const SizedBox(height: 10),
          if (live)
            Row(
              children: <Widget>[
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    heightFactor: 1.0,
                    child: EngineChipButton(
                      name: task.engineName,
                      matchLabel: task.matchLabel,
                      enabled: !task.isActive && !importing,
                      onTap: onEngineTap,
                    ),
                  ),
                ),
              ],
            )
          else
            const Row(
              children: <Widget>[
                LiveModeBadge(
                  label: '保存录包',
                  icon: Icons.fiber_manual_record_rounded,
                ),
              ],
            ),
          const SizedBox(height: 10),
          LiveActionButton(
            key: const ValueKey<String>('live-start'),
            label: live ? '开始建图' : '开始录包',
            icon: live
                ? Icons.play_arrow_rounded
                : Icons.fiber_manual_record_rounded,
            height: 44,
            onPressed: canStart ? onStart : null,
          ),
          const SizedBox(height: 8),
          LiveActionButton(
            key: const ValueKey<String>('live-import-test'),
            label: importing ? '导入中…' : '导入测试',
            icon: Icons.file_open_outlined,
            outline: true,
            height: 38,
            onPressed: (importing || task.isActive || !task.bootstrapped)
                ? null
                : onImportTest,
          ),
        ],
      ),
    );
  }
}

/// Two-option segmented control: 实时建图 (default) / 保存录包.
/// Capture-style: white bordered track, light-blue fill + bold blue text for
/// the active option.
class LiveModeSwitch extends StatelessWidget {
  const LiveModeSwitch({
    super.key,
    required this.mode,
    required this.enabled,
    required this.onSelected,
  });

  final CaptureOutputMode mode;
  final bool enabled;
  final ValueChanged<CaptureOutputMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: PtColors.border),
        ),
        padding: const EdgeInsets.all(3),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _ModeSegment(
                buttonKey: const ValueKey<String>('live-mode-live'),
                label: CaptureOutputMode.liveMapping.label,
                selected: mode == CaptureOutputMode.liveMapping,
                enabled: enabled,
                onTap: () => onSelected(CaptureOutputMode.liveMapping),
              ),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: _ModeSegment(
                buttonKey: const ValueKey<String>('live-mode-archive'),
                label: CaptureOutputMode.saveArchive.label,
                selected: mode == CaptureOutputMode.saveArchive,
                enabled: enabled,
                onTap: () => onSelected(CaptureOutputMode.saveArchive),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.buttonKey,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? PtColors.accent : PtColors.textSoft;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? PtColors.accentSurface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: selected ? const Color(0xFFBBD9F5) : Colors.transparent,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: buttonKey,
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                child: Center(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      height: 1.2,
                      color: fg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// White card shown while the task controller bootstraps (loading) or after a
/// bootstrap error (short message + 重试). No explanatory prose.
class LiveBootstrapCard extends StatelessWidget {
  const LiveBootstrapCard({
    super.key,
    required this.task,
    required this.onRetry,
  });

  final MappingTaskController task;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final error = task.bootstrapError;
    final hasError = error != null && error.trim().isNotEmpty;
    final busy = task.bootstrapping;
    return Container(
      key: const ValueKey<String>('live-bootstrap-card'),
      decoration: liveCardDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: hasError
                      ? PtColors.warningSurface
                      : PtColors.accentSurface,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  hasError ? Icons.cloud_off_rounded : Icons.sensors_rounded,
                  size: 18,
                  color: hasError ? PtColors.warning : PtColors.accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasError ? '建图服务未就绪' : '正在初始化…',
                  key: const ValueKey<String>('live-bootstrap-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: PtColors.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (hasError) ...<Widget>[
            Text(
              error.trim(),
              key: const ValueKey<String>('live-bootstrap-error'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: PtColors.danger,
              ),
            ),
            const SizedBox(height: 10),
            LiveActionButton(
              key: const ValueKey<String>('live-bootstrap-retry'),
              label: '重试',
              icon: Icons.refresh_rounded,
              height: 40,
              onPressed: busy ? null : onRetry,
            ),
          ] else ...<Widget>[
            const ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(2)),
              child: LinearProgressIndicator(
                minHeight: 3,
                semanticsLabel: '正在初始化',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
