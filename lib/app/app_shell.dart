import 'package:flutter/material.dart';

import '../license/license_service.dart';
import '../license/license_state.dart';
import '../task/mapping_task_controller.dart';
import '../theme.dart';
import '../ui/files/file_manager_page.dart';
import '../ui/library/pcd_library_page.dart';
import '../ui/license/settings_page.dart';
import '../ui/live/live_mapping_page.dart';

/// Four-tab shell of the fused app, styled after Capture:
///
/// a white rounded top tab bar (`建图 / 文件 / 地图 / 设置`; active tab on a
/// light-blue fill with bold blue text) above an [IndexedStack] of the pages.
/// The live page stays alive in the stack and the task controller is owned by
/// the app root — switching tabs never interrupts a running task.
///
/// `onReplayFile` lets the file manager start an imported `.zz / .pcap` replay
/// test: it refuses while a task is active, otherwise switches to 建图 and
/// starts the replay.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.task,
    required this.license,
    required this.licenseService,
    required this.onLicenseDeactivated,
  });

  final MappingTaskController task;
  final LicenseState license;
  final LicenseService licenseService;
  final Future<void> Function() onLicenseDeactivated;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  void _select(int index) {
    if (_index == index) return;
    setState(() => _index = index);
  }

  /// 文件页的「回放测试」入口：任务进行中拒绝；否则切到建图页并开始回放。
  Future<void> _onReplayFile(String path) async {
    final task = widget.task;
    if (task.isActive) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('任务进行中，请先停止'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    _select(0);
    await task.startReplay(path);
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 460;
    return Scaffold(
      backgroundColor: PtColors.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _TopTabBar(index: _index, onSelect: _select, compact: compact),
            Expanded(
              child: IndexedStack(
                index: _index,
                children: <Widget>[
                  LiveMappingPage(
                    task: widget.task,
                    onOpenLibrary: () => _select(2),
                    onOpenFiles: () => _select(1),
                  ),
                  FileManagerPage(
                    task: widget.task,
                    onReplayFile: _onReplayFile,
                  ),
                  PcdLibraryPage(task: widget.task),
                  SettingsPage(
                    licenseService: widget.licenseService,
                    license: widget.license,
                    onDeactivated: widget.onLicenseDeactivated,
                    version: widget.task.version,
                    build: widget.task.build,
                    storageDirectory: widget.task.outputDirectory,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.label, this.keyName);

  final String label;
  final String keyName;
}

/// Capture-style top tab bar: one white rounded container, four equal tabs,
/// the active tab filled with light blue (#DCEBFB) and bold blue text.
class _TopTabBar extends StatelessWidget {
  const _TopTabBar({
    required this.index,
    required this.onSelect,
    required this.compact,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final bool compact;

  static const _items = <_NavItem>[
    _NavItem('建图', 'nav-live'),
    _NavItem('文件', 'nav-files'),
    _NavItem('地图', 'nav-maps'),
    _NavItem('设置', 'nav-settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final barHeight = compact ? 36.0 : 42.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, compact ? 6 : 8, 10, compact ? 4 : 6),
      child: Container(
        key: const ValueKey<String>('app-top-tabs'),
        height: barHeight + 8,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: PtColors.surface,
          borderRadius: BorderRadius.circular(PtRadii.card),
          border: Border.all(color: PtColors.border),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < _items.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: _TabButton(
                  item: _items[i],
                  selected: i == index,
                  compact: compact,
                  onTap: () => onSelect(i),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? PtColors.accent : PtColors.textSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: '${item.label}标签页',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? PtColors.accentSurface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? const Color(0xFFBBD9F5) : Colors.transparent,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>(item.keyName),
            onTap: onTap,
            child: Center(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 13.5 : 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  height: 1.2,
                  letterSpacing: 0.2,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
