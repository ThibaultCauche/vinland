import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/domain/tempo_tracker.dart';

/// Simule l'analyse d'Android : une mesure des basses toutes les ~50 ms
/// (instants irreguliers), sur une musique dont la grosse caisse tombe aux
/// instants [kicks]. Le visuel avance a 60 images/s. Renvoie les instants
/// ou une vague est partie.
List<double> run(
  TempoTracker tracker, {
  required double duration,
  required double Function(double t) bassAt,
  int seed = 1,
}) {
  final random = math.Random(seed);
  final fired = <double>[];
  var nextSample = 0.0;
  for (var t = 0.0; t < duration; t += 1 / 60) {
    while (nextSample <= t) {
      tracker.addSample(nextSample, bassAt(nextSample));
      nextSample += 0.045 + random.nextDouble() * 0.012;
    }
    if (tracker.advance(t)) fired.add(t);
  }
  return fired;
}

/// Basses d'un morceau avec batterie : fond a 0,6 (echelle log), grosse
/// caisse qui monte a 0,97 puis retombe en ~150 ms.
double Function(double) drums(List<double> kicks, {double noise = 0.03}) {
  final random = math.Random(7);
  return (t) {
    var level = 0.6;
    for (final k in kicks) {
      final dt = t - k;
      if (dt >= 0 && dt < 0.3) {
        level = math.max(level, 0.6 + 0.37 * math.exp(-dt / 0.08));
      }
    }
    return level + (random.nextDouble() - 0.5) * noise;
  };
}

List<double> grid(double bpm, double from, double to, [double offset = 0.13]) {
  final period = 60 / bpm;
  return [for (var t = offset + from; t < to; t += period) t];
}

/// Ecart moyen (s) entre chaque vague et le temps le plus proche.
double meanError(List<double> fired, List<double> beats) {
  var sum = 0.0;
  for (final f in fired) {
    sum += beats.map((b) => (b - f).abs()).reduce(math.min);
  }
  return sum / fired.length;
}

void main() {
  test('suit une grosse caisse a 120 BPM : une vague par temps, sur le temps',
      () {
    final beats = grid(120, 0, 30);
    final tracker = TempoTracker();
    final fired = run(tracker, duration: 30, bassAt: drums(beats));
    expect(tracker.bpm, closeTo(120, 2));
    final settled = fired.where((t) => t > 5).toList();
    // ~50 temps entre 5 et 30 s.
    expect(settled.length, inInclusiveRange(48, 51));
    expect(meanError(settled, beats), lessThan(0.03));
  });

  test('accroche le rythme en quelques secondes', () {
    final beats = grid(128, 0, 10);
    final fired = run(TempoTracker(), duration: 10, bassAt: drums(beats));
    expect(fired, isNotEmpty);
    expect(fired.first, lessThan(4.5));
  });

  test('trouve aussi un tempo lent (85 BPM) et un rapide (170 BPM)', () {
    for (final bpm in [85.0, 170.0]) {
      final beats = grid(bpm, 0, 25);
      final tracker = TempoTracker();
      final fired = run(tracker, duration: 25, bassAt: drums(beats));
      final measured = tracker.bpm!;
      // Le peigne ne distingue pas un tempo de son double : on accepte
      // l'un ou l'autre, la vague tombe toujours sur un temps.
      final ratio = measured / bpm;
      expect([0.5, 1.0, 2.0].any((r) => (ratio - r).abs() < 0.03 * r), isTrue,
          reason: 'mesure $measured pour $bpm');
      expect(
          meanError(fired.where((t) => t > 6).toList(), beats), lessThan(0.03));
    }
  });

  test('suit un changement de tempo', () {
    final beats = [...grid(100, 0, 15), ...grid(140, 15, 35, 0.05)];
    final tracker = TempoTracker();
    final fired = run(tracker, duration: 35, bassAt: drums(beats));
    expect(tracker.bpm, closeTo(140, 3));
    expect(
        meanError(fired.where((t) => t > 22).toList(), grid(140, 15, 35, 0.05)),
        lessThan(0.03));
  });

  test('pas de vague sur un son sans pulsation ni dans le silence', () {
    final random = math.Random(3);
    final values = List.generate(1000, (_) => 0.6 + random.nextDouble() * 0.2);
    final noisy = run(TempoTracker(),
        duration: 20, bassAt: (t) => values[(t * 40).floor() % 1000]);
    expect(noisy.length, lessThan(5));

    final silent = run(TempoTracker(), duration: 20, bassAt: (_) => 0);
    expect(silent, isEmpty);
  });

  test('la batterie qui s arrete eteint les vagues', () {
    final beats = grid(120, 0, 12);
    final fired = run(TempoTracker(), duration: 30, bassAt: drums(beats));
    expect(fired.where((t) => t > 20), isEmpty);
  });

  test('garde la pulsation malgre des coups manquants et une basse syncopee',
      () {
    final random = math.Random(11);
    final beats = grid(124, 0, 30);
    // 1 coup sur 5 manque, et une basse frappe des contretemps au hasard.
    final kicks = [
      for (final b in beats)
        if (random.nextDouble() > 0.2) b,
      for (final b in beats)
        if (random.nextDouble() < 0.3) b + 60 / 124 * 0.75,
    ]..sort();
    final tracker = TempoTracker();
    final fired = run(tracker, duration: 30, bassAt: drums(kicks));
    expect(tracker.bpm, closeTo(124, 3));
    final settled = fired.where((t) => t > 6).toList();
    expect(settled.length, greaterThan(44));
    // Les contretemps (aussi forts que la grosse caisse ici) tirent un peu
    // la grille : reste sous ~60 ms, un ecart que l'oeil ne voit pas.
    expect(meanError(settled, beats), lessThan(0.06));
  });

  test('une pulsation moins nette ne coupe pas les vagues par moments', () {
    // Batterie reguliere noyee dans une basse qui bouge beaucoup : la
    // regularite oscille autour du seuil d'allumage (0,30-0,40 mesure sur
    // le telephone), les vagues doivent rester continues.
    final beats = grid(126, 0, 30);
    final random = math.Random(5);
    final kicks = drums(beats, noise: 0.25);
    final fired = run(TempoTracker(),
        duration: 30, bassAt: (t) => kicks(t) + random.nextDouble() * 0.05);
    final settled = fired.where((t) => t > 6).toList();
    var longestGap = 0.0;
    for (var i = 1; i < settled.length; i++) {
      longestGap = math.max(longestGap, settled[i] - settled[i - 1]);
    }
    expect(longestGap, lessThan(1.0));
    expect(settled.length, greaterThan(45));
  });

  test('apres un saut dans le titre, les vagues reprennent vite et en rythme',
      () {
    // 20 s de musique a 126 BPM, puis saut : la pulsation se decale d'un
    // demi-temps par rapport a l'horloge.
    const period = 60 / 126;
    final before = grid(126, 0, 20);
    final after = grid(126, 20, 40, 0.13 + period / 2);
    final kicks = drums([...before, ...after]);
    final tracker = TempoTracker();
    final random = math.Random(2);
    final fired = <double>[];
    var nextSample = 0.0;
    for (var t = 0.0; t < 40; t += 1 / 60) {
      if (t >= 20 && t - 1 / 60 < 20) tracker.resync();
      while (nextSample <= t) {
        tracker.addSample(nextSample, kicks(nextSample));
        nextSample += 0.045 + random.nextDouble() * 0.012;
      }
      if (tracker.advance(t)) fired.add(t);
    }
    final afterSeek = fired.where((t) => t >= 20).toList();
    expect(afterSeek.first, lessThan(22.5));
    expect(meanError(afterSeek.where((t) => t > 23).toList(), after),
        lessThan(0.03));
  });

  test(
      'apres un saut, un faux tempo a 3/2 (190 au lieu de 126 BPM) ne '
      'remplace pas le vrai', () {
    // Grosse caisse a 126 BPM et, plus faible, un motif qui revient tous
    // les 2/3 de temps (190 BPM) : ce qui faisait sauter le tempo sur le
    // telephone, avec des trous de 7 a 11 s.
    final kicks = drums(grid(126, 0, 60));
    final ghosts = drums(grid(189, 0, 60, 0.3));
    double bass(double t) => math.max(kicks(t), 0.6 + (ghosts(t) - 0.6) * 0.7);
    final tracker = TempoTracker();
    final random = math.Random(4);
    final fired = <double>[];
    var nextSample = 0.0;
    for (var t = 0.0; t < 60; t += 1 / 60) {
      if ((t - 20).abs() < 1 / 120 || (t - 40).abs() < 1 / 120) {
        tracker.resync();
      }
      while (nextSample <= t) {
        tracker.addSample(nextSample, bass(nextSample));
        nextSample += 0.045 + random.nextDouble() * 0.012;
      }
      if (tracker.advance(t)) fired.add(t);
      if (t > 8 && tracker.bpm != null) {
        expect(tracker.bpm, closeTo(126, 4),
            reason: 'a ${t.toStringAsFixed(1)} s');
      }
    }
    final settled = fired.where((t) => t > 8).toList();
    var longestGap = 0.0;
    for (var i = 1; i < settled.length; i++) {
      longestGap = math.max(longestGap, settled[i] - settled[i - 1]);
    }
    expect(longestGap, lessThan(2.5));
  });
}
