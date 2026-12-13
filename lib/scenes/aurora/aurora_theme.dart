import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Aurora: a winter night, northern lights over clay peaks and a frozen
/// lake (see aurora_scene.dart). Deep night blue, aurora green and teal.
const StarTheme kAurora = StarTheme(
  id: 'aurora',
  name: 'Aurora',
  blurb: 'Northern lights over clay peaks, the curtains dancing with the music.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  trim: Trim.snow,
  bg: Color(0xFF060A14),
  bg2: Color(0xFF0C1424),
  surface: Color(0xFF1C2840),
  surfaceHi: Color(0xFF27385A),
  panel: Color(0xFF121C30),
  text: Color(0xFFE6F0F8),
  subtext: Color(0xFF9AB0C6),
  accent: Color(0xFF5BE8B0),
  accent2: Color(0xFF1E8C74),
  cool: Color(0xFF8FB8E8),
  good: Color(0xFF4FA07A),
  danger: Color(0xFFE0607A),
  pebbles: [
    Color(0xFF2E8C74), Color(0xFF4E6AA0), Color(0xFF8A5AB8), Color(0xFF3A9A9A),
    Color(0xFFB0558C), Color(0xFF5A72B8), Color(0xFF4A8A6A), Color(0xFF6E5AA8),
  ],
);
