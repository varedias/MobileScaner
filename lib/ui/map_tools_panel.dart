import 'dart:async';

import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../theme.dart';
import '../viewer/point_cloud_viewer.dart';
import 'viewer_settings_page.dart' show ViewerInfoRow;
import 'widgets/panel_widgets.dart';
import 'widgets/pt_buttons.dart';

/// 「地图工具」浮窗内容（PCD 回看页专用，v0.22 从「显示设置」拆分）。
///
/// 显示设置只负责“怎么画”（点大小 / 着色 / 背景 / 坐标轴 / 轨迹 / 密度 /
/// 恢复默认）；本面板收集 Capture 查看器里的**地图操作**，由宿主
/// [PcdViewerPage] 包在 `OverlayPanel`（右侧停靠、非模态，标题 `地图工具`）里：
///
///  * **自由选区**：`viewer-selection-toggle`（开始选区 / 退出选区）、
///    `viewer-selection-clear`（清除选区，恢复全量显示）、
///    `viewer-selection-summary`（`已筛选：显示 N / M 点`）。按「开始选区」后
///    宿主会关闭本面板让画布无遮挡，单指画闭合圈即自动筛选（选区行为由
///    共享 [PointCloudViewerController] 完成，未改动）；再次打开「工具」可
///    清除选区或退出选区；
///  * **旋转中心**：当前旋转中心值（`viewer-pivot-current`）+ 点选旋转中心
///    （`viewer-pick-pivot`，单次点击画布选点）+ 旋转中心归零
///    （`viewer-reset-pivot`，Capture 的“旋转中心归零”）；双击选点仍可用；
///  * **重新加载**（`viewer-map-reload`）：从磁盘重新读取 PCD 与轨迹侧车，
///    保留相机 / 旋转中心 / 全屏 / 面板；加载中禁用并显示进度；
///  * **数据概览**：`viewer-info-source` / `viewer-info-display` /
///    `viewer-info-render`（交互降采样 / 已筛选标记）/ `viewer-info-pivot`。
///
/// 面板本身无状态，数据全部来自 [controller]；宿主用 `ListenableBuilder`
/// 监听控制器后重建本面板，因此选区 / 旋转中心 / 重载后的统计会实时刷新。
class MapToolsPanel extends StatelessWidget {
  const MapToolsPanel({
    super.key,
    required this.controller,
    required this.onReload,
    this.reloading = false,
    this.onRequestClose,
  });

  /// 共享点云查看器控制器（选区 / 旋转中心 / 统计）。
  final PointCloudViewerController controller;

  /// 「重新加载」回调：由宿主重新读取 PCD + 轨迹侧车（非破坏性）。
  final Future<void> Function() onReload;

  /// 是否正在重新加载（= `controller.isLoading`）；加载中禁用按钮并显示进度。
  final bool reloading;

  /// 开始 / 退出选区后由宿主关闭面板，避免遮挡画布。
  final VoidCallback? onRequestClose;

  /// 旋转中心坐标格式：两位小数；把 `-0.00` 归一成 `0.00`（viewer→source
  /// 轴变换会带出负零，归零后应显示 `(0.00, 0.00, 0.00)`）。
  static String _axis(double value) =>
      (value.abs() < 0.005 ? 0.0 : value).toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final pivot = c.pivotSource;
    final pivotLabel =
        '(${_axis(pivot.x)}, ${_axis(pivot.y)}, ${_axis(pivot.z)})';

    return PanelScrollBody(
      scrollKey: const ValueKey<String>('map-tools-scroll'),
      children: <Widget>[
        PanelSection(
          title: '自由选区',
          topGap: 10,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-pick-pivot'),
                  label: c.pivotPickMode ? '点击点云…' : '点选旋转中心',
                  icon: Icons.my_location_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed:
                      c.hasData &&
                          !c.poseCameraActive &&
                          !c.selectionModeEnabled &&
                          !c.isSelectingRegion
                      ? () {
                          c.beginPivotPick();
                          onRequestClose?.call();
                        }
                      : null,
                ),
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-selection-toggle'),
                  label: c.selectionModeEnabled ? '退出选区' : '开始选区',
                  icon: c.selectionModeEnabled
                      ? Icons.crop_free_rounded
                      : Icons.crop_square_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  // 切换选区模式后关闭面板，让画布无遮挡（绘制 / 退出 / 清除
                  // 均可再次打开「工具」触达；清除按钮保留在面板内）。
                  onPressed: c.hasData
                      ? () {
                          c.toggleSelectionMode();
                          onRequestClose?.call();
                        }
                      : null,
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
          title: '旋转中心',
          children: <Widget>[
            ViewerInfoRow(
              label: '当前旋转中心',
              valueKey: const ValueKey<String>('viewer-pivot-current'),
              value: pivotLabel,
            ),
            const SizedBox(height: 8),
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
              ],
            ),
          ],
        ),
        PanelSection(
          title: '地图',
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                PtSecondaryButton(
                  key: const ValueKey<String>('viewer-map-reload'),
                  label: reloading ? '重新加载中…' : '重新加载',
                  icon: Icons.refresh_rounded,
                  expand: false,
                  dense: true,
                  height: 42,
                  onPressed: reloading ? null : () => unawaited(onReload()),
                ),
                if (reloading)
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                      SizedBox(width: 6),
                      Text(
                        '正在重新加载…',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: PtColors.accent,
                        ),
                      ),
                    ],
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
          ],
        ),
      ],
    );
  }
}
