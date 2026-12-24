import 'package:flutter/material.dart';

import '../license/license_service.dart';
import '../license/license_state.dart';
import '../task/mapping_task_controller.dart';
import '../theme.dart';
import '../ui/files/file_manager_page.dart';
import '../ui/library/pcd_library_page.dart';
import '../ui/license/settings_page.dart';
import '../ui/live/live_mapping_page.dart';

/// Four-tab shell of the fused app:
/// 建图 (live capture + mapping) · 文件 (recordings & maps) · 地图 (PCD library)
/// · 设置 (registration code & about).
///
/// The live page stays alive in an [IndexedStack], and the task controller is
/// owned by the app root — switching tabs never interrupts a running task.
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: PtColors.bg,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: <Widget>[
            LiveMappingPage(
              task: widget.task,
              onOpenLibrary: () => _select(2),
              onOpenFiles: () => _select(1),
            ),
            FileManagerPage(task: widget.task),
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
      bottomNavigationBar: _BottomNav(index: _index, onSelect: _select),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  static const _items = <_NavItem>[
    _NavItem('建图', Icons.radar_rounded, 'nav-live'),
    _NavItem('文件', Icons.folder_open_rounded, 'nav-files'),
    _NavItem('地图', Icons.map_outlined, 'nav-maps'),
    _NavItem('设置', Icons.tune_rounded, 'nav-settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0A151F),
        border: Border(top: BorderSide(color: PtColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: <Widget>[
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: _NavButton(
                    item: _items[i],
                    selected: i == index,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.label, this.icon, this.keyName);

  final String label;
  final IconData icon;
  final String keyName;
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? PtColors.accent : PtColors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: '${item.label}标签页',
      child: InkResponse(
        key: ValueKey<String>(item.keyName),
        onTap: onTap,
        radius: 28,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(item.icon, size: 21, color: color),
            const SizedBox(height: 3),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
