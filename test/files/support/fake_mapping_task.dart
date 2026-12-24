import 'package:flutter/foundation.dart';
import 'package:pointtrail_flutter/task/mapping_task_controller.dart';

/// 文件 / 地图库页面测试用的轻量任务替身。
///
/// 只实现页面实际使用的 `outputDirectory`、`filesRevision` 与 ChangeNotifier
/// 能力；其余 [MappingTaskController] 成员在被访问时会抛 `NoSuchMethodError`
/// （页面契约上不应触碰它们）。
class FakeMappingTask extends ChangeNotifier implements MappingTaskController {
  FakeMappingTask({String? outputDirectory, int filesRevision = 0})
    : _outputDirectory = outputDirectory,
      _filesRevision = filesRevision;

  String? _outputDirectory;
  int _filesRevision;

  @override
  String? get outputDirectory => _outputDirectory;

  @override
  int get filesRevision => _filesRevision;

  /// 模拟任务写出新文件：递增 `filesRevision` 并通知（页面应自动重新扫描）。
  void bumpRevision() {
    _filesRevision++;
    notifyListeners();
  }

  /// 模拟任务其它状态刷新（计时 tick 等）：版本号不变，页面不应重复扫描。
  void tick() => notifyListeners();

  /// 模拟输出目录就绪 / 变更。
  void setOutputDirectory(String? directory) {
    _outputDirectory = directory;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
