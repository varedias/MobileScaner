import 'package:flutter/material.dart';

import '../../engine/engine_models.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';

/// Compact SLAM engine chooser used by the live page's engine overlay.
///
/// Tapping the already-selected engine just closes the overlay. Selecting
/// another engine calls `task.selectEngine(id)`:
///  * success → the overlay closes (`onChosen`);
///  * failure → the controller emits a SnackBar and the overlay stays open.
///
/// The chooser is only reachable while no task is active (the controller also
/// refuses engine changes during capture).
class EngineChooserPanel extends StatelessWidget {
  const EngineChooserPanel({
    super.key,
    required this.task,
    required this.onChosen,
  });

  final MappingTaskController task;
  final VoidCallback onChosen;

  @override
  Widget build(BuildContext context) {
    final engines = task.engines;
    final selectedId = task.engineId;
    return SingleChildScrollView(
      key: const ValueKey<String>('live-engine-scroll'),
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '所选引擎用于下一次实时建图任务；采集中不可切换，请先停止并保存。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
          ),
          if (engines.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 22, horizontal: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.memory_rounded, size: 24, color: PtColors.muted),
                  SizedBox(height: 8),
                  Text(
                    '未获取到引擎列表',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: PtColors.text,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '请确认原生引擎已就绪，然后重试。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: PtColors.muted),
                  ),
                ],
              ),
            )
          else
            for (final engine in engines)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: _EngineOption(
                  engine: engine,
                  selected: engine.id == selectedId,
                  onTap: () async {
                    if (engine.id == task.engineId) {
                      onChosen();
                      return;
                    }
                    final ok = await task.selectEngine(engine.id);
                    if (ok && context.mounted) onChosen();
                  },
                ),
              ),
        ],
      ),
    );
  }
}

class _EngineOption extends StatelessWidget {
  const _EngineOption({
    required this.engine,
    required this.selected,
    required this.onTap,
  });

  final EngineInfo engine;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final description = engine.description.trim();
    final matchLabel = engine.matchLabel.trim();
    final showMatchLabel = matchLabel.isNotEmpty && matchLabel != '有效匹配';
    final subtitle = <String>[
      if (description.isNotEmpty) description,
      if (showMatchLabel) '匹配指标：$matchLabel',
    ].join(' · ');
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${engine.name}${selected ? '，当前已选' : ''}'
          '${matchLabel.isNotEmpty ? '，$matchLabel' : ''}',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? const Color(0xFF143638) : const Color(0xFF11212E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(
              color: selected ? const Color(0xFF2F6B66) : PtColors.border,
              width: selected ? 1.3 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>('live-engine-${engine.id}'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                engine.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  height: 1.25,
                                  color: selected
                                      ? PtColors.accent
                                      : PtColors.text,
                                ),
                              ),
                            ),
                            if (selected) ...<Widget>[
                              const SizedBox(width: 7),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E4A46),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '当前',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: PtColors.accent,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ],
                            if (matchLabel.isNotEmpty) ...<Widget>[
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  matchLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w500,
                                    height: 1.25,
                                    color: PtColors.muted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (subtitle.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: PtColors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? PtColors.accent : PtColors.faint,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
