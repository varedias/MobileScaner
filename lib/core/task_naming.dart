/// Task and output naming shared by acquisition, algorithm and file manager.
///
/// Every capture/mapping task is identified by the moment the operator presses
/// "开始": `<prefix>_<yyyyMMdd_HHmmss>_H`. The same base name is used for the
/// `.zz` recording (save-archive mode) and the `.pcd` map (live-mapping mode),
/// so a task's outputs sort chronologically and stay recognisable in the file
/// manager and PCD library.
library;

const String kTaskNamePrefix = 'L';
const String kTaskNameSuffix = 'H';

String _two(int value) => value.toString().padLeft(2, '0');

/// Capture-start timestamp in the compact local form `yyyyMMdd_HHmmss`.
String taskTimestamp(DateTime startedAt) {
  final t = startedAt.toLocal();
  return '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}'
      '_${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';
}

/// Task base name: `L_<capture start timestamp>_H` (no extension).
String taskBaseName(DateTime startedAt) =>
    '${kTaskNamePrefix}_${taskTimestamp(startedAt)}_$kTaskNameSuffix';

/// Default recording name for save-archive mode: `L_<timestamp>_H.zz`.
String archiveFileName(DateTime startedAt) => '${taskBaseName(startedAt)}.zz';

/// Default map name for live-mapping mode: `L_<timestamp>_H.pcd`.
String pcdFileName(DateTime startedAt) => '${taskBaseName(startedAt)}.pcd';

/// Internal working files live in the app cache, not in the user's library:
/// the native archive is an internal incremental map format, and the CSV is
/// the trajectory used for debugging/recovery.
String archiveCacheFileName(DateTime startedAt) =>
    '${taskBaseName(startedAt)}.ptmap';
String trajectoryCacheFileName(DateTime startedAt) =>
    '${taskBaseName(startedAt)}_trajectory.csv';

/// Fixed cache name used by the live viewer (overwritten on every snapshot).
const String kLiveSnapshotCacheName = 'live_view_snapshot.pcd';
