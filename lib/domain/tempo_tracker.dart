import 'dart:math' as math;

/// Suit le tempo de la musique en continu et donne les instants des temps,
/// pour lancer les vagues du lecteur sur une pulsation reguliere.
///
/// Avant, chaque coup de basse etait repere un par un, avec une pile de
/// filtres contre les fausses vagues : beaucoup de vrais coups etaient
/// rates et les vagues tombaient de facon irreguliere, pas sur le temps
/// (retour de Thibault). Ici on cherche plutot la periode qui revient le
/// plus dans les montees de basses des dernieres secondes (« peigne » :
/// pour chaque tempo candidat, on additionne les montees comme des
/// fleches qui tournent d'un tour par temps ; elles s'alignent seulement
/// pour le bon tempo), puis on avance sur cette grille comme un
/// metronome, recale a chaque calcul.
///
/// Les mesures d'Android arrivent ~20 fois par seconde a des instants
/// irreguliers : le peigne prend les instants tels quels, sans les
/// ramener sur une grille.
class TempoTracker {
  TempoTracker({
    this.window = 6.0,
    this.minPeriod = 0.30,
    this.maxPeriod = 1.0,
    this.minConfidence = 0.2,
    this.keepConfidence = 0.12,
    this.recomputeEvery = 0.25,
  }) {
    // Candidats regulierement espaces en log (≈ 1 % d'ecart) : la precision
    // relative est la meme a 60 et a 200 BPM.
    for (var p = minPeriod; p <= maxPeriod; p *= 1.01) {
      _candidates.add(p);
      // Preference douce pour ~120 BPM (0,5 s), sur une octave : departage
      // un tempo et son double, que le peigne ne distingue pas.
      final octaves = math.log(p / 0.5) / math.ln2;
      _prior.add(math.exp(-0.5 * octaves * octaves / (0.9 * 0.9)));
    }
  }

  /// Secondes de musique prises en compte.
  final double window;

  /// Periodes extremes, en secondes (200 et 60 BPM).
  final double minPeriod;
  final double maxPeriod;

  /// Regularite minimale (0..1) pour lancer des vagues : en dessous (piano,
  /// voix seule, silence), pas de pulsation reconnue, pas de vague.
  final double minConfidence;

  /// Une fois la pulsation reconnue, les vagues continuent tant que la
  /// regularite reste au-dessus de ce seuil, plus bas : sur le telephone
  /// elle oscillait entre 0,30 et 0,40 sur un morceau tres regulier, et un
  /// seuil unique allumait et eteignait la grille sans arret (des series
  /// de 4 a 6 vagues puis 2 a 3 s sans rien).
  final double keepConfidence;
  bool _locked = false;

  /// Calculs recents ou le meilleur tempo etait le tempo suivi (0..8).
  int _stable = 0;

  /// Le tempo est recalcule tous les [recomputeEvery] secondes.
  final double recomputeEvery;

  final List<double> _candidates = [];
  final List<double> _prior = [];
  final List<(double, double)> _onsets = [];

  double _lastLin = -1;
  double _onsetPeak = 1;

  double? _period;
  double _phaseTime = 0; // un instant ou tombe un temps
  double _confidence = 0;
  double? _challenger;
  int _challengerVotes = 0;
  double _lastBeat = -double.infinity;
  double _nextBeat = double.infinity;

  /// Tempo reconnu en battements par minute, ou null.
  double? get bpm => _period == null || !_locked ? null : 60 / _period!;

  /// Regularite de la pulsation, 0..1.
  double get confidence => _confidence;

  /// Ajoute une mesure fraiche des basses (echelle log 0..1, voir
  /// AudioVisualizer.kt), entendue a l'instant [time] en secondes.
  void addSample(double time, double bass) {
    final lin = math.exp(bass.clamp(0.0, 1.0) * math.log(129)) - 1;
    if (_lastLin >= 0) {
      final rise = math.max(0.0, lin - _lastLin);
      _onsetPeak = math.max(rise, _onsetPeak * 0.995);
      // Une montee mesuree maintenant a eu lieu en moyenne une demi-mesure
      // plus tot (une mesure toutes les ~50 ms).
      _onsets.add((time - 0.025, rise));
    }
    _lastLin = lin;
    while (_onsets.isNotEmpty && time - _onsets.first.$1 > window) {
      _onsets.removeAt(0);
    }
  }

  /// Avance jusqu'a [time] (secondes). Renvoie true si un temps vient de
  /// tomber : c'est le moment de lancer une vague.
  bool advance(double time) {
    if (time - _lastRecompute >= recomputeEvery) {
      _lastRecompute = time;
      _recompute(time);
    }
    final period = _period;
    // Une pulsation est reconnue quand le meme tempo gagne plusieurs
    // calculs de suite (dans un bruit, le meilleur tempo change a chaque
    // fois) avec une regularite suffisante.
    _locked = period != null &&
        (_locked
            ? _stable >= 1 && _confidence >= keepConfidence
            : _stable >= 5 && _confidence >= minConfidence);
    if (period == null || !_locked) {
      _nextBeat = double.infinity;
      return false;
    }
    if (_nextBeat == double.infinity) _nextBeat = _gridAfter(time);
    if (time < _nextBeat) return false;
    // Un temps est tombe. Le suivant est pris sur la grille recalee, mais
    // jamais moins de 60 % d'une periode apres : pas de double vague quand
    // la grille glisse un peu.
    final fired = time - _lastBeat >= period * 0.6;
    if (fired) _lastBeat = time;
    _nextBeat = _gridAfter(math.max(time, _lastBeat + period * 0.6));
    return fired;
  }

  double _lastRecompute = -double.infinity;

  /// Premier temps de la grille apres [time].
  double _gridAfter(double time) {
    final period = _period!;
    final k = ((time - _phaseTime) / period).floor() + 1;
    return _phaseTime + k * period;
  }

  /// Regularite (0..1) des montees recentes pour la periode [p], et angle
  /// moyen de leurs fleches, compte a partir de [now].
  (double, double) _comb(double p, double now) {
    var re = 0.0, im = 0.0, total = 0.0;
    for (final (t, o) in _onsets) {
      if (o <= 0) continue;
      // Les mesures recentes comptent plus : la grille suit un tempo qui
      // change.
      final w = o * math.exp(-(now - t) / (window / 3));
      final angle = 2 * math.pi * (t - now) / p;
      re += w * math.cos(angle);
      im += w * math.sin(angle);
      total += w;
    }
    if (total <= 0) return (0, 0);
    return (math.sqrt(re * re + im * im) / total, math.atan2(im, re));
  }

  /// Saut dans le titre : le tempo reste le meme, mais les mesures d'avant
  /// le saut ne tombent plus en rythme avec la suite. On les oublie et on
  /// recale la pulsation des qu'une seconde de musique confirme le tempo
  /// deja connu (la premiere vague arrivait 5 a 8 s apres un saut).
  void resync() {
    _onsets.clear();
    _lastLin = -1;
    _locked = false;
    _nextBeat = double.infinity;
    _resyncing = _period != null;
  }

  bool _resyncing = false;

  void _recompute(double now) {
    final span = _onsets.isEmpty ? 0.0 : now - _onsets.first.$1;
    if (_resyncing) {
      // Apres un saut, on ne cherche pas un nouveau tempo sur une ou deux
      // secondes de musique : trop peu pour departager le vrai tempo et
      // un faux (sur le telephone, 190 BPM au lieu de 126, soit 3/2, avec
      // des trous de 7 a 11 s). On recale le tempo connu, et on ne
      // reprend la recherche normale qu'avec assez d'historique.
      if (_onsets.length >= 16 && _resync(now)) return;
      if (span < 4) return;
      _resyncing = false;
    }
    // Signal trop faible (silence, souffle) : pas de pulsation.
    final energy = _onsets.fold<double>(0, (s, e) => s + e.$2);
    if (_onsets.length < 20 || energy < _onsetPeak * 0.5) {
      _confidence *= 0.5;
      return;
    }
    final regularities = [for (final p in _candidates) _comb(p, now).$1];
    var bestIndex = 0;
    for (var c = 1; c < _candidates.length; c++) {
      if (regularities[c] * _prior[c] >
          regularities[bestIndex] * _prior[bestIndex]) {
        bestIndex = c;
      }
    }
    // Le peigne ne distingue pas un tempo de son double quand chaque temps
    // a son coup (85 et 170 BPM s'alignent pareil) : on prend celui des
    // deux qui tombe entre 70 et 140 BPM, la ou on bat du pied, s'il est
    // aussi regulier (un vrai 170 BPM ne l'est pas a 85 : un coup sur deux
    // y tombe a contretemps).
    if (!_preferred(_candidates[bestIndex])) {
      for (final factor in [2.0, 0.5]) {
        final p = _candidates[bestIndex] * factor;
        if (p < minPeriod || p > maxPeriod || !_preferred(p)) continue;
        final idx = _nearestCandidate(p);
        if (regularities[idx] >= 0.8 * regularities[bestIndex]) {
          bestIndex = idx;
          break;
        }
      }
    }
    // Affine a 0,1 % pres autour du meilleur candidat : une erreur de 1 %
    // decale deja la grille de plusieurs dizaines de ms en quelques temps.
    final best = _refine(_candidates[bestIndex], now);

    final current = _period;
    final bool snap;
    // Un tempo dans un rapport simple avec l'actuel (double, moitie, 3/2,
    // 2/3...) n'est qu'une autre facon de compter la meme musique : sur le
    // telephone, Flower In A Hurricane (126 BPM) passait sans cesse a 190
    // BPM (3/2), et chaque passage eteignait les vagues 5 a 11 s. Dans un
    // meme titre on garde le tempo trouve, sans le remettre en cause.
    final alias = current != null && _isAlias(best, current);
    if (current != null && (best - current).abs() / current < 0.04) {
      _stable = math.min(_stable + 1, 8);
    } else if (!alias) {
      _stable = math.max(_stable - 2, 0);
    }
    if (current == null || (best - current).abs() / current < 0.04) {
      // Meme tempo (ou premier) : on lisse.
      _period = current == null ? best : current * 0.8 + best * 0.2;
      snap = current == null;
      _challenger = null;
      _challengerVotes = 0;
    } else if (alias ||
        span < 4 ||
        _comb(best, now).$1 < 1.2 * _comb(current, now).$1) {
      // Autre tempo, mais pas nettement plus regulier que l'actuel, ou
      // trop peu d'historique pour en etre sur : on garde l'actuel.
      snap = false;
      _challenger = null;
      _challengerVotes = 0;
    } else {
      // Autre tempo : il doit gagner plusieurs calculs de suite (~0,75 s)
      // avant de remplacer l'actuel, pour ne pas sauter au moindre break.
      if (_challenger != null &&
          (best - _challenger!).abs() / _challenger! < 0.04) {
        _challengerVotes++;
      } else {
        _challenger = best;
        _challengerVotes = 1;
      }
      snap = _challengerVotes >= 3;
      if (snap) {
        _period = best;
        _challenger = null;
        _challengerVotes = 0;
      }
    }
    final (regularity, phase) = _comb(_period!, now);
    // Premier tempo trouve : sa regularite compte tout de suite (la
    // moyenne partait de 0 et retardait la premiere vague de plusieurs
    // secondes).
    _confidence = snap ? regularity : _confidence * 0.6 + regularity * 0.4;
    _setPhase(_period!, phase, now, snap: snap);
  }

  /// Recale la pulsation sur le tempo deja connu, si les mesures depuis le
  /// saut le confirment.
  bool _resync(double now) {
    final period = _period!;
    // Le tempo du titre n'a pas change : il suffit que les mesures depuis
    // le saut tombent assez regulierement sur sa grille.
    final (regularity, phase) = _comb(period, now);
    if (regularity < keepConfidence) return false;
    _resyncing = false;
    _confidence = regularity;
    _stable = 5;
    _setPhase(period, phase, now, snap: true);
    return true;
  }

  double _refine(double period, double now) {
    var best = period;
    var bestRegularity = -1.0;
    for (var i = -15; i <= 15; i++) {
      final p = period * (1 + i * 0.001);
      final r = _comb(p, now).$1;
      if (r > bestRegularity) {
        bestRegularity = r;
        best = p;
      }
    }
    return best;
  }

  static bool _isAlias(double a, double b) {
    final ratio = a / b;
    return const [0.5, 2 / 3, 1.5, 2.0, 1 / 3, 3.0, 0.75, 4 / 3]
        .any((r) => (ratio - r).abs() / r < 0.04);
  }

  static bool _preferred(double period) => period >= 0.43 && period <= 0.86;

  int _nearestCandidate(double period) {
    var idx = 0;
    var bestGap = double.infinity;
    for (var c = 0; c < _candidates.length; c++) {
      final gap = (_candidates[c] - period).abs();
      if (gap < bestGap) {
        bestGap = gap;
        idx = c;
      }
    }
    return idx;
  }

  /// Les fleches pointent en moyenne vers l'angle [phase] (compte depuis
  /// [now]) : un temps tombe a now + phase/2π periodes (modulo une periode).
  void _setPhase(double period, double phase, double now, {bool snap = false}) {
    final target = now + phase / (2 * math.pi) * period;
    // Recale doucement la grille actuelle vers la nouvelle (ecart ramene
    // a ± une demi-periode).
    var shift = (target - _phaseTime) % period;
    if (shift > period / 2) shift -= period;
    _phaseTime = snap ? target : _phaseTime + shift * 0.35;
    // Garde un repere proche de maintenant (precision des calculs).
    _phaseTime += ((now - _phaseTime) / period).floor() * period;
    if (_nextBeat != double.infinity) {
      // Un temps que le recalage vient de faire passer juste derriere
      // maintenant part tout de suite plutot que d'etre saute.
      _nextBeat =
          _gridAfter(math.max(now - period * 0.25, _lastBeat + period * 0.6));
    }
  }

  void reset() {
    _onsets.clear();
    _lastLin = -1;
    _onsetPeak = 1;
    _period = null;
    _phaseTime = 0;
    _confidence = 0;
    _locked = false;
    _stable = 0;
    _resyncing = false;
    _challenger = null;
    _challengerVotes = 0;
    _lastBeat = -double.infinity;
    _nextBeat = double.infinity;
    _lastRecompute = -double.infinity;
  }
}
