import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Under the Tree: see evergreen_scene.dart.
const StarTheme kEvergreen = StarTheme(
  id: 'evergreen',
  name: 'Under the Tree',
  blurb: 'A big Christmas tree whose lights play the song. Swing the ornaments, tap to light the star.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  trim: Trim.drift,
  bg: Color(0xFF080D0A),
  bg2: Color(0xFF0F1812),
  surface: Color(0xFF20332A),
  surfaceHi: Color(0xFF2D473A),
  panel: Color(0xFF13201A),
  text: Color(0xFFF6F0E3),
  subtext: Color(0xFFB2C4B6),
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
