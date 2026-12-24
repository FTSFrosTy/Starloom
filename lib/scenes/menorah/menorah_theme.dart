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
  trim: Trim.filigree,
  bg: Color(0xFF050918),
  bg2: Color(0xFF0A1434),
  surface: Color(0xFF152758),
  surfaceHi: Color(0xFF1F429A),
  panel: Color(0xFF0C1840),
  text: Color(0xFFF7F3E8),
  subtext: Color(0xFFBAC8E6),
  accent: Color(0xFFFFCB70),
  accent2: Color(0xFF2F62C8),
  cool: Color(0xFFB4CCF6),
  good: Color(0xFF4E9FB0),
  danger: Color(0xFFE0708A),
  pebbles: [
    Color(0xFF2453B4), Color(0xFFB0843A), Color(0xFF71829F), Color(0xFF1B7494),
    Color(0xFF4346AE), Color(0xFF94683A), Color(0xFF2F6BA8), Color(0xFF7661B4),
  ],
);
