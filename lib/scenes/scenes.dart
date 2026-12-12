import '../theme/palette.dart';
import 'scene.dart';
import 'haze/haze_scene.dart';
import 'warp/warp_scene.dart';
import 'neonrain/neonrain_scene.dart';
import 'lava/lava_scene.dart';
import 'aurora/aurora_scene.dart';
import 'chrome/chrome_scene.dart';

/// Makes the scene for a [BackdropKind.scene] theme id, or null.
Scene Function()? sceneMaker(String id) => switch (id) {
      'haze' => HazeScene.new,
      'warp' => WarpScene.new,
      'neonrain' => NeonRainScene.new,
      'lava' => LavaScene.new,
      'aurora' => AuroraScene.new,
      'chrome' => ChromeScene.new,
      _ => null,
    };

/// The scene for [theme], if it is a scene theme.
Scene Function()? sceneFor(StarTheme theme) => theme.backdrop == BackdropKind.scene ? sceneMaker(theme.id) : null;
