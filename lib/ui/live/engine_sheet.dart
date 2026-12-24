import 'package:flutter/material.dart';

import '../../engine/engine_models.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';

/// Compact SLAM engine chooser used by the live page's engine overlay
/// (Capture-style white rows, no descriptive prose).
///
/// Tapping the already-selected engine just closes the overlay (`onChosen`).
/// Selecting another engine calls `task.selectEngine(id)`:
///  * success → the overlay closes;
///  * failure → the controller emits a SnackBar and the overlay stays open.
///
/// Only reachable while no task is active (the controller also refuses engine
/// changes during capture).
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
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 12),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (engines.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18, horizontal: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.memory_rounded, size: 22, color: PtColors.muted),
                  SizedBox(height: 6),
                  Text(
                    '未获取到引擎列表',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: PtColors.textSoft,
                    ),
                  ),
                ],
              ),
            )
          else
            for (final engine in engines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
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
    final matchLabel = engine.matchLabel.trim();
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${engine.name}${selected ? '，当前已选' : ''}'
          '${matchLabel.isNotEmpty ? '，$matchLabel' : ''}',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? PtColors.accentSurface : PtColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? const Color(0xFF93C5FD) : PtColors.border,
              width: selected ? 1.2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>('live-engine-${engine.id}'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 9, 9),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            engine.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                              color: selected ? PtColors.accent : PtColors.text,
                            ),
                          ),
                        ),
                        if (selected) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: const Color(0xFFBBD9F5),
                              ),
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
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                height: 1.25,
                                color: PtColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 19,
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
