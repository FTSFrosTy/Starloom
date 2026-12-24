import '../theme/palette.dart';
import 'scene.dart';
import 'haze/haze_scene.dart';
import 'warp/warp_scene.dart';
import 'neonrain/neonrain_scene.dart';
import 'lava/lava_scene.dart';
import 'aurora/aurora_scene.dart';
import 'chrome/chrome_scene.dart';
import 'frostpane/frostpane_scene.dart';
import 'evergreen/evergreen_scene.dart';
import 'menorah/menorah_scene.dart';
import 'snowglobe/snowglobe_scene.dart';
import 'sleigh/sleigh_scene.dart';

/// Makes the scene for a [BackdropKind.scene] theme id, or null.
Scene Function()? sceneMaker(String id) => switch (id) {
      'haze' => HazeScene.new,
      'warp' => WarpScene.new,
      'neonrain' => NeonRainScene.new,
      'lava' => LavaScene.new,
      'aurora' => AuroraScene.new,
      'chrome' => ChromeScene.new,
      'frostpane' => FrostPaneScene.new,
      'evergreen' => EvergreenScene.new,
      'menorah' => MenorahScene.new,
      'snowglobe' => SnowGlobeScene.new,
      'sleigh' => SleighScene.new,
      _ => null,
    };

/// The scene for [theme], if it is a scene theme.
Scene Function()? sceneFor(StarTheme theme) => theme.backdrop == BackdropKind.scene ? sceneMaker(theme.id) : null;
