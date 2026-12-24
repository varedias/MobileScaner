import 'json_utils.dart';

/// How the point cloud is coloured (`mode` in the bridge contract).
enum ColorMode {
  zHeight('Z 高度'),
  intensity('反射强度'),
  flat('单色'),
  x('X 坐标'),
  y('Y 坐标');

  const ColorMode(this.label);

  /// Simplified Chinese label shown in the display settings page.
  final String label;

  /// Wire value used in the `visual` JSON map.
  int get wireValue => index;

  /// Parses a wire value; unknown values fall back to [zHeight].
  static ColorMode fromWire(Object? value) {
    final index = jsonIntOrNull(value);
    if (index == null || index < 0 || index >= values.length) return zHeight;
    return values[index];
  }
}

/// Colour transfer function (`palette`).
enum ColorPalette {
  tealOrange('青橙'),
  rainbow('彩虹'),
  grayscale('灰度');

  const ColorPalette(this.label);

  final String label;

  int get wireValue => index;

  static ColorPalette fromWire(Object? value) {
    final index = jsonIntOrNull(value);
    if (index == null || index < 0 || index >= values.length) return tealOrange;
    return values[index];
  }
}

/// Point sprite shape (`shape`).
enum PointShape {
  circle('圆点'),
  square('方点');

  const PointShape(this.label);

  final String label;

  int get wireValue => index;

  static PointShape fromWire(Object? value) {
    final index = jsonIntOrNull(value);
    if (index == null || index < 0 || index >= values.length) return circle;
    return values[index];
  }
}

/// Map backdrop (`background`).
enum SceneBackground {
  deepBlue('深蓝'),
  deepGray('深灰'),
  pureBlack('纯黑'),
  light('浅色');

  const SceneBackground(this.label);

  final String label;

  int get wireValue => index;

  /// Whether the map backdrop is light (used to adapt the legend card).
  bool get isLight => this == light;

  /// Approximate backdrop colour, used by the non-Android placeholder.
  int get previewColor => switch (this) {
    deepBlue => 0xFF060B12,
    deepGray => 0xFF121417,
    pureBlack => 0xFF000000,
    light => 0xFFE9EEF2,
  };

  static SceneBackground fromWire(Object? value) {
    final index = jsonIntOrNull(value);
    if (index == null || index < 0 || index >= values.length) return deepBlue;
    return values[index];
  }
}

/// Camera preset (`view`). Non-zero presets imply an orthographic projection
/// on the native side; the bridge applies that when it receives the new map.
enum CameraView {
  free('自由'),
  top('俯视'),
  front('正视'),
  side('侧视');

  const CameraView(this.label);

  final String label;

  int get wireValue => index;

  static CameraView fromWire(Object? value) {
    final index = jsonIntOrNull(value);
    if (index == null || index < 0 || index >= values.length) return free;
    return values[index];
  }
}

/// Allowed values for `budget` (point cap for rendering the whole map).
abstract final class RenderBudget {
  /// Exact wire values required by the bridge contract (`0` = all points).
  static const List<int> values = <int>[
    25000,
    50000,
    100000,
    500000,
    1000000,
    2000000,
    5000000,
    0,
  ];

  /// Simplified Chinese labels; the first seven are approximate ("万" = 10k).
  static const Map<int, String> labels = <int, String>{
    25000: '2.5 万点',
    50000: '5 万点',
    100000: '10 万点',
    500000: '50 万点',
    1000000: '100 万点',
    2000000: '200 万点',
    5000000: '500 万点',
    0: '全部',
  };

  /// Unknown wire values are normalised to [values]'s "all points" entry.
  static int normalize(Object? value) {
    final parsed = jsonIntOrNull(value);
    if (parsed != null && labels.containsKey(parsed)) return parsed;
    return 0;
  }

  static String labelFor(int value) => labels[value] ?? labels[0]!;
}

/// Grid spacing options in metres (`gridStep`).
abstract final class GridSteps {
  static const List<double> values = <double>[0.5, 1, 2, 5, 10];

  static String labelFor(double value) {
    final text = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
    return '$text m';
  }
}

/// The full visual-settings map (`visual` in the bridge contract).
///
/// All keys are camelCase and are sent back unchanged on every edit. Use
/// [copyWith] to derive a modified map and pass the *whole* object to
/// `setVisual`.
class VisualSettings {
  const VisualSettings({
    this.visible = true,
    this.grid = true,
    this.axes = true,
    this.legend = true,
    this.autoRange = true,
    this.invert = false,
    this.clip = false,
    this.orthographic = false,
    this.trajectory = true,
    this.trajectoryMarkers = true,
    this.trajectoryColor = defaultTrajectoryColor,
    this.trajectoryWidth = 3.0,
    this.mode = ColorMode.zHeight,
    this.palette = ColorPalette.tealOrange,
    this.shape = PointShape.circle,
    this.background = SceneBackground.deepBlue,
    this.view = CameraView.free,
    this.budget = 0,
    this.flatColor = defaultFlatColor,
    this.pointSize = 3.0,
    this.alpha = 1.0,
    this.min = -2.0,
    this.max = 6.0,
    this.clipMin = -2.0,
    this.clipMax = 6.0,
    this.gridStep = 1.0,
    this.gridZ = 0.0,
  });

  /// Default trajectory colour from the contract (opaque warm gold).
  static const int defaultTrajectoryColor = 4294953822;

  /// Default flat colour from the contract (mint).
  static const int defaultFlatColor = 4284741316;

  /// [defaults] mirrors the contract's example visual map.
  static const VisualSettings defaults = VisualSettings();

  final bool visible;
  final bool grid;
  final bool axes;
  final bool legend;
  final bool autoRange;
  final bool invert;
  final bool clip;
  final bool orthographic;
  final bool trajectory;
  final bool trajectoryMarkers;
  final int trajectoryColor;
  final double trajectoryWidth;
  final ColorMode mode;
  final ColorPalette palette;
  final PointShape shape;
  final SceneBackground background;
  final CameraView view;
  final int budget;
  final int flatColor;
  final double pointSize;
  final double alpha;

  /// Colour-scale domain minimum / maximum.
  final double min;
  final double max;

  /// Height-clip range (metres); only used when [clip] is true.
  final double clipMin;
  final double clipMax;

  /// Grid spacing in metres and grid plane height (metres).
  final double gridStep;
  final double gridZ;

  /// Parses the native `visual` map, using contract defaults for missing or
  /// malformed fields.
  factory VisualSettings.fromJson(Object? raw) {
    final json = jsonMap(raw);
    return VisualSettings(
      visible: jsonBool(json['visible'], fallback: true),
      grid: jsonBool(json['grid'], fallback: true),
      axes: jsonBool(json['axes'], fallback: true),
      legend: jsonBool(json['legend'], fallback: true),
      autoRange: jsonBool(json['autoRange'], fallback: true),
      invert: jsonBool(json['invert']),
      clip: jsonBool(json['clip']),
      orthographic: jsonBool(json['orthographic']),
      trajectory: jsonBool(json['trajectory'], fallback: true),
      trajectoryMarkers: jsonBool(json['trajectoryMarkers'], fallback: true),
      trajectoryColor: jsonInt(
        json['trajectoryColor'],
        fallback: defaultTrajectoryColor,
      ),
      trajectoryWidth: jsonDouble(json['trajectoryWidth'], fallback: 3.0),
      mode: ColorMode.fromWire(json['mode']),
      palette: ColorPalette.fromWire(json['palette']),
      shape: PointShape.fromWire(json['shape']),
      background: SceneBackground.fromWire(json['background']),
      view: CameraView.fromWire(json['view']),
      budget: RenderBudget.normalize(json['budget']),
      flatColor: jsonInt(json['flatColor'], fallback: defaultFlatColor),
      pointSize: jsonDouble(json['pointSize'], fallback: 3.0),
      alpha: jsonDouble(json['alpha'], fallback: 1.0),
      min: jsonDouble(json['min'], fallback: -2.0),
      max: jsonDouble(json['max'], fallback: 6.0),
      clipMin: jsonDouble(json['clipMin'], fallback: -2.0),
      clipMax: jsonDouble(json['clipMax'], fallback: 6.0),
      gridStep: jsonDouble(json['gridStep'], fallback: 1.0),
      gridZ: jsonDouble(json['gridZ'], fallback: 0.0),
    );
  }

  /// Serialises every contract key (and only those keys).
  Map<String, dynamic> toJson() => <String, dynamic>{
    'visible': visible,
    'grid': grid,
    'axes': axes,
    'legend': legend,
    'autoRange': autoRange,
    'invert': invert,
    'clip': clip,
    'orthographic': orthographic,
    'trajectory': trajectory,
    'trajectoryMarkers': trajectoryMarkers,
    'trajectoryColor': trajectoryColor,
    'trajectoryWidth': trajectoryWidth,
    'mode': mode.wireValue,
    'palette': palette.wireValue,
    'shape': shape.wireValue,
    'background': background.wireValue,
    'view': view.wireValue,
    'budget': budget,
    'flatColor': flatColor,
    'pointSize': pointSize,
    'alpha': alpha,
    'min': min,
    'max': max,
    'clipMin': clipMin,
    'clipMax': clipMax,
    'gridStep': gridStep,
    'gridZ': gridZ,
  };

  /// Returns a copy with the given fields replaced. `null` keeps a field.
  VisualSettings copyWith({
    bool? visible,
    bool? grid,
    bool? axes,
    bool? legend,
    bool? autoRange,
    bool? invert,
    bool? clip,
    bool? orthographic,
    bool? trajectory,
    bool? trajectoryMarkers,
    int? trajectoryColor,
    double? trajectoryWidth,
    ColorMode? mode,
    ColorPalette? palette,
    PointShape? shape,
    SceneBackground? background,
    CameraView? view,
    int? budget,
    int? flatColor,
    double? pointSize,
    double? alpha,
    double? min,
    double? max,
    double? clipMin,
    double? clipMax,
    double? gridStep,
    double? gridZ,
  }) {
    return VisualSettings(
      visible: visible ?? this.visible,
      grid: grid ?? this.grid,
      axes: axes ?? this.axes,
      legend: legend ?? this.legend,
      autoRange: autoRange ?? this.autoRange,
      invert: invert ?? this.invert,
      clip: clip ?? this.clip,
      orthographic: orthographic ?? this.orthographic,
      trajectory: trajectory ?? this.trajectory,
      trajectoryMarkers: trajectoryMarkers ?? this.trajectoryMarkers,
      trajectoryColor: trajectoryColor ?? this.trajectoryColor,
      trajectoryWidth: trajectoryWidth ?? this.trajectoryWidth,
      mode: mode ?? this.mode,
      palette: palette ?? this.palette,
      shape: shape ?? this.shape,
      background: background ?? this.background,
      view: view ?? this.view,
      budget: budget ?? this.budget,
      flatColor: flatColor ?? this.flatColor,
      pointSize: pointSize ?? this.pointSize,
      alpha: alpha ?? this.alpha,
      min: min ?? this.min,
      max: max ?? this.max,
      clipMin: clipMin ?? this.clipMin,
      clipMax: clipMax ?? this.clipMax,
      gridStep: gridStep ?? this.gridStep,
      gridZ: gridZ ?? this.gridZ,
    );
  }

  /// `#RRGGBB` representation of [flatColor] (alpha is ignored).
  String get flatColorHex =>
      '#${(flatColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  @override
  bool operator ==(Object other) =>
      other is VisualSettings && other.hashCode == hashCode;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    visible,
    grid,
    axes,
    legend,
    autoRange,
    invert,
    clip,
    orthographic,
    trajectory,
    trajectoryMarkers,
    trajectoryColor,
    trajectoryWidth,
    mode,
    palette,
    shape,
    background,
    view,
    budget,
    flatColor,
    pointSize,
    alpha,
    min,
    max,
    clipMin,
    clipMax,
    gridStep,
    gridZ,
  ]);

  @override
  String toString() => 'VisualSettings(${toJson()})';
}
