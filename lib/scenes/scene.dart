import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/beat.dart';
import '../services/pulse.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart' show StopMotion;
import 'quality.dart';
import 'touch.dart';

export 'touch.dart' show SceneTouch, SceneTap;

/// One moment of the music, handed to a [Scene] every frame.
///
/// Everything is 0…1 unless said otherwise, and measured against the song's
/// own levels (see [Pulse]), so the volume, EQ and bass boost don't change
/// how hard a scene reacts.
class SceneFrame {
  SceneFrame();

  /// Seconds since the scene started. Runs slower while nothing plays.
  double time = 0;

  /// Seconds since the last frame (0…0.05).
  double dt = 0;

  /// Like [time], but runs faster the harder the music drives (1x silent,
  /// up to ~3x on a heavy drop). Use it for motion that should speed up
  /// with the music without ever jumping backwards.
  double flow = 0;

  /// Hits: 1 on the hit, fading in ~0.2 s (hat ~0.1 s).
  double kick = 0, snare = 0, hat = 0;

  /// 808 / sub bass ringing (stays up through a long 808).
  double sub = 0;

  /// Beat.drive: how hard the bass hits right now against the song.
  double drive = 0;

  /// Whole mix fullness, and how big this part of the song is (drops,
  /// hooks) compared with the rest of it (slow, over seconds).
  double energy = 0, lift = 0;

  /// 0…1 between kicks, from the tempo Pulse found.
  double phase = 0;

  /// 8 smooth levels, deep bass … air.
  final List<double> bands = List<double>.filled(Pulse.bandCount, 0);

  /// Eases to 1 while music plays and to 0 when it stops.
  double play = 0;

  /// Count of hits so far: compare with last frame's to spot a new one.
  int kicks = 0, snares = 0, hats = 0;

  /// The finger or mouse. Only moves in scenes that are [Scene.interactive].
  final SceneTouch touch = SceneTouch();

  /// A frame mid-song, for previews and tests.
  factory SceneFrame.preview({double time = 7.3}) {
    final f = SceneFrame()
      ..time = time
      ..flow = time * 1.6
      ..dt = 1 / 60
      ..kick = 0.75
      ..snare = 0.2
      ..hat = 0.4
      ..sub = 0.7
      ..drive = 0.65
      ..energy = 0.6
      ..lift = 0.7
      ..phase = 0.15
      ..play = 1;
    const shape = [0.9, 0.75, 0.55, 0.5, 0.45, 0.4, 0.35, 0.3];
    for (var i = 0; i < f.bands.length; i++) {
      f.bands[i] = shape[i];
    }
    return f;
  }

  /// Fills this frame from [Pulse] and [Beat], [dt] seconds on.
  void readMusic(double dt, Pulse p, double beatDrive) {
    this.dt = dt;
    final on = p.playing;
    play += ((on ? 1.0 : 0.0) - play) * math.min(1.0, (on ? 3.0 : 1.2) * dt);
    final speed = 0.35 + 0.65 * play;
    time += dt * speed;
    drive = beatDrive.clamp(0.0, 1.0);
    flow += dt * speed * (1 + 2.0 * drive * play);
    kick = p.kick;
    snare = p.snare;
    hat = p.hat;
    sub = p.sub;
    energy = p.energy;
    lift = p.lift;
    phase = p.phase;
    for (var i = 0; i < bands.length; i++) {
      bands[i] = p.bands[i];
    }
    kicks = p.kicks;
    snares = p.snares;
    hats = p.hats;
  }
}

/// A full-screen theme background: an optional fragment shader (drawn at
/// a reduced size and scaled up) with crisp canvas painting on top, plus
/// the small visualizer strip for Now Playing / the PC panel.
///
/// Each scene lives in `lib/scenes/<id>/` with its shader at
/// `shaders/<id>.frag`. The shader gets these uniforms first, in order:
///
/// ```glsl
/// uniform vec2 uSize;     // render size in pixels
/// uniform float uTime;    // SceneFrame.time
/// uniform vec4 uHits;     // kick, snare, hat, sub
/// uniform vec4 uLevels;   // drive, energy, lift, phase
/// uniform vec4 uBandsLo;  // bands 0..3 (deep bass first)
/// uniform vec4 uBandsHi;  // bands 4..7
/// uniform vec4 uMisc;     // play, flow, aspect (w/h), 0
/// ```
///
/// then whatever [uniforms] adds, starting at float index [kSceneUniforms].
abstract class Scene {
  /// The theme id this scene belongs to.
  String get id;

  /// Asset path of the fragment shader, or null to paint only on canvas.
  String? get shader => 'shaders/$id.frag';

  /// The longest side of the shader's render target, in pixels. Smoke and
  /// glow look the same at a lower size and cost far less.
  int get maxPixels => 900;

  /// How dark the reading scrim over the scene is (top, middle, bottom).
  List<double> get scrim => const [0.25, 0.4, 0.62];

  /// Follows the finger and mouse ([SceneFrame.touch]). Such a scene is laid
  /// out once, for its biggest place on screen, and smaller places show it
  /// cropped, so [step], [paintBack] and [paintFront] always get one size.
  bool get interactive => false;

  /// Extra uniforms after the standard ones, from float index [i].
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, Size size) {}

  /// Called once per frame before painting: move particles etc.
  void step(SceneFrame f, Size size) {}

  /// Interactive scenes: does one small piece of the work that is only needed
  /// once (or once per size), called once a frame before drawing. [target] is
  /// the shader's size in pixels at full quality; a slow machine may draw it
  /// smaller, so pictures should be made for this and not for the size
  /// [uniforms] gets. False while something is still missing or fading in:
  /// until then the scene draws a simpler version of itself. Heavy work goes
  /// to an isolate. With [scenesAtOnce] everything is done in one call.
  bool prepare(Size size, Size target) => true;

  /// Nobody shows the scene any more (called some seconds later): drop the
  /// big pictures. [prepare] makes them again when it comes back. The rest of
  /// the state stays, so it carries on where it was.
  void release() {}

  /// Painted under the shader frame (or alone when there is no shader or
  /// it failed to load). Default: the theme's bg gradient.
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [theme.bg2, theme.bg]),
    );
  }

  /// Crisp painting over the shader frame, at full resolution.
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {}

  /// The small visualizer strip (Now Playing, the PC panel). [size] is
  /// usually ~360x110 on a phone and up to ~900x110 on PC, and as small
  /// as 110x52.
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme);
}

/// Scenes make their pictures on the spot instead of bit by bit and in
/// isolates. For tests, which draw a scene right after making it.
bool scenesAtOnce = Platform.environment.containsKey('FLUTTER_TEST');

/// Eases from 0 to 1 by the wall clock once [begin] was called, for pictures
/// that arrive late: they fade in instead of popping up.
class SoftStart {
  SoftStart([this.seconds = 0.7]);

  final double seconds;
  final Stopwatch _clock = Stopwatch();

  void begin() => _clock
    ..reset()
    ..start();

  void reset() => _clock
    ..stop()
    ..reset();

  bool get done => value >= 1;

  double get value {
    if (scenesAtOnce) return 1;
    if (!_clock.isRunning) return 0;
    final t = _clock.elapsedMicroseconds / 1e6 / seconds;
    return t >= 1 ? 1 : t * t * (3 - 2 * t);
  }
}

/// Number of standard float uniforms every scene shader starts with.
const int kSceneUniforms = 23;

/// Sets the standard uniforms (see [Scene]).
void setSceneUniforms(ui.FragmentShader s, Size size, SceneFrame f) {
  var i = 0;
  void put(double v) => s.setFloat(i++, v.isFinite ? v : 0);
  put(size.width);
  put(size.height);
  put(f.time);
  put(f.kick);
  put(f.snare);
  put(f.hat);
  put(f.sub);
  put(f.drive);
  put(f.energy);
  put(f.lift);
  put(f.phase);
  for (var b = 0; b < 8; b++) {
    put(b < f.bands.length ? f.bands[b] : 0);
  }
  put(f.play);
  put(f.flow);
  put(size.height > 0 ? size.width / size.height : 1);
  put(0);
  assert(i == kSceneUniforms);
}

/// Loads (once) and caches shader programs. A failed load is remembered
/// as null, and the scene paints without it.
class SceneShaders {
  static final Map<String, ui.FragmentProgram?> _ready = {};
  static final Map<String, Future<ui.FragmentProgram?>> _loading = {};

  static ui.FragmentProgram? ready(String asset) => _ready[asset];

  /// Tried, and it can't be had.
  static bool failed(String asset) => _ready.containsKey(asset) && _ready[asset] == null;

  static Future<ui.FragmentProgram?> load(String asset) {
    if (_ready.containsKey(asset)) return Future.value(_ready[asset]);
    return _loading[asset] ??= ui.FragmentProgram.fromAsset(asset).then<ui.FragmentProgram?>((p) => p, onError: (Object e) {
      debugPrint('Scene shader $asset failed to load: $e');
      return null;
    }).then((p) {
      _ready[asset] = p;
      _loading.remove(asset);
      return p;
    });
  }
}

/// Draws one frame of [scene] (back, shader, front) straight onto
/// [canvas] at full size. Used for previews and tests; the live
/// background renders the shader at a reduced size instead.
void paintSceneStill(Canvas canvas, Size size, Scene scene, SceneFrame f, StarTheme theme, {ui.FragmentProgram? program}) {
  scene.paintBack(canvas, size, f, theme);
  if (program != null) {
    final sh = program.fragmentShader();
    setSceneUniforms(sh, size, f);
    scene.uniforms(sh, kSceneUniforms, f, size);
    canvas.drawRect(Offset.zero & size, Paint()..shader = sh);
    sh.dispose();
  }
  scene.paintFront(canvas, size, f, theme);
}

/// Runs a scene for every screen that shows it: one shared clock, one
/// shader frame. Animates while it has clients, the window is on screen
/// and motion is allowed; rests on its last frame after a while of
/// silence, and wakes when music starts again.
class SceneEngine {
  SceneEngine(this.scene) {
    _ticker = Ticker(_tick, debugLabel: 'scene ${scene.id}');
    StopMotion.instance.onScreen.addListener(_update);
    if (scene.shader != null) {
      SceneShaders.load(scene.shader!).then((p) {
        _program = p;
        _loaded = true;
        _update();
        _render();
        repaint.value++;
      });
    } else {
      _loaded = true;
    }
  }

  static final Map<String, SceneEngine> _engines = {};

  /// The shared engine for [scene]'s id (made on first use).
  static SceneEngine of(Scene Function() make, String id) => _engines[id] ??= SceneEngine(make());

  final Scene scene;
  final frame = SceneFrame();

  /// Bumped after every new frame.
  final repaint = ValueNotifier<int>(0);

  /// The shader's latest render (reduced size), or null.
  ui.Image? image;

  ui.FragmentProgram? _program;
  bool _loaded = false;
  late final Ticker _ticker;
  Timer? _wake;
  Duration _last = Duration.zero;
  Size _size = Size.zero;
  double _dpr = 1;
  int _clients = 0;
  double _idle = 0; // seconds without music
  double _sinceRender = 0;

  // Interactive scenes only: how sharp the shader is, from real frame times.
  final quality = SceneQuality();
  final Set<int> _shaderFrames = {}; // numbers of the frames that drew it
  int _lastShaderVsync = 0;
  bool _timing = false;
  double _sinceShader = 0;

  /// Tests have no graphics card, so their frame times mean nothing.
  @visibleForTesting
  static bool watchTimings = !Platform.environment.containsKey('FLUTTER_TEST');

  bool _busy = false; // pictures still being made
  bool _atRest = false;
  Timer? _letGo;

  /// How long a scene nobody shows keeps its pictures.
  static const Duration keepFor = Duration(seconds: 12);

  bool get loaded => _loaded;
  ui.FragmentProgram? get program => _program;
  Size get size => _size;

  bool get _wanted => _clients > 0 && StopMotion.instance.onScreen.value && StopMotion.instance.enabled;

  void addClient() {
    _clients++;
    _letGo?.cancel();
    _letGo = null;
    if (scene.interactive && image == null && _loaded) _render(); // back after release()
    _update();
  }

  void removeClient() {
    _clients = math.max(0, _clients - 1);
    _update();
    if (_clients == 0 && scene.interactive) {
      _letGo ??= Timer(keepFor, () {
        _letGo = null;
        if (_clients > 0) return;
        scene.release();
        image?.dispose();
        image = null;
        _whole?.dispose();
        _whole = null;
      });
    }
  }

  // ---- finger and mouse (interactive scenes only) -------------------------
  // Every place the scene shows, with its size.
  final Map<Object, (RenderBox? Function(), Size)> _places = {};
  bool _listening = false;

  /// One backdrop's place: the scene takes the biggest one's size.
  void place(Object client, RenderBox? Function() box, Size size, double dpr) {
    if (!scene.interactive) return layout(size, dpr);
    if (_places[client]?.$2 == size && _dpr == dpr) return;
    _places[client] = (box, size);
    layout(_biggest(), dpr);
  }

  void unplace(Object client) {
    if (_places.remove(client) == null || _places.isEmpty) return;
    layout(_biggest(), _dpr);
  }

  Size _biggest() => _places.values.map((p) => p.$2).reduce((a, b) => b.width * b.height > a.width * a.height ? b : a);

  void _listen(bool on) {
    if (on == _listening || !scene.interactive) return;
    _listening = on;
    final router = GestureBinding.instance.pointerRouter;
    if (on) {
      router.addGlobalRoute(_onPointer);
    } else {
      router.removeGlobalRoute(_onPointer);
      frame.touch.leave();
    }
  }

  void _onPointer(PointerEvent e) {
    final t = frame.touch;
    if (e is PointerRemovedEvent || e is PointerExitEvent) return t.leave();
    if (e is! PointerHoverEvent && e is! PointerMoveEvent && e is! PointerDownEvent && e is! PointerUpEvent && e is! PointerCancelEvent) return;
    final p = _toScene(e.position);
    if (p == null) return t.leave();
    if (e is PointerDownEvent) {
      t.press(p, free: !pressesApp(e.position, e.viewId));
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      t.release(mouse: e.kind == PointerDeviceKind.mouse, cancelled: e is PointerCancelEvent);
    } else {
      t.move(p);
    }
    // A touch wakes a resting scene.
    _idle = 0;
    if (!_ticker.isActive) _update();
  }

  /// [global] in the scene's own pixels, through the smallest place under it
  /// (a page inside the window sits on top of the window's own backdrop).
  Offset? _toScene(Offset global) {
    Offset? best;
    var area = double.infinity;
    for (final (box, size) in _places.values) {
      final b = box();
      if (b == null || !b.attached || !b.hasSize || size.isEmpty) continue;
      final p = b.globalToLocal(global);
      if (!(Offset.zero & size).contains(p) || size.width * size.height >= area) continue;
      area = size.width * size.height;
      final (s, o) = coverFit(_size, size);
      best = (p - o) / s;
    }
    return best;
  }

  void layout(Size size, double dpr) {
    if (size == _size && dpr == _dpr) return;
    _size = size;
    _dpr = dpr;
    quality.settle();
    // A new size needs a new frame even when resting.
    scheduleMicrotask(() {
      _render();
      repaint.value++;
      _workAtRest();
    });
    _update();
  }

  /// With animations off (or while the scene rests) no ticks come: makes the
  /// scene's pictures all the same, one piece a frame.
  void _workAtRest() {
    if (!scene.interactive || _atRest || _ticker.isActive || _clients == 0 || _size.isEmpty || !StopMotion.instance.onScreen.value) return;
    _atRest = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _atRest = false;
      if (_ticker.isActive || _clients == 0) return;
      frame.dt = 0;
      scene.step(frame, _size);
      _busy = !scene.prepare(_size, _target(1));
      _render();
      repaint.value++;
      if (_busy) _workAtRest();
    });
  }

  void _update() {
    if (!_wanted || _size.isEmpty) {
      _stop();
      _listen(false);
      _workAtRest();
      return;
    }
    _listen(true);
    if (!_ticker.isActive) {
      _wake?.cancel();
      _wake = null;
      _idle = 0;
      _last = Duration.zero;
      _ticker.start();
      _watch(true);
    }
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
    _watch(false);
    _wake?.cancel();
    _wake = null;
  }

  // ---- frame times (interactive scenes only) --------------------------------
  void _watch(bool on) {
    if (on == _timing || !scene.interactive || !watchTimings) return;
    _timing = on;
    if (on) {
      quality.settle();
      _shaderFrames.clear();
      _lastShaderVsync = 0;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    } else {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_busy) quality.settle();
    for (final t in timings) {
      if (!_shaderFrames.remove(t.frameNumber)) continue;
      final at = t.timestampInMicroseconds(ui.FramePhase.vsyncStart), before = _lastShaderVsync;
      _lastShaderVsync = at;
      if (before == 0) continue;
      quality.add(
          raster: t.rasterDuration.inMicroseconds / 1e6, build: t.buildDuration.inMicroseconds / 1e6, gap: (at - before) / 1e6, pace: _pace(quality.halfRate ? 1 / 31 : 1 / 62));
    }
  }

  /// The time between two shader frames when nothing is late: whole frames
  /// of the display, at least [least] seconds.
  double _pace(double least) {
    final views = SchedulerBinding.instance.platformDispatcher.views;
    final hz = views.isEmpty ? 60.0 : views.first.display.refreshRate;
    final one = hz.isFinite && hz >= 24 ? 1 / hz : 1 / 60;
    return (least / one - 0.02).ceilToDouble() * one;
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    final p = Pulse.instance..tick();
    frame.readMusic(dt, p, Beat.instance.drive);
    frame.touch.advance(dt);
    scene.step(frame, _size);
    frame.touch.endFrame();
    if (scene.interactive) _busy = !scene.prepare(_size, _target(1));
    _idle = p.playing ? 0 : _idle + dt;
    // Quiet: a slow 15 fps drift, then rest after a while. Playing: at most
    // ~60 renders a second, so 120 Hz screens don't double the shader cost.
    _sinceRender += dt;
    _sinceShader += dt;
    final quiet = frame.play < 0.02 && frame.touch.still > 4 && !_busy;
    if (_sinceRender < (quiet ? 1 / 15 : 1 / 62)) return;
    _sinceRender = 0;
    // On a very slow machine the shader takes every other turn.
    if (!(scene.interactive && quality.halfRate) || image == null || _sinceShader >= 1 / 31) {
      _sinceShader = 0;
      _render();
      if (_timing) quiet ? _lastShaderVsync = 0 : _shaderFrames.add(SchedulerBinding.instance.platformDispatcher.frameData.frameNumber);
      if (_shaderFrames.length > 600) _shaderFrames.clear(); // no reports come
    }
    repaint.value++;
    if (_idle > 30 && frame.play < 0.01) {
      _ticker.stop();
      _watch(false);
      // Wake when music comes back.
      _wake ??= Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (Pulse.instance.playing) _update();
      });
    }
  }

  /// Draws again with whatever [frame] holds now (previews and tests).
  @visibleForTesting
  void renderNow() {
    _render();
    repaint.value++;
  }

  /// The shader's size in pixels, at [share] of full quality.
  Size _target(double share) {
    final longest = math.max(_size.width, _size.height) * _dpr;
    final scale = math.min(_dpr, scene.maxPixels / longest * _dpr) * share;
    return Size(math.max(1, (_size.width * scale).round()).toDouble(), math.max(1, (_size.height * scale).round()).toDouble());
  }

  /// Renders the shader into [image] at a reduced size.
  void _render() {
    final prog = _program;
    if (prog == null || _size.isEmpty) return;
    final target = _target(scene.interactive ? quality.scale : 1);
    final w = target.width.round(), h = target.height.round();
    final sh = prog.fragmentShader();
    setSceneUniforms(sh, target, frame);
    scene.uniforms(sh, kSceneUniforms, frame, target);
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(Offset.zero & target, Paint()..shader = sh);
    final pic = rec.endRecording();
    final next = pic.toImageSync(w, h);
    pic.dispose();
    sh.dispose();
    image?.dispose();
    image = next;
  }

  // ---- one drawing for every place ------------------------------------------
  ui.Picture? _whole;
  int _wholeAt = -1;
  Size _wholeSize = Size.zero;
  StarTheme? _wholeTheme;

  /// Back, shader and front at the scene's own [size]. An interactive scene
  /// looks the same in every place that shows it, so when there are several
  /// (a page over the window's own backdrop) it is painted once a frame and
  /// the drawing is used again.
  void paint(Canvas canvas, StarTheme theme) {
    if (_places.length < 2) {
      _whole?.dispose();
      _whole = null;
      return _paintAll(canvas, theme);
    }
    if (_whole == null || _wholeAt != repaint.value || _wholeSize != _size || _wholeTheme != theme) {
      final rec = ui.PictureRecorder();
      _paintAll(Canvas(rec), theme);
      _whole?.dispose();
      _whole = rec.endRecording();
      _wholeAt = repaint.value;
      _wholeSize = _size;
      _wholeTheme = theme;
    }
    canvas.drawPicture(_whole!);
  }

  void _paintAll(Canvas canvas, StarTheme theme) => _paintScene(canvas, _size, this, theme);
}

void _paintScene(Canvas canvas, Size size, SceneEngine engine, StarTheme theme) {
  final img = engine.image;
  engine.scene.paintBack(canvas, size, engine.frame, theme);
  if (img != null) {
    paintImage(canvas: canvas, rect: Offset.zero & size, image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
  }
  engine.scene.paintFront(canvas, size, engine.frame, theme);
}

/// Paints a [SceneEngine]'s current frame: back, shader image, front.
class _ScenePainter extends CustomPainter {
  _ScenePainter(this.engine, this.theme, this.scrim) : super(repaint: engine.repaint);

  final SceneEngine engine;
  final StarTheme theme;
  final bool scrim;

  @override
  void paint(Canvas canvas, Size box) {
    final scene = engine.scene;
    canvas.save();
    if (scene.interactive && !engine.size.isEmpty) {
      if (engine.size != box) {
        final (s, o) = coverFit(engine.size, box);
        canvas.clipRect(Offset.zero & box);
        canvas.translate(o.dx, o.dy);
        canvas.scale(s);
      }
      engine.paint(canvas, theme);
    } else {
      _paintScene(canvas, box, engine, theme);
    }
    canvas.restore();
    if (scrim) {
      final size = box;
      final a = scene.scrim;
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height),
              [theme.bg.withValues(alpha: a[0]), theme.bg.withValues(alpha: a[1]), theme.bg.withValues(alpha: a[2])], const [0, 0.5, 1]),
      );
    }
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.engine != engine || old.theme != theme || old.scrim != scrim;
}

/// Mixin for widgets that are a client of a shared [SceneEngine] while
/// they're shown (hidden routes stop asking for frames).
mixin _EngineClient<T extends StatefulWidget> on State<T> {
  SceneEngine get engine;
  bool _client = false;
  SceneEngine? _held;

  void _set(bool on) {
    if (on == _client && identical(_held, engine)) return;
    if (_client) _held?.removeClient();
    _client = on;
    _held = on ? engine : null;
    if (on) engine.addClient();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _set(TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _set(false);
    super.dispose();
  }
}

/// The scene behind every screen for [BackdropKind.scene] themes.
class SceneBackdrop extends StatefulWidget {
  const SceneBackdrop({super.key, required this.theme, required this.make, this.scrim = true});

  final StarTheme theme;
  final Scene Function() make;
  final bool scrim;

  @override
  State<SceneBackdrop> createState() => _SceneBackdropState();
}

class _SceneBackdropState extends State<SceneBackdrop> with _EngineClient {
  @override
  SceneEngine get engine => SceneEngine.of(widget.make, widget.theme.id);

  // Hidden pages and other themes give up their place.
  void _place(bool on, Size size, double dpr) {
    if (!engine.scene.interactive) {
      _placedIn?.unplace(this);
      _placedIn = null;
      engine.layout(size, dpr);
      return;
    }
    if (on) {
      if (!identical(_placedIn, engine)) _placedIn?.unplace(this);
      _placedIn = engine..place(this, () => mounted ? context.findRenderObject() as RenderBox? : null, size, dpr);
    } else {
      _placedIn?.unplace(this);
      _placedIn = null;
    }
  }

  SceneEngine? _placedIn;

  @override
  void didUpdateWidget(SceneBackdrop old) {
    super.didUpdateWidget(old);
    if (old.theme.id != widget.theme.id) _set(TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _placedIn?.unplace(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final e = engine;
    final shown = TickerMode.valuesOf(context).enabled;
    return IgnorePointer(
      child: LayoutBuilder(builder: (context, box) {
        _place(shown, box.biggest, dpr);
        return RepaintBoundary(child: CustomPaint(size: box.biggest, painter: _ScenePainter(e, widget.theme, widget.scrim)));
      }),
    );
  }
}

/// The scene's small visualizer strip, sharing the background's engine.
class SceneStrip extends StatefulWidget {
  const SceneStrip({super.key, required this.theme, required this.make});

  final StarTheme theme;
  final Scene Function() make;

  @override
  State<SceneStrip> createState() => _SceneStripState();
}

class _SceneStripState extends State<SceneStrip> with _EngineClient {
  @override
  SceneEngine get engine => SceneEngine.of(widget.make, widget.theme.id);

  @override
  Widget build(BuildContext context) {
    final e = engine;
    return RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _StripPainter(e, widget.theme)));
  }
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.engine, this.theme) : super(repaint: engine.repaint);

  final SceneEngine engine;
  final StarTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    engine.scene.paintStrip(canvas, size, engine.frame, theme);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StripPainter old) => old.engine != engine || old.theme != theme;
}

/// A still of the scene (Settings' theme cards).
class ScenePreview extends StatefulWidget {
  const ScenePreview({super.key, required this.theme, required this.make});

  final StarTheme theme;
  final Scene Function() make;

  @override
  State<ScenePreview> createState() => _ScenePreviewState();
}

class _ScenePreviewState extends State<ScenePreview> {
  late final Scene _scene = widget.make();
  ui.FragmentProgram? _program;

  @override
  void initState() {
    super.initState();
    final asset = _scene.shader;
    if (asset != null && !_scene.interactive) {
      _program = SceneShaders.ready(asset);
      if (_program == null) {
        SceneShaders.load(asset).then((p) {
          if (mounted && p != null) setState(() => _program = p);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_scene.interactive) return _CardPicture(theme: widget.theme, scene: _scene);
    return RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _StillPainter(_scene, widget.theme, _program)));
  }
}

/// The settings cards of interactive scenes. Those are heavy to set up, so
/// they are drawn one after another, a piece a frame, each into one small
/// picture that is kept; everything it took is given back.
abstract final class _Cards {
  static final Map<String, (Size, double, ui.Image)> _done = {};
  static final List<_CardPictureState> _waiting = [];
  static bool _working = false;

  static ui.Image? ready(String id, Size size, double dpr) => switch (_done[id]) {
        (final s, final d, final img) when s == size && d == dpr => img,
        _ => null,
      };

  static void ask(_CardPictureState card) {
    if (!_waiting.contains(card)) _waiting.add(card);
    if (!_working) unawaited(_work());
  }

  static Future<void> _work() async {
    _working = true;
    try {
      // The page itself comes first.
      await SchedulerBinding.instance.endOfFrame;
      while (_waiting.isNotEmpty) {
        final card = _waiting.removeAt(0);
        final size = card._size, dpr = card._dpr;
        if (!card.mounted || size.isEmpty) continue;
        final theme = card.widget.theme;
        if (ready(theme.id, size, dpr) == null) {
          final scene = card.widget.scene;
          try {
            final asset = scene.shader, program = asset == null ? null : await SceneShaders.load(asset);
            final f = SceneFrame.preview(), dt = f.dt, clock = Stopwatch()..start();
            // Time stands still until everything is made. Should a scene
            // never finish, the others still get their turn.
            f.dt = 0;
            scene.step(f, size);
            while (card.mounted && !scene.prepare(size, size * dpr) && clock.elapsed.inSeconds < 20) {
              await SchedulerBinding.instance.endOfFrame;
              scene.step(f, size);
            }
            f.dt = dt;
            scene.step(f, size);
            if (card.mounted) {
              final rec = ui.PictureRecorder();
              paintSceneStill(Canvas(rec)..scale(dpr), size, scene, f, theme, program: program);
              final pic = rec.endRecording();
              // Pictures still on screen are let go by the garbage collector.
              _done[theme.id] = (size, dpr, pic.toImageSync((size.width * dpr).ceil(), (size.height * dpr).ceil()));
              pic.dispose();
            }
          } catch (e) {
            debugPrint('Scene card ${theme.id} failed: $e');
          }
          scene.release();
          await SchedulerBinding.instance.endOfFrame;
        }
        if (card.mounted) card._show();
      }
    } finally {
      _working = false;
    }
  }
}

class _CardPicture extends StatefulWidget {
  const _CardPicture({required this.theme, required this.scene});

  final StarTheme theme;
  final Scene scene;

  @override
  State<_CardPicture> createState() => _CardPictureState();
}

class _CardPictureState extends State<_CardPicture> {
  Size _size = Size.zero;
  double _dpr = 1;
  bool _late = false;

  void _show() => setState(() => _late = true);

  @override
  void dispose() {
    _Cards._waiting.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      _size = box.biggest;
      if (_size.isEmpty || !_size.isFinite) return const SizedBox.shrink();
      final img = _Cards.ready(widget.theme.id, _size, _dpr);
      if (img == null) {
        _Cards.ask(this);
        return const SizedBox.expand();
      }
      final picture = SizedBox.expand(child: RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium));
      if (!_late || !StopMotion.instance.enabled) return picture;
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        builder: (context, v, child) => Opacity(opacity: v, child: child),
        child: picture,
      );
    });
  }
}

class _StillPainter extends CustomPainter {
  _StillPainter(this.scene, this.theme, this.program);

  final Scene scene;
  final StarTheme theme;
  final ui.FragmentProgram? program;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final f = SceneFrame.preview();
    scene.step(f, size);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    paintSceneStill(canvas, size, scene, f, theme, program: program);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StillPainter old) => old.program != program || old.theme != theme;
}
