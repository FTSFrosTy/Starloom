import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../scenes/themes.dart';
import 'clay_shapes.dart';

export '../scenes/themes.dart';

/// How a theme draws its background.
enum BackdropKind {
  /// The painted moonlit set (moon, stars, hills, moths). The original look.
  moonlit,

  /// A pre-rendered 3D clay set (an image plate) with live overlays.
  plate,

  /// A trippy light show (see LightShowBackground) behind every screen.
  lightShow,

  /// A full-screen GPU scene that plays with the music (lib/scenes/).
  scene,
}

/// A finishing touch on every clay slab, so each theme's buttons and
/// panels feel like they belong to its set.
enum Trim {
  none,

  /// A thin brass rim, with rivets on the bigger panels.
  brass,

  /// A wet sheen along the top and a couple of clinging bubbles.
  wet,

  /// Moss growing over the top edge.
  moss,

  /// A wrought-iron rim with rivets.
  iron,

  /// Hand stitching around the edge.
  stitch,

  /// A lumpy cap of snow along the top.
  snow,

  /// Deep, living snow: it builds up, and can be brushed and shaken off
  /// (see widgets/drift_snow.dart).
  drift,
  /// Silver with a gold inlay, olive leaves and a pomegranate engraved in
  /// the corners of the bigger panels.
  filigree,
}

/// What the app's panels, buttons and borders are made of.
enum Skin {
  /// Plasticine, the stop-motion look.
  clay,

  /// Glossy glass and chrome, like an early-2000s media player.
  glass,

  /// Modern liquid glass: dark smoked panels with a hairline silver edge,
  /// soft corners, quiet shadows and a soft glow on selected pieces.
  liquid,
}

/// How the theme's music visualizer is built (see ThemeVisualizer).
enum VisStyle {
  /// Wax candles on a shelf, flames leap with each band.
  candles('Candles'),

  /// Oil lanterns swinging on a sagging rope.
  lanterns('Lanterns'),

  /// Glowing icicles under a snowy eave.
  icicles('Icicles'),

  /// Singing jack-o'-lanterns that hop.
  pumpkins('Pumpkins'),

  /// A brass music-box comb plucked by a pinned drum.
  musicBox('Music box'),

  /// Glowing clay jellyfish that pulse and trail tentacles.
  jellyfish('Jellyfish'),

  /// Glow-mushrooms that grow and puff spores.
  mushrooms('Mushrooms');

  const VisStyle(this.label);
  final String label;

  static VisStyle? byName(String? name) => VisStyle.values.where((v) => v.name == name).firstOrNull;
}

/// What the music-reactive motes over the app look like (see UiFx).
enum MoteStyle { embers, dust, snow, leaves, notes, bubbles, spores, none }

/// Everything that changes between themes.
class StarTheme {
  const StarTheme({
    required this.id,
    required this.name,
    required this.dark,
    required this.bg,
    required this.bg2,
    required this.surface,
    required this.surfaceHi,
    required this.panel,
    required this.text,
    required this.subtext,
    required this.accent,
    required this.accent2,
    required this.cool,
    required this.good,
    required this.danger,
    required this.pebbles,
    this.backdrop = BackdropKind.moonlit,
    this.plate,
    this.blurb = '',
    this.vis = VisStyle.candles,
    this.motes = MoteStyle.embers,
    this.skin = Skin.clay,
    this.trim = Trim.none,
  });

  final String id;
  final String name;
  final bool dark;

  /// Page background, darkest to lighter.
  final Color bg, bg2;

  /// Clay slabs: buttons, cards, chips.
  final Color surface, surfaceHi;

  /// Big clay panels (nav bar, sections).
  final Color panel;
  final Color text, subtext;

  /// Highlights: current song, selected tab, sliders.
  final Color accent;

  /// Strong buttons: play, primary actions.
  final Color accent2;
  final Color cool, good, danger;
  final List<Color> pebbles;
  final BackdropKind backdrop;

  /// Asset folder of the rendered set for [BackdropKind.plate] themes.
  final String? plate;
  final String blurb;

  /// The visualizer and the motes this theme uses.
  final VisStyle vis;
  final MoteStyle motes;
  final Skin skin;
  final Trim trim;

  /// Machine-made instead of clay (glass or liquid glass): clean edges,
  /// the plain sans, no wobble.
  bool get glass => skin == Skin.glass || skin == Skin.liquid;

  /// The modern liquid-glass skin (a refinement of [glass]).
  bool get liquid => skin == Skin.liquid;

  /// Text color that reads on [accent2] buttons.
  Color get onAccent => accent2.computeLuminance() > 0.45 ? const Color(0xFF1A1410) : const Color(0xFFFFF6E8);
}

const StarTheme kMoonlit = StarTheme(
  id: 'moonlit',
  name: 'Moonlit',
  blurb: 'The original: crooked moon, moths, candle flames.',
  dark: true,
  bg: Color(0xFF0D0A14),
  bg2: Color(0xFF1A1428),
  surface: Color(0xFF34284D),
  surfaceHi: Color(0xFF4A3466),
  panel: Color(0xFF241B35),
  text: Color(0xFFEDE3D0),
  subtext: Color(0xFF9B93A8),
  accent: Color(0xFFF2C14E),
  accent2: Color(0xFFE0782F),
  cool: Color(0xFF8FA9C4),
  good: Color(0xFF55705A),
  danger: Color(0xFFB0405F),
  pebbles: [
    Color(0xFF6F5A8E), Color(0xFF557A8C), Color(0xFF8C5A6E), Color(0xFF5E7A5A),
    Color(0xFF9A6A3E), Color(0xFF4F5F8F), Color(0xFF7E4E5E), Color(0xFF6A7F98),
  ],
);

const StarTheme kGothic = StarTheme(
  id: 'gothic',
  name: 'Gothic Town',
  blurb: 'Crooked spires, glowing windows, a giant moon.',
  dark: true,
  backdrop: BackdropKind.plate,
  plate: 'assets/plates/gothic.jpg',
  trim: Trim.iron,
  bg: Color(0xFF0B0D16),
  bg2: Color(0xFF151A2A),
  surface: Color(0xFF2B2A40),
  surfaceHi: Color(0xFF3C3456),
  panel: Color(0xFF1D1F30),
  text: Color(0xFFEDE6D6),
  subtext: Color(0xFF9DA3B8),
  accent: Color(0xFFF2B85A),
  accent2: Color(0xFFD9682B),
  cool: Color(0xFF7FA6C9),
  good: Color(0xFF4F7A6A),
  danger: Color(0xFFB54663),
  pebbles: [
    Color(0xFF3E5E66), Color(0xFF5E4870), Color(0xFF7A5634), Color(0xFF465072),
    Color(0xFF6B3E4E), Color(0xFF4A6656), Color(0xFF6E6248), Color(0xFF39486A),
  ],
);

const StarTheme kWestern = StarTheme(
  id: 'western',
  name: 'Ghost Town',
  blurb: 'Dusty main street, saloon fronts, a low desert sun.',
  dark: true,
  backdrop: BackdropKind.plate,
  plate: 'assets/plates/western.jpg',
  trim: Trim.stitch,
  vis: VisStyle.lanterns,
  motes: MoteStyle.dust,
  bg: Color(0xFF1E120C),
  bg2: Color(0xFF2C1A10),
  surface: Color(0xFF5A3420),
  surfaceHi: Color(0xFF74452A),
  panel: Color(0xFF3A2216),
  text: Color(0xFFF6E7D2),
  subtext: Color(0xFFC9A88A),
  accent: Color(0xFFFFB347),
  accent2: Color(0xFFE2552E),
  cool: Color(0xFF8FB3C7),
  good: Color(0xFF6E8B3D),
  danger: Color(0xFFC2453A),
  pebbles: [
    Color(0xFF8A4A26), Color(0xFF6B5A3A), Color(0xFF9A3A24), Color(0xFF5E6A3A),
    Color(0xFF7A6040), Color(0xFF4E5E6E), Color(0xFFA0602E), Color(0xFF6A3A2A),
  ],
);

const StarTheme kSnow = StarTheme(
  id: 'snow',
  name: 'Snow Village',
  blurb: 'Snow-capped cottages and pines on a bright winter day.',
  dark: false,
  backdrop: BackdropKind.plate,
  plate: 'assets/plates/snow.jpg',
  trim: Trim.snow,
  vis: VisStyle.icicles,
  motes: MoteStyle.snow,
  bg: Color(0xFFE6ECF5),
  bg2: Color(0xFFF5F8FC),
  surface: Color(0xFFCAD7E9),
  surfaceHi: Color(0xFFB2C5DF),
  panel: Color(0xFFDCE5F1),
  text: Color(0xFF1F2A3D),
  subtext: Color(0xFF55637C),
  accent: Color(0xFF2E6CB2),
  accent2: Color(0xFFC8442F),
  cool: Color(0xFF4F86C6),
  good: Color(0xFF3F7A5A),
  danger: Color(0xFFC23B3B),
  pebbles: [
    Color(0xFFB34A3A), Color(0xFF4F7CA8), Color(0xFFC79A4E), Color(0xFF6E8A58),
    Color(0xFF8A6AA8), Color(0xFF3F8A8A), Color(0xFFA86A4A), Color(0xFF5A6E9A),
  ],
);

const StarTheme kHarvest = StarTheme(
  id: 'harvest',
  name: 'Harvest',
  blurb: 'Pumpkin patch, red barn, golden afternoon.',
  dark: false,
  backdrop: BackdropKind.plate,
  plate: 'assets/plates/harvest.jpg',
  trim: Trim.stitch,
  vis: VisStyle.pumpkins,
  motes: MoteStyle.leaves,
  bg: Color(0xFFF4E7D2),
  bg2: Color(0xFFFBF3E6),
  surface: Color(0xFFE8C9A0),
  surfaceHi: Color(0xFFDCB07C),
  panel: Color(0xFFF0DDC2),
  text: Color(0xFF3A2414),
  subtext: Color(0xFF7A5A40),
  accent: Color(0xFFC85A14),
  accent2: Color(0xFFE07A1F),
  cool: Color(0xFF4C79A8),
  good: Color(0xFF5E7D2E),
  danger: Color(0xFFB23A2A),
  pebbles: [
    Color(0xFFD9772A), Color(0xFFB0452E), Color(0xFFD1A23C), Color(0xFF7E8F3A),
    Color(0xFF9A5A2E), Color(0xFF5A7A9A), Color(0xFFC0602A), Color(0xFF8A6A3A),
  ],
);

// The next three sit on the painted moonlit set (moon and hills untouched);
// what makes them theirs is the clay palette, the visualizer and the motes.

const StarTheme kMusicBox = StarTheme(
  id: 'musicbox',
  name: 'Music Box',
  blurb: 'Velvet-lined music box: a pinned brass drum plucks the comb.',
  dark: true,
  vis: VisStyle.musicBox,
  trim: Trim.brass,
  motes: MoteStyle.notes,
  bg: Color(0xFF0B1216),
  bg2: Color(0xFF142228),
  surface: Color(0xFF243E44),
  surfaceHi: Color(0xFF325258),
  panel: Color(0xFF182B31),
  text: Color(0xFFF1E6CF),
  subtext: Color(0xFFA3AFA8),
  accent: Color(0xFFE8BE62),
  accent2: Color(0xFFD7744E),
  cool: Color(0xFF86C4BC),
  good: Color(0xFF5D8A64),
  danger: Color(0xFFC0485A),
  pebbles: [
    Color(0xFF7A5A2E), Color(0xFF3E6A6A), Color(0xFF8A4A44), Color(0xFF5A6E4A),
    Color(0xFF9A7A3E), Color(0xFF465E7A), Color(0xFF7A4E62), Color(0xFF4E7A72),
  ],
);

const StarTheme kReef = StarTheme(
  id: 'reef',
  name: 'Lantern Reef',
  blurb: 'Glowing clay jellyfish drifting over a coral shelf.',
  dark: true,
  vis: VisStyle.jellyfish,
  trim: Trim.wet,
  motes: MoteStyle.bubbles,
  bg: Color(0xFF06121C),
  bg2: Color(0xFF0B2130),
  surface: Color(0xFF173A4C),
  surfaceHi: Color(0xFF214C62),
  panel: Color(0xFF0F2A3A),
  text: Color(0xFFE2F3F1),
  subtext: Color(0xFF8FB2BA),
  accent: Color(0xFF63E0D4),
  accent2: Color(0xFFDB5468),
  cool: Color(0xFF86B8FF),
  good: Color(0xFF4F9A7A),
  danger: Color(0xFFFF7A5C),
  pebbles: [
    Color(0xFF2E7A82), Color(0xFF8A4A72), Color(0xFFB0604A), Color(0xFF3E5E9A),
    Color(0xFF6A4E9A), Color(0xFF2E8A6A), Color(0xFFA0506A), Color(0xFF4A7AA0),
  ],
);

const StarTheme kHollow = StarTheme(
  id: 'hollow',
  name: 'Mushroom Hollow',
  blurb: 'Glow-mushrooms on a mossy log, puffing spores to the beat.',
  dark: true,
  vis: VisStyle.mushrooms,
  trim: Trim.moss,
  motes: MoteStyle.spores,
  bg: Color(0xFF0D120E),
  bg2: Color(0xFF172119),
  surface: Color(0xFF2C3A2C),
  surfaceHi: Color(0xFF3B4D38),
  panel: Color(0xFF1D291E),
  text: Color(0xFFEEE8D4),
  subtext: Color(0xFFA2AB92),
  accent: Color(0xFFB4EC72),
  accent2: Color(0xFFA35CC9),
  cool: Color(0xFF8CBCD8),
  good: Color(0xFF6A9A4A),
  danger: Color(0xFFD0506A),
  pebbles: [
    Color(0xFF5E7A3A), Color(0xFF7A4E8A), Color(0xFF8A6A3A), Color(0xFF3E6A5A),
    Color(0xFF9A5A6A), Color(0xFF4E6A8A), Color(0xFF6A7A4A), Color(0xFF8A4E4E),
  ],
);

/// Early-2000s media player: a full-screen light show behind glossy glass
/// panels and chrome buttons. Not clay on purpose (Jacob asked for it).
const StarTheme kLightShow = StarTheme(
  id: 'lightshow',
  name: 'Light Show',
  blurb: 'Old-school media player: glossy glass over a kaleidoscope light show.',
  dark: true,
  backdrop: BackdropKind.lightShow,
  skin: Skin.glass,
  motes: MoteStyle.none,
  bg: Color(0xFF05070F),
  bg2: Color(0xFF0A1122),
  surface: Color(0xFF142448),
  surfaceHi: Color(0xFF1D3870),
  panel: Color(0xFF0C1732),
  text: Color(0xFFEAF4FF),
  subtext: Color(0xFFA3B8DA),
  accent: Color(0xFF52D9FF),
  accent2: Color(0xFF2A6EF0),
  cool: Color(0xFF8FC8FF),
  good: Color(0xFF3FBF66),
  danger: Color(0xFFFF5470),
  pebbles: [
    Color(0xFF2A6EF0), Color(0xFF7A3FE0), Color(0xFF1FA6C8), Color(0xFFC03FB0),
    Color(0xFF3FBF8A), Color(0xFF4A58D8), Color(0xFFE0603F), Color(0xFF2F8FE0),
  ],
);

/// All themes. The first one is the default.
const List<StarTheme> kThemes = [kMoonlit, kGothic, kWestern, kSnow, kHarvest, kMusicBox, kReef, kHollow, kLightShow, ...kSceneThemes];

/// The newer full-screen scene themes (lib/scenes/).
const List<StarTheme> kSceneThemes = [kHaze, kWarp, kNeonRain, kLava, kAurora, kChrome, ...kHolidayThemes];

/// Christmas and Hanukkah. They follow the finger and the mouse as well as
/// the music (Scene.interactive).
const List<StarTheme> kHolidayThemes = [kFrostPane, kEvergreen, kMenorah, kSnowGlobe, kSleigh];

/// The current theme's colors. Static getters so any widget can use them;
/// the app rebuilds from the root when the theme changes.
class Clay {
  static StarTheme current = kMoonlit;

  static Color get night => current.bg;
  static Color get dusk => current.bg2;
  static Color get bruise => current.surface;
  static Color get plum => current.surfaceHi;
  static Color get panel => current.panel;
  static Color get ghost => current.cool;
  static Color get moss => current.good;
  static Color get bone => current.text;
  static Color get ash => current.subtext;
  static Color get candle => current.accent;
  static Color get pumpkin => current.accent2;
  static Color get rose => current.danger;
  static Color get onAccent => current.onAccent;
  static List<Color> get pebbles => current.pebbles;

  /// Title and storybook fonts. The glass skin uses the plain sans.
  static String? get display => current.glass ? null : 'MysteryQuest';
  static String? get storybook => current.glass ? null : 'IMFell';

  static bool get _desktop => const {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux}.contains(defaultTargetPlatform);

  static ThemeData theme() {
    final t = current;
    // Liquid glass: smoked see-through overlays, lighter shadows, thin
    // tracks. Every other skin keeps exactly its own values.
    final lq = t.liquid;
    final overlay = lq ? Color.lerp(t.bg2, t.surface, 0.3)! : t.bg2;
    final brightness = t.dark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: t.surfaceHi,
      brightness: brightness,
      primary: t.accent,
      secondary: t.cool,
      surface: t.bg2,
    ).copyWith(
      onPrimary: t.onAccent,
      tertiary: t.accent2,
      error: t.danger,
      onSurface: t.text,
      onSurfaceVariant: t.subtext,
      surfaceTint: Colors.transparent,
      // M3 builds menus, sheets and dialogs from these; keep them in the
      // theme's own clay instead of seed-generated greys.
      surfaceContainerLowest: t.bg,
      surfaceContainerLow: t.bg2,
      surfaceContainer: t.panel,
      surfaceContainerHigh: t.surface,
      surfaceContainerHighest: t.surfaceHi,
      outline: t.subtext.withValues(alpha: 0.5),
      outlineVariant: t.text.withValues(alpha: 0.1),
    );
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: t.bg,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: t.text.withValues(alpha: 0.05),
      // Pages are set down on the stage, shot at film speed. iPhone keeps
      // its native slide so swipe-back still works.
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: ClayPageTransitionsBuilder(),
        TargetPlatform.linux: ClayPageTransitionsBuilder(),
        TargetPlatform.android: ClayPageTransitionsBuilder(),
      }),
    );
    final text = base.textTheme.apply(bodyColor: t.text, displayColor: t.text);
    // Lifted pieces cast a soft shadow onto the set.
    const lift = Colors.black;
    // Hover/press on bare icons and text buttons: a lump of clay
    // appears under them instead of a perfect Material circle.
    final press = WidgetStateProperty.resolveWith<Color?>((s) {
      if (s.contains(WidgetState.pressed)) return t.text.withValues(alpha: 0.14);
      if (s.contains(WidgetState.hovered)) return t.text.withValues(alpha: 0.08);
      if (s.contains(WidgetState.focused)) return t.accent.withValues(alpha: 0.14);
      return null;
    });
    return base.copyWith(
      textTheme: text.copyWith(
        displayLarge: text.displayLarge?.copyWith(fontFamily: display),
        displayMedium: text.displayMedium?.copyWith(fontFamily: display),
        displaySmall: text.displaySmall?.copyWith(fontFamily: display),
        headlineLarge: text.headlineLarge?.copyWith(fontFamily: display),
        headlineMedium: text.headlineMedium?.copyWith(fontFamily: display),
        headlineSmall: text.headlineSmall?.copyWith(fontFamily: display),
      ),
      iconTheme: IconThemeData(color: t.text),
      listTileTheme: ListTileThemeData(
        iconColor: t.text,
        textColor: t.text,
        selectedColor: t.accent,
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(16)), seed: 31, wobble: 0.6, rim: false),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(ClayBorder.round(seed: 41, wobble: 1.4, rim: false)),
          overlayColor: press,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(t.accent),
          overlayColor: press,
          textStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
          shape: const WidgetStatePropertyAll(ClayBorder(radius: BorderRadius.all(Radius.circular(999)), seed: 43, wobble: 0.9, rim: false)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStatePropertyAll(t.accent2),
          foregroundColor: WidgetStatePropertyAll(t.onAccent),
          overlayColor: press,
          elevation: WidgetStatePropertyAll(lq ? 0 : 3),
          shadowColor: const WidgetStatePropertyAll(lift),
          textStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w700)),
          shape: const WidgetStatePropertyAll(ClayBorder(radius: BorderRadius.all(Radius.circular(999)), seed: 45)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStatePropertyAll(t.surfaceHi),
          foregroundColor: WidgetStatePropertyAll(t.text),
          overlayColor: press,
          shadowColor: const WidgetStatePropertyAll(lift),
          textStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w700)),
          shape: const WidgetStatePropertyAll(ClayBorder(radius: BorderRadius.all(Radius.circular(999)), seed: 47)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(t.text),
          overlayColor: press,
          side: WidgetStatePropertyAll(BorderSide(color: t.subtext.withValues(alpha: 0.5), width: 1.4)),
          shape: const WidgetStatePropertyAll(ClayBorder(radius: BorderRadius.all(Radius.circular(999)), seed: 49, rim: false)),
        ),
      ),
      switchTheme: lq
          // A bright knob on a glowing accent track; off is a smoked well
          // with a hairline edge.
          ? SwitchThemeData(
              thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : t.subtext),
              trackColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.selected) ? Color.lerp(t.accent2, t.accent, 0.35)! : Colors.white.withValues(alpha: 0.06),
              ),
              trackOutlineColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.selected) ? Colors.transparent : Colors.white.withValues(alpha: 0.16),
              ),
              trackOutlineWidth: const WidgetStatePropertyAll(1),
              overlayColor: press,
            )
          : SwitchThemeData(
              thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.accent : t.subtext),
              trackColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.selected) ? t.accent2.withValues(alpha: 0.55) : Colors.black.withValues(alpha: t.dark ? 0.35 : 0.12),
              ),
              trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
              overlayColor: press,
            ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.accent : Colors.transparent),
        checkColor: WidgetStatePropertyAll(t.onAccent),
        side: BorderSide(color: t.subtext, width: 1.6),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6))),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.accent : t.subtext)),
      sliderTheme: SliderThemeData(
        trackHeight: lq ? 3 : 7,
        activeTrackColor: t.accent,
        inactiveTrackColor: lq ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: t.dark ? 0.4 : 0.14),
        thumbColor: t.accent,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: const ClayThumbShape(),
        valueIndicatorColor: t.surfaceHi,
        valueIndicatorTextStyle: TextStyle(color: t.text, fontWeight: FontWeight.w600),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.accent,
        linearTrackColor: lq ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: t.dark ? 0.3 : 0.12),
        circularTrackColor: lq ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: t.dark ? 0.25 : 0.1),
        linearMinHeight: lq ? 3 : 5,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: t.surfaceHi,
        contentTextStyle: TextStyle(color: t.text, fontWeight: FontWeight.w600),
        actionTextColor: t.accent,
        behavior: SnackBarBehavior.floating,
        width: 420,
        elevation: lq ? 4 : 8,
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(20)), seed: 61),
      ),
      inputDecorationTheme: lq
          // Frosted field with a hairline edge that lights up when focused.
          ? InputDecorationTheme(
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              hintStyle: TextStyle(color: t.subtext),
              prefixIconColor: t.subtext,
              suffixIconColor: t.subtext,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
              ),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.accent.withValues(alpha: 0.75), width: 1.2)),
            )
          : InputDecorationTheme(
        filled: true,
        // A well pressed into the clay: darker than the slab around it.
        fillColor: Color.lerp(t.bg2, Colors.black, t.dark ? 0.18 : 0.04)!.withValues(alpha: 0.9),
        hintStyle: TextStyle(color: t.subtext),
        prefixIconColor: t.subtext,
        suffixIconColor: t.subtext,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: Colors.black.withValues(alpha: t.dark ? 0.35 : 0.08), width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: t.accent.withValues(alpha: 0.8), width: 1.6)),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: t.accent,
        selectionColor: t.accent.withValues(alpha: 0.3),
        selectionHandleColor: t.accent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: overlay,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: t.subtext.withValues(alpha: lq ? 0.45 : 0.6),
        elevation: lq ? 6 : 12,
        shadowColor: lift,
        shape: const ClayBorder(radius: BorderRadius.vertical(top: Radius.circular(28)), seed: 63, wobble: 0.8),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: overlay,
        surfaceTintColor: Colors.transparent,
        elevation: lq ? 0 : 14,
        shadowColor: lift,
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(26)), seed: 65),
        titleTextStyle: title(24),
        contentTextStyle: TextStyle(color: t.text, fontSize: 15, height: 1.35),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: overlay,
        surfaceTintColor: Colors.transparent,
        elevation: lq ? 5 : 10,
        shadowColor: lift,
        textStyle: TextStyle(color: t.text),
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(16)), seed: 67, wobble: 0.8),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(overlay),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: const WidgetStatePropertyAll(ClayBorder(radius: BorderRadius.all(Radius.circular(16)), seed: 69, wobble: 0.8)),
        ),
      ),
      cardTheme: CardThemeData(
        color: t.surface,
        surfaceTintColor: Colors.transparent,
        elevation: lq ? 2 : 4,
        shadowColor: lift,
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(20)), seed: 71),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.surface,
        selectedColor: t.accent2,
        labelStyle: TextStyle(color: t.text, fontWeight: FontWeight.w600),
        side: BorderSide.none,
        shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(999)), seed: 73, wobble: 0.9),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        textStyle: TextStyle(color: t.text, fontSize: 12.5, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: ShapeDecoration(
          color: t.surfaceHi,
          shape: const ClayBorder(radius: BorderRadius.all(Radius.circular(12)), seed: 75, wobble: 0.8),
          shadows: [lq ? const BoxShadow(color: Color(0x4D000000), blurRadius: 10, offset: Offset(0, 4)) : const BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 3))],
        ),
      ),
      dividerTheme: lq
          ? DividerThemeData(color: t.text.withValues(alpha: 0.08), thickness: 1, space: 20)
          : DividerThemeData(color: t.text.withValues(alpha: 0.08), thickness: 1.2, space: 20),
      // On PC every list gets a scrollbar you can grab: always shown,
      // drag the thumb, or click the track to jump a page. It widens
      // under the mouse so it's easy to hit.
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: WidgetStatePropertyAll(_desktop),
        trackVisibility: WidgetStateProperty.resolveWith((s) => _desktop && (s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged))),
        interactive: true,
        thumbColor: WidgetStateProperty.resolveWith((s) => t.subtext.withValues(
            alpha: s.contains(WidgetState.dragged) ? 0.75 : (s.contains(WidgetState.hovered) ? 0.6 : 0.4))),
        trackColor: WidgetStatePropertyAll(t.text.withValues(alpha: 0.06)),
        trackBorderColor: const WidgetStatePropertyAll(Color(0x00000000)),
        radius: const Radius.circular(8),
        thickness: WidgetStateProperty.resolveWith(
            (s) => _desktop && (s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged)) ? 12 : (_desktop ? 9 : 7)),
        minThumbLength: 40,
      ),
    );
  }

  static TextStyle title(double size, {Color? color}) => current.liquid
      // Clean modern sans: heavier and tighter as it grows, with a soft
      // dark halo so it reads over a bright scene.
      ? TextStyle(
          fontSize: size * 0.84,
          fontWeight: size >= 22 ? FontWeight.w700 : FontWeight.w600,
          letterSpacing: size >= 22 ? -0.02 * size * 0.84 : 0,
          color: color ?? bone,
          height: 1.15,
          shadows: const [Shadow(color: Color(0x73000000), blurRadius: 12)],
        )
      : current.glass
      // Chrome lettering with a soft blue glow.
      ? TextStyle(
          fontSize: size * 0.86,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: color ?? bone,
          height: 1.15,
          shadows: [Shadow(color: candle.withValues(alpha: 0.55), blurRadius: 10)],
        )
      : TextStyle(fontFamily: display, fontSize: size, color: color ?? bone, height: 1.1);

  static TextStyle book(double size, {Color? color}) => current.liquid
      ? TextStyle(fontSize: size * 0.9, color: color ?? ash, height: 1.38, letterSpacing: 0.1)
      : current.glass
      ? TextStyle(fontSize: size * 0.92, color: color ?? ash, height: 1.3)
      : TextStyle(fontFamily: storybook, fontSize: size, color: color ?? ash);
}
