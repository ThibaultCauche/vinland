import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../domain/beat_pulse.dart';
import '../../domain/tempo_tracker.dart';
import '../../services/audio_visualizer.dart';

/// Vagues de lumiere douces qui partent de [origin] au rythme des basses,
/// sur un halo qui respire avec la musique (mini lecteur et grand lecteur).
///
/// Quand l'analyse audio n'est pas disponible (permission refusee,
/// lecture sur Chromecast), seul le halo respire lentement tant que la
/// musique joue, sans fausses vagues ; a l'arret tout s'eteint.
class PulseWavesVisualizer extends StatefulWidget {
  const PulseWavesVisualizer({
    super.key,
    required this.visualizer,
    required this.playing,
    this.color,
    this.origin = Alignment.center,
    this.originKey,
    this.intensity = 1,
    this.trackId,
    this.seekCount = 0,
  });

  final AudioVisualizer visualizer;
  final bool playing;

  /// Titre en cours : le tempo est recherche de zero a chaque titre.
  final String? trackId;

  /// Change a chaque saut dans le titre : meme tempo, mais la pulsation
  /// est a recaler.
  final int seekCount;

  /// Couleur des vagues ; vert Vinland par defaut.
  final Color? color;

  /// D'ou partent les vagues.
  final Alignment origin;

  /// Si donne, les vagues partent du centre de ce widget (la pochette du
  /// grand lecteur), ou qu'il soit a l'ecran ; sinon de [origin].
  final GlobalKey? originKey;

  /// 0..1 : discret derriere le mini lecteur, plein dans le grand lecteur.
  final double intensity;

  static const vinlandGreen = Color(0xFF1DB954);

  /// Couleur tiree de la pochette, toujours (vert seulement sans pochette) :
  /// sa teinte, eclaircie pour se voir sur le fond sombre. Une pochette
  /// terne (noir et blanc...) donne des vagues gris clair.
  static Color colorFromCover(Color? dominant) {
    if (dominant == null) return vinlandGreen;
    final hsl = HSLColor.fromColor(dominant);
    return hsl
        .withSaturation(hsl.saturation < 0.15
            ? hsl.saturation
            : math.max(hsl.saturation, 0.5))
        .withLightness(0.65)
        .toColor();
  }

  @override
  State<PulseWavesVisualizer> createState() => _PulseWavesVisualizerState();
}

class _PulseWavesVisualizerState extends State<PulseWavesVisualizer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final BeatPulse _beat = BeatPulse();
  final TempoTracker _tempo = TempoTracker();
  AudioLevels? _lastLevels;
  final PulseRings _rings = PulseRings();
  final ValueNotifier<int> _frame = ValueNotifier(0);
  Duration _last = Duration.zero;
  double _idleLevel = 0;
  Offset? _center;

  /// Rayon de la pochette : les vagues naissent a son bord, pas cachees
  /// dessous (sinon elles semblent en retard sur la basse).
  double _startRadius = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    widget.visualizer.attach();
    _syncTicker();
  }

  @override
  void didUpdateWidget(PulseWavesVisualizer old) {
    super.didUpdateWidget(old);
    if (old.visualizer != widget.visualizer) {
      old.visualizer.detach();
      widget.visualizer.attach();
    }
    if (old.trackId != widget.trackId) {
      _tempo.reset();
    } else if (old.seekCount != widget.seekCount) {
      _tempo.resync();
    }
    _syncTicker();
  }

  /// A l'arret on laisse les dernieres vagues s'eteindre, puis plus aucune
  /// image n'est calculee.
  void _syncTicker() {
    if (widget.playing || _rings.rings.isNotEmpty || _beat.level > 0.01) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration now) {
    final elapsed = _last == Duration.zero ? Duration.zero : now - _last;
    _last = now;
    final dt = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    _rings.advance(dt);

    final levels = widget.playing ? widget.visualizer.latest : null;
    if (levels != null) {
      _idleLevel = 0;
      // Le halo et le cercle de la voix suivent l'energie du moment...
      _beat.add(
        bass: levels.bass,
        mid: levels.mid,
        loudness: levels.loudness,
        elapsed: elapsed,
      );
      // ... et les vagues partent sur la pulsation du morceau : chaque
      // mesure nouvelle nourrit le suivi du tempo, qui dit quand tombe le
      // temps (voir TempoTracker).
      final seconds = now.inMicroseconds / Duration.microsecondsPerSecond;
      if (!identical(levels, _lastLevels)) {
        _lastLevels = levels;
        _tempo.addSample(seconds, levels.bass);
      }
      // Pas de seuil de niveau ici : a volume tres bas (1/16) le niveau
      // tombait a 0 et coupait toutes les vagues alors que le tempo etait
      // bien suivi. Le silence, lui, eteint deja le suivi du tempo.
      if (_tempo.advance(seconds)) {
        _rings.spawn(0.45 + 0.55 * _beat.level.clamp(0.0, 1.0));
      }
    } else {
      // Sans analyse du son : pas de fausses vagues a rythme fixe (elles
      // ne collaient jamais a la musique), juste une lente respiration.
      _beat.add(bass: 0, mid: 0, loudness: 0, elapsed: elapsed);
      if (widget.playing) {
        _idleLevel = 0.12 + 0.08 * math.sin(now.inMilliseconds / 1400);
      } else {
        _idleLevel = math.max(0, _idleLevel - dt);
      }
    }

    _center = _originCenter();
    _frame.value++;
    if (!widget.playing && _rings.rings.isEmpty && _beat.level <= 0.01) {
      _ticker.stop();
    }
  }

  /// Centre du widget [PulseWavesVisualizer.originKey], dans le repere du
  /// visuel.
  Offset? _originCenter() {
    final target = widget.originKey?.currentContext?.findRenderObject();
    final self = context.findRenderObject();
    if (target is! RenderBox || self is! RenderBox) return null;
    if (!target.hasSize || !self.hasSize || !target.attached) return null;
    _startRadius = target.size.shortestSide / 2;
    return self
        .globalToLocal(target.localToGlobal(target.size.center(Offset.zero)));
  }

  @override
  void dispose() {
    _ticker.dispose();
    widget.visualizer.detach();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _WavesPainter(
          repaint: _frame,
          rings: _rings,
          level: () => math.max(_beat.level, _idleLevel),
          color: widget.color ?? PulseWavesVisualizer.vinlandGreen,
          origin: widget.origin,
          center: () => _center,
          startRadius: () => _startRadius,
          voice: () => _beat.midLevel,
          intensity: widget.intensity,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _WavesPainter extends CustomPainter {
  _WavesPainter({
    required Listenable repaint,
    required this.rings,
    required this.level,
    required this.color,
    required this.origin,
    required this.center,
    required this.startRadius,
    required this.voice,
    required this.intensity,
  }) : super(repaint: repaint);

  final PulseRings rings;
  final double Function() level;
  final Color color;
  final Alignment origin;
  final Offset? Function() center;
  final double Function() startRadius;
  final double Function() voice;
  final double intensity;

  /// Epaisseur d'une vague, en part de la distance au bord le plus loin.
  static const _waveWidth = 0.16;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = this.center() ?? origin.alongSize(size);
    final maxDist = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ].map((c) => (c - center).distance).reduce(math.max);
    final rect = Offset.zero & size;
    final lvl = level();
    final transparent = color.withValues(alpha: 0);

    // Halo qui respire avec le niveau de la musique.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          maxDist * (0.4 + lvl * 0.3),
          [
            color.withValues(
                alpha: ((0.06 + lvl * 0.38) * intensity).clamp(0.0, 1.0)),
            transparent,
          ],
        ),
    );

    // Chaque coup de basse : un anneau de lumiere floue qui s'eloigne et
    // s'estompe (degrade radial transparent > couleur > transparent).
    // Les vagues partent du bord de la pochette et s'en eloignent vite au
    // debut (depart en douceur sinon invisible), puis ralentissent.
    final start = math.min(startRadius(), maxDist * 0.6);
    final travel = maxDist * 1.15 - start;
    final width = maxDist * _waveWidth;
    // Cercle lumineux qui epouse le bord de la pochette et s'allume avec
    // la voix et les melodies (les mediums), en plus des vagues de basse.
    final v = voice();
    if (start > 0 && v > 0.01) {
      final glowOuter = start * (1.25 + 0.35 * v);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            glowOuter,
            [
              transparent,
              color.withValues(alpha: (0.5 * v * intensity).clamp(0.0, 1.0)),
              transparent,
            ],
            [0, (start * 0.92 / glowOuter).clamp(0.0, 1.0), 1],
          ),
      );
    }

    for (final ring in rings.rings) {
      final t = ring.age / rings.lifetime;
      final eased = 1 - (1 - t) * (1 - t);
      final front = start + eased * travel;
      final alpha = ring.strength * (1 - t) * (1 - t) * 0.42 * intensity;
      if (alpha <= 0.005) continue;
      final outer = front + width;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            outer,
            [
              transparent,
              transparent,
              color.withValues(alpha: alpha),
              transparent
            ],
            [
              0,
              (math.max(0, front - width) / outer).clamp(0.0, 1.0),
              (front / outer).clamp(0.0, 1.0),
              1,
            ],
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) =>
      old.color != color || old.origin != origin || old.intensity != intensity;
}
