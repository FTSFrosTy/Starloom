import 'dart:math' as math;
import 'dart:typed_data';

/// What a [SleighDust] speck is.
abstract final class Speck {
  static const int gold = 0, spark = 1, snow = 2, smoke = 3;
}

/// Stardust, sparks, puffs of snow and chimney smoke: one fixed pool.
class SleighDust {
  SleighDust(this.max)
      : x = Float32List(max),
        y = Float32List(max),
        vx = Float32List(max),
        vy = Float32List(max),
        age = Float32List(max),
        life = Float32List(max),
        size = Float32List(max),
        seed = Float32List(max),
        kind = Uint8List(max);

  final int max;
  final Float32List x, y, vx, vy, age, life, size, seed;
  final Uint8List kind;
  int count = 0;
  int _over = 0;

  void add(int k, double px, double py, double dx, double dy, double lives, double s, double sd) {
    var i = count;
    if (count < max) {
      count++;
    } else {
      i = _over = (_over + 1) % max; // full: the oldest slots give way
    }
    kind[i] = k;
    x[i] = px;
    y[i] = py;
    vx[i] = dx;
    vy[i] = dy;
    age[i] = 0;
    life[i] = math.max(0.05, lives);
    size[i] = s;
    seed[i] = sd;
  }

  /// [air]: how fast the air streams left (px/s); [ground]: how fast the town
  /// does; [fall]: gravity on gold. The pointer at ([mx], [my]) stirs what is
  /// within [reach].
  void step(double dt, {required double air, required double ground, required double fall, required double time, double mx = 0, double my = 0, double reach = 0, double stir = 0}) {
    for (var i = 0; i < count;) {
      age[i] += dt;
      if (age[i] >= life[i]) {
        final j = --count;
        if (i != j) {
          x[i] = x[j];
          y[i] = y[j];
          vx[i] = vx[j];
          vy[i] = vy[j];
          age[i] = age[j];
          life[i] = life[j];
          size[i] = size[j];
          seed[i] = seed[j];
          kind[i] = kind[j];
        }
        continue;
      }
      final k = kind[i];
      final s = seed[i];
      if (k <= Speck.spark) {
        final drag = math.exp(-dt * 1.5);
        vx[i] *= drag;
        vy[i] = vy[i] * drag + fall * dt;
        x[i] += (vx[i] - air + math.sin(time * 1.7 + s * 40) * fall * 0.35) * dt;
        y[i] += (vy[i] + math.cos(time * 1.3 + s * 60) * fall * 0.25) * dt;
      } else if (k == Speck.snow) {
        final drag = math.exp(-dt * 2.6);
        vx[i] *= drag;
        vy[i] = vy[i] * drag + fall * 2.2 * dt;
        x[i] += (vx[i] - ground) * dt;
        y[i] += vy[i] * dt;
      } else {
        vx[i] += (-air * 0.16 - vx[i]) * dt * 0.5;
        x[i] += (vx[i] - ground + math.sin(time * 0.8 + s * 30 + age[i]) * size[i] * 0.10) * dt;
        y[i] += vy[i] * dt;
        vy[i] *= math.exp(-dt * 0.22);
      }
      if (stir > 0) {
        final dx = x[i] - mx, dy = y[i] - my, d2 = dx * dx + dy * dy;
        if (d2 < reach * reach && d2 > 0.01) {
          final d = math.sqrt(d2), f = (1 - d / reach) * stir * reach * 3.2 * dt;
          x[i] += dx / d * f;
          y[i] += dy / d * f;
        }
      }
      i++;
    }
  }

  void scale(double sx, double sy) {
    for (var i = 0; i < count; i++) {
      x[i] *= sx;
      y[i] *= sy;
      size[i] *= sy;
    }
  }
}

/// A present on its way down to a roof.
class SleighGift {
  SleighGift(this.x, this.y, this.vx, this.vy, this.house, this.look, this.fall);
  double x, y, vx, vy;
  final int house, look;

  /// Seconds the fall takes, and has taken.
  final double fall;
  double t = 0, x0 = 0, y0 = 0;

  double get open => ((t - 0.28) / 0.35).clamp(0.0, 1.0);
}

/// A shooting star or a rocket's trail.
class SleighStreak {
  double x = 0, y = 0, vx = 0, vy = 0, t = 9, life = 1, size = 1;
  bool get live => t < life;
}
