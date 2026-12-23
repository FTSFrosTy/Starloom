import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Frosted Window: see frostpane_scene.dart.
const StarTheme kFrostPane = StarTheme(
  id: 'frostpane',
  name: 'Frosted Window',
  blurb: 'Draw on a frozen window with a finger or the mouse. The ice creeps back, faster on the beat.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  trim: Trim.drift,
  bg: Color(0xFF060A14),
  bg2: Color(0xFF0C1424),
  surface: Color(0xFF1C2840),
  surfaceHi: Color(0xFF27385A),
  panel: Color(0xFF121C30),
  text: Color(0xFFE6F0F8),
  subtext: Color(0xFFB2C5D8),
  accent: Color(0xFFFFC96B),
  accent2: Color(0xFFB8323A),
  cool: Color(0xFF8FB8E8),
  good: Color(0xFF4FA07A),
  danger: Color(0xFFE0607A),
  pebbles: [
    Color(0xFFB0383E), Color(0xFF2E7A54), Color(0xFFB8862E), Color(0xFF4E6AA0),
    Color(0xFF8C3A5A), Color(0xFF3A8A8A), Color(0xFFA85A34), Color(0xFF5A72B8),
  ],
);
