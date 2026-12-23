import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Festival of Lights: see menorah_scene.dart.
const StarTheme kMenorah = StarTheme(
  id: 'menorah',
  name: 'Festival of Lights',
  blurb: 'A Hanukkah menorah whose flames dance to the song. Light the candles, spin the dreidels.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  trim: Trim.brass,
  bg: Color(0xFF060B1C),
  bg2: Color(0xFF0C1632),
  surface: Color(0xFF1B2A52),
  surfaceHi: Color(0xFF27407A),
  panel: Color(0xFF111D3C),
  text: Color(0xFFF4F1E8),
  subtext: Color(0xFFA6B6D6),
  accent: Color(0xFFFFCB70),
  accent2: Color(0xFF2F62C8),
  cool: Color(0xFFA9C4F2),
  good: Color(0xFF4E9FB0),
  danger: Color(0xFFE0708A),
  pebbles: [
    Color(0xFF2C56A8), Color(0xFFA87F38), Color(0xFF66789C), Color(0xFF1F7A94),
    Color(0xFF4A4FA6), Color(0xFF8C6A44), Color(0xFF3A6E9E), Color(0xFF7A6CA8),
  ],
);
