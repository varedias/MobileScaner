/// Lifecycle of one acquisition/mapping task.
///
/// `idle` → `starting` → `capturing` → `stopping` → `completed` | `failed`.
/// The task controller (not the page) owns this state and its timers, so the
/// session survives navigation inside the app. A new task may be started from
/// `idle`, `completed` or `failed`.
enum TaskPhase {
  idle('待机'),
  starting('准备中'),
  capturing('进行中'),
  stopping('正在收尾'),
  completed('已完成'),
  failed('失败');

  const TaskPhase(this.label);

  final String label;

  bool get isActive =>
      this == starting || this == capturing || this == stopping;
  bool get isTerminal => this == completed || this == failed;
}
