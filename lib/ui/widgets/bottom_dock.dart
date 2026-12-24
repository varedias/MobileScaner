import 'package:flutter/material.dart';

import '../../state/trail_controller.dart';
import 'pt_buttons.dart';
import 'speed_control.dart';

/// Slim bottom dock: replay-speed control + the three core actions.
///
/// * `导入录包` / `更换录包` → `controller.pickPcap()` (disabled while busy,
///   importing or while a session is active — the controller guards this too);
/// * `停止` → `controller.stop()`, shown only while a session is active and
///   always tappable then (so a stuck session can always be stopped);
/// * `导出 PCD` → `controller.exportPcd()`, enabled only with points and while
///   not busy.
///
/// The dock is always in the widget tree (also while idle) so the replay speed
/// can be preset before a replay starts. Wide layouts put the speed slider and
/// the actions on one row; narrow layouts stack them. The dock stays a dark
/// glass surface on both dark and light map backgrounds.
class BottomDock extends StatelessWidget {
  const BottomDock({super.key, required this.controller});

  final TrailController controller;

  @override
  Widget build(BuildContext context) {
    final status = controller.status;
    final active = status?.active ?? false;
    final busy = controller.isBusy;
    final hasPoints = status?.hasPoints ?? false;
    final importing = status?.importProgress != null;
    final sourceLoaded =
        active ||
        hasPoints ||
        (status?.sourceKind.trim().isNotEmpty ?? false) ||
        (status?.sourceName.trim().isNotEmpty ?? false);
    final canPick = !busy && !active && !importing;
    final pickLabel = sourceLoaded ? '更换录包' : '导入录包';

    final actions = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        PtSecondaryButton(
          key: const ValueKey<String>('dock-pick'),
          label: pickLabel,
          icon: Icons.folder_open_rounded,
          tone: PtButtonTone.accent,
          expand: false,
          dense: true,
          height: 42,
          onPressed: canPick ? () => controller.pickPcap() : null,
        ),
        if (active)
          PtSecondaryButton(
            key: const ValueKey<String>('dock-stop'),
            label: '停止',
            icon: Icons.stop_circle_outlined,
            tone: PtButtonTone.danger,
            expand: false,
            dense: true,
            height: 42,
            onPressed: () => controller.stop(),
          ),
        PtSecondaryButton(
          key: const ValueKey<String>('dock-export'),
          label: '导出 PCD',
          icon: Icons.save_alt_rounded,
          expand: false,
          dense: true,
          height: 42,
          onPressed: hasPoints && !busy ? () => controller.exportPcd() : null,
        ),
      ],
    );

    return Container(
      key: const ValueKey<String>('bottom-dock'),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xF2142533), Color(0xF60B1721)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF2A4456)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.38),
            blurRadius: 26,
            spreadRadius: 1,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 9),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final speed = SpeedControl(controller: controller);
          if (constraints.maxWidth >= 620) {
            return Row(
              children: <Widget>[
                Expanded(child: speed),
                const SizedBox(width: 12),
                actions,
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[speed, const SizedBox(height: 2), actions],
          );
        },
      ),
    );
  }
}
