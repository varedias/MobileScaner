import 'dart:async';

import 'package:flutter/material.dart';

import '../viewer/point_cloud_viewer.dart';
import '../viewer/viewer_settings.dart';
import '../theme.dart';
import '../core/formatters.dart';
import 'widgets/panel_widgets.dart';
import 'widgets/pt_buttons.dart';

/// Display-settings overlay content for the embedded Capture PCD viewer.
///
/// Everything here drives [PointCloudViewerController]:
/// point size 1.0–5.0 (default 1.2), colouring (distance = default / height /
/// flat; the on-canvas legend/hint box stays removed), background (pure black =
/// Capture default / deep blue), axes switch, trajectory show/hide switch,
/// **projection** switch (v0.24: `透视投影` off by default = 正交投影, boundaries
/// clearer; on = perspective), and point-cloud **density** (稀疏 0.40m /
/// 标准 0.25m / 密集 0.15m / 超密 0.08m — voxel spacing, not a point-count cap;
/// v0.24 default = 超密 0.08m, the highest preset).
///
/// 投影开关 `viewer-toggle-perspective` 位于「点云显示」区（两种布局都有）：
/// 默认关 = `正交`（平行边不汇聚、边界更清晰）；开 = `透视`（近大远小）。
/// 它只切换 `controller.setPerspective`，不改 ViewerSettings / 点云 / 相机 /
/// 旋转中心 / 选区；`restoreDefaults()` 会把它重置回正交（默认关）。
///
/// Two layouts (v0.22 「显示」与「地图工具」拆分为两个浮窗):
///  * [includeMapTools] = true（默认，实时建图页）：保持旧的完整面板 —— 以上
///    显示控制 + 自由选区 + 视角与默认值（旋转中心归零 / 恢复默认）+ 数据概览；
///  * [includeMapTools] = false（回看页「显示」）：只保留显示控制 + 密度 +
///    静置显示（v0.47 渐进/完整，仅 post-view）+ 恢复默认；自由选区 / 旋转
///    中心 / 重新加载 / 数据概览移到独立的 `MapToolsPanel`（「工具」浮窗）。
///
/// The host wraps this in `OverlayPanel` (back arrow + title + close X) and
/// keeps the overlay non-modal: the map around it stays visible and a tap on
/// the uncovered map closes it.
class ViewerSettingsPanel extends StatefulWidget {
  const ViewerSettingsPanel({
    super.key,
    required this.controller,
    this.includeMapTools = true,
  });

  final PointCloudViewerController controller;

  /// true（默认，live 页不变）：包含自由选区 / 旋转中心 / 数据概览；
  /// false（回看页「显示」）：只显示显示 / 密度 / 恢复默认。
  final bool includeMapTools;

  @override
  State<ViewerSettingsPanel> createState() => _ViewerSettingsPanelState();
}

class _ViewerSettingsPanelState extends State<ViewerSettingsPanel> {
  /// Local slider preview while dragging (commits on release, so the display
  /// set is only rebuilt once per gesture).
  double? _dragWidth;

  PointCloudViewerController get _c => widget.controller;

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
        PanelSection(
          title: '点云显示',
          topGap: 10,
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
              value: s.showAxes,
              onChanged: c.setShowAxes,
            ),
            SwitchRow(
              key: const ValueKey<String>('viewer-toggle-trajectory'),
              title: '轨迹',
              value: s.showTrajectory,
              onChanged: c.setShowTrajectory,
            ),
            // v0.24 投影：默认关 = 正交投影（边界更清晰）；开 = 透视投影。
            _PerspectiveToggleRow(
              perspective: c.perspective,
              onChanged: c.setPerspective,
            ),
          ],
        ),
        PanelSection(
          title: '点云密度',
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final density in ViewerDensity.values)
                  PtChoiceChip(
                    key: ValueKey<String>('viewer-density-${density.name}'),
                    label: density.chipLabel,
                    selected: s.density == density,
                    onTap: () => c.setDisplayDensity(density),
                  ),
              ],
            ),
          ],
        ),
        // v0.47 — 大 PCD 事后查看：手势结束后逐级加密而不是一步全量。
        // 仅回看页（postViewMode）显示；实时建图面板保持原样。
        if (c.postViewMode)
          PanelSection(
            title: '静置显示',
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  PtChoiceChip(
                    key: const ValueKey<String>('viewer-reveal-smooth'),
                    label: '流畅',
                    selected: !c.postRevealFull,
                    onTap: () => c.setPostRevealFull(false),
                  ),
                  PtChoiceChip(
                    key: const ValueKey<String>('viewer-reveal-full'),
                    label: '完整',
                    selected: c.postRevealFull,
                    onTap: () => c.setPostRevealFull(true),
                  ),
                ],
              ),
              const PanelNote(text: '松手后逐级加密；流畅按帧率自动控制上限，完整显示全部点（超大点云最后可能卡顿）'),
            ],
          ),
        if (widget.includeMapTools) ...<Widget>[
          PanelSection(
            title: '自由选区',
            children: <Widget>[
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
                    color: PtColors.warningSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: PtColors.warningBorder),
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
            ],
          ),
          PanelSection(
            title: '数据概览',
            children: <Widget>[
              ViewerInfoRow(
                label: '原始点数',
                valueKey: const ValueKey<String>('viewer-info-source'),
                value: formatThousands(c.sourcePointCount),
              ),
              ViewerInfoRow(
                label: '显示点数',
                valueKey: const ValueKey<String>('viewer-info-display'),
                value: formatThousands(c.displayPointCount),
              ),
              ViewerInfoRow(
                label: '提交点数',
                valueKey: const ValueKey<String>('viewer-info-render'),
                value: formatThousands(c.submittedPointCount),
                trailing: c.isInteracting
                    ? '交互降采样'
                    : c.isStaticRenderLodActive
                    ? (c.hasSelection ? '已筛选 · 画质降采样' : '画质降采样')
                    : c.hasSelection
                    ? '已筛选'
                    : null,
              ),
              ViewerInfoRow(
                label: '旋转中心',
                valueKey: const ValueKey<String>('viewer-info-pivot'),
                value: pivotLabel,
              ),
              if (c.isLoading) ...<Widget>[
                const SizedBox(height: 8),
                const Row(
                  children: <Widget>[
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    ),
                    SizedBox(width: 6),
                    Text(
                      '正在更新点云…',
                      style: TextStyle(fontSize: 11.5, color: PtColors.accent),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ] else ...<Widget>[
          // 「显示」浮窗只保留显示默认值；自由选区 / 旋转中心 / 重新加载 /
          // 数据概览已移到独立的「工具」浮窗（MapToolsPanel）。
          PanelSection(
            title: '显示默认值',
            children: <Widget>[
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
        ],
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

/// 标签 + 右对齐值的信息行（`数据概览` 的原始 / 显示 / 渲染 / 旋转中心）。
///
/// 公开供 [ViewerSettingsPanel]（实时建图页完整面板）与 `MapToolsPanel`
/// （回看页「地图工具」浮窗）共用，保持同一视觉与 value key。
class ViewerInfoRow extends StatelessWidget {
  const ViewerInfoRow({
    super.key,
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
                color: PtColors.warningSurface,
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

/// 「透视投影」开关行（v0.24，位于「点云显示」区；完整面板与回看「显示」
/// 浮窗共用）。
///
///  * 默认关闭 = **正交投影**：平行边不汇聚、近远面不重叠，边界 / 表面
///    更清晰（配合默认最高密度「超密 0.08m」）；
///  * 打开 = Capture 旧透视投影（近大远小）。
///
/// 整行可点（[InkWell]，key `viewer-toggle-perspective`）；右侧依次是当前
/// 模式文字 `正交` / `透视`（key `viewer-perspective-value`）与装饰性
/// [Switch]（用 [IgnorePointer] 包住，点击穿透到整行，避免一次点击切换两次；
/// 状态由 `controller.perspective` 驱动）。下方小字说明当前模式
/// （key `viewer-perspective-caption`，关 = `关：正交（边界更清晰）`）。
class _PerspectiveToggleRow extends StatelessWidget {
  const _PerspectiveToggleRow({
    required this.perspective,
    required this.onChanged,
  });

  final bool perspective;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mode = perspective ? '透视' : '正交';
    final caption = perspective ? '开：透视（近大远小）' : '关：正交（边界更清晰）';
    return Semantics(
      container: true,
      toggled: perspective,
      enabled: true,
      label: '透视投影，$caption',
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey<String>('viewer-toggle-perspective'),
            onTap: () => onChanged(!perspective),
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '透视投影',
                            style: PtText.body.copyWith(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: PtColors.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            caption,
                            key: const ValueKey<String>(
                              'viewer-perspective-caption',
                            ),
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
                              color: PtColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      mode,
                      key: const ValueKey<String>('viewer-perspective-value'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                        color: perspective ? PtColors.accent : PtColors.muted,
                      ),
                    ),
                    const SizedBox(width: 4),
                    // 装饰性 Switch：不接收指针事件（点击穿透到整行 InkWell），
                    // 避免一次点击切换两次；状态与模式文字一起由整行切换。
                    IgnorePointer(
                      child: Switch(
                        value: perspective,
                        onChanged: (value) => onChanged(value),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
