import 'dart:async';

import 'package:flutter/material.dart';

import '../capture_viewer/capture_pcd_viewer.dart';
import '../capture_viewer/viewer_settings.dart';
import '../theme.dart';
import '../util/formatters.dart';
import 'widgets/panel_widgets.dart';
import 'widgets/pt_buttons.dart';

/// Display-settings overlay content for the embedded Capture PCD viewer.
///
/// Replaces the old native `VisualSettings` page (which edited the removed
/// GLES CloudView). Everything here drives [CapturePcdViewerController]:
/// point size 1.0–5.0 (default 1.2), colouring (distance = Capture default /
/// height / flat), background (pure black = Capture default / deep blue),
/// axes switch, display budget (2.5万 / 5万 / 10万 / 20万; default 2.5万), polygon selection
/// controls, pivot reset, Capture defaults, and a live data overview
/// (source / display / render counts + pivot).
///
/// The host wraps this in [OverlayPanel] (back arrow + title + close X) and
/// keeps the overlay non-modal: the map around it stays visible and a tap on
/// the uncovered map closes it.
class ViewerSettingsPanel extends StatefulWidget {
  const ViewerSettingsPanel({super.key, required this.controller});

  final CapturePcdViewerController controller;

  @override
  State<ViewerSettingsPanel> createState() => _ViewerSettingsPanelState();
}

class _ViewerSettingsPanelState extends State<ViewerSettingsPanel> {
  /// Local slider preview while dragging (commits on release, so a 200k-point
  /// display set is only rebuilt once per gesture).
  double? _dragWidth;

  CapturePcdViewerController get _c => widget.controller;

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final s = c.settings;
    final width = _dragWidth ?? s.pointWidth;
    final pivot = c.pivotSource;
    final pivotLabel =
        '(${pivot.x.toStringAsFixed(2)}, '
        '${pivot.y.toStringAsFixed(2)}, '
        '${pivot.z.toStringAsFixed(2)})';

    return PanelScrollBody(
      scrollKey: const ValueKey<String>('viewer-settings-scroll'),
      children: <Widget>[
        const PanelNote(
          text:
              '点云由 Capture PCD 查看器渲染：实时快照取自当前 SLAM 配准点云。'
              '这里的设置只影响预览，导出 PCD 仍为完整点云。',
        ),
        PanelSection(
          title: '点云显示',
          children: <Widget>[
            SliderRow(
              label: '点大小',
              valueLabel: '${width.toStringAsFixed(1)} px',
              value: width,
              min: kViewerMinPointWidth,
              max: kViewerMaxPointWidth,
              divisions:
                  ((kViewerMaxPointWidth - kViewerMinPointWidth) /
                          kViewerPointWidthStep)
                      .round(),
              sliderKey: const ValueKey<String>('viewer-point-width-slider'),
              onChanged: (value) => setState(() => _dragWidth = value),
              onChangeEnd: (value) {
                setState(() => _dragWidth = null);
                c.setPointWidth(value);
              },
            ),
            const SizedBox(height: 8),
            const _ControlLabel('着色方式'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final mode in ViewerColorMode.values)
                  PtChoiceChip(
                    key: ValueKey<String>('viewer-color-${mode.name}'),
                    label: mode.label,
                    selected: s.colorMode == mode,
                    onTap: () => c.setColorMode(mode),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const _ControlLabel('背景'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final bg in ViewerBackground.values)
                  PtChoiceChip(
                    key: ValueKey<String>('viewer-bg-${bg.name}'),
                    label: bg.label,
                    selected: s.background == bg,
                    leading: _SwatchDot(color: bg.color),
                    onTap: () => c.setBackground(bg),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchRow(
              key: const ValueKey<String>('viewer-toggle-axes'),
              title: '坐标轴',
              subtitle: '显示 X（红）/ Y（绿）/ Z（蓝）轴与琥珀色旋转中心标记',
              value: s.showAxes,
              onChanged: c.setShowAxes,
            ),
          ],
        ),
        PanelSection(
          title: '显示点数',
          children: <Widget>[
            const Text(
              '实时快照按此上限从完整点云中均匀抽样；只影响预览流畅度，不改变导出的 PCD。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final budget in kViewerDisplayBudgetOptions)
                  PtChoiceChip(
                    key: ValueKey<String>('viewer-budget-$budget'),
                    label: viewerBudgetLabel(budget),
                    selected: s.displayBudget == budget,
                    onTap: () => unawaited(c.setDisplayBudget(budget)),
                  ),
              ],
            ),
          ],
        ),
        PanelSection(
          title: '自由选区',
          children: <Widget>[
            const Text(
              '开启选区后在点云上单指绘制闭环，松手自动筛选；可再次开始选区重画，'
              '清除后恢复全量显示。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-selection-toggle'),
                  label: c.selectionModeEnabled ? '退出选区' : '开始选区',
                  icon: c.selectionModeEnabled
                      ? Icons.crop_free_rounded
                      : Icons.crop_square_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: c.hasData ? () => c.toggleSelectionMode() : null,
                ),
                if (c.hasSelection)
                  PtSecondaryButton(
                    key: const ValueKey<String>('viewer-selection-clear'),
                    label: '清除选区',
                    icon: Icons.filter_alt_off_rounded,
                    expand: false,
                    dense: true,
                    height: 42,
                    onPressed: c.clearSelection,
                  ),
              ],
            ),
            if (c.hasSelection) ...<Widget>[
              const SizedBox(height: 8),
              Container(
                key: const ValueKey<String>('viewer-selection-summary'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x1FFFB74D),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: PtColors.warning.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.filter_alt_rounded,
                      size: 14,
                      color: PtColors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '已筛选：显示 ${formatThousands(c.selectedCount)} / '
                        '${formatThousands(c.displayPointCount)} 点',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          height: 1.35,
                          color: PtColors.warningBright,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        PanelSection(
          title: '视角与默认值',
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-reset-pivot'),
                  label: '旋转中心归零',
                  icon: Icons.center_focus_strong_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: c.resetPivot,
                ),
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-reset-defaults'),
                  label: '恢复默认',
                  icon: Icons.restart_alt_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: () => unawaited(c.restoreDefaults()),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '默认：点大小 1.2、距离着色、纯黑背景、坐标轴开、显示 2.5 万点、选区关闭。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: PtColors.faint,
              ),
            ),
          ],
        ),
        PanelSection(
          title: '数据概览',
          children: <Widget>[
            _InfoRow(
              label: '原始点数',
              valueKey: const ValueKey<String>('viewer-info-source'),
              value: formatThousands(c.sourcePointCount),
            ),
            _InfoRow(
              label: '显示点数',
              valueKey: const ValueKey<String>('viewer-info-display'),
              value: formatThousands(c.displayPointCount),
            ),
            _InfoRow(
              label: '渲染点数',
              valueKey: const ValueKey<String>('viewer-info-render'),
              value: formatThousands(c.renderedPointCount),
              trailing: c.isInteracting
                  ? '交互降采样'
                  : c.hasSelection
                  ? '已筛选'
                  : null,
            ),
            _InfoRow(
              label: '旋转中心',
              valueKey: const ValueKey<String>('viewer-info-pivot'),
              value: pivotLabel,
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                if (c.isLoading) ...<Widget>[
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '正在更新点云…',
                    style: TextStyle(fontSize: 11.5, color: PtColors.accent),
                  ),
                  const SizedBox(width: 8),
                ],
                const Expanded(
                  child: Text(
                    '由 Capture PCD 查看器渲染 · 显示为抽样，导出 PCD 仍为完整点云',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: PtColors.faint,
                    ),
                  ),
                ),
              ],
            ),
            if (c.hasColorSource || c.dataType.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '快照格式：${c.dataType.isEmpty ? 'pcd' : c.dataType}'
                '${c.hasColorSource ? ' · 含 RGB' : ''} · 无轨迹叠加',
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: PtColors.faint,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ControlLabel extends StatelessWidget {
  const _ControlLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 7),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: PtColors.muted,
        ),
      ),
    );
  }
}

class _SwatchDot extends StatelessWidget {
  const _SwatchDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: PtColors.borderStrong, width: 1),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.valueKey,
    required this.value,
    this.trailing,
  });

  final String label;
  final Key valueKey;
  final String value;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: PtColors.muted),
            ),
          ),
          if (trailing != null) ...<Widget>[
            Container(
              margin: const EdgeInsets.only(right: 7),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0x1FFFB74D),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                trailing!,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: PtColors.warningBright,
                  height: 1.2,
                ),
              ),
            ),
          ],
          Flexible(
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: PtColors.text,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
