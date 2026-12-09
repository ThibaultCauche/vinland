import 'dart:async';

/// Garde la bibliotheque a jour pendant que l'app reste ouverte.
///
/// Avant, la synchro (likes du serveur, derniers ajouts) ne tournait qu'au
/// lancement : l'app PC, ouverte toute la journee, ne voyait jamais un
/// titre telecharge et like depuis le telephone (retour de Thibault,
/// 2026-12-09 : « un probleme que j'ai frequemment »).
///
/// Relance une synchro :
/// - toutes les [interval] tant que l'app est ouverte ;
/// - au retour au premier plan (fenetre PC reprise, app telephone rouverte)
///   si la derniere date de plus de [minGap].
class LibraryRefreshScheduler {
  LibraryRefreshScheduler({
    required Future<void> Function() refresh,
    required bool Function() canRefresh,
    this.interval = const Duration(minutes: 5),
    this.minGap = const Duration(minutes: 1),
    DateTime Function()? clock,
  })  : _refresh = refresh,
        _canRefresh = canRefresh,
        _clock = clock ?? DateTime.now;

  final Future<void> Function() _refresh;
  final bool Function() _canRefresh;
  final Duration interval;
  final Duration minGap;
  final DateTime Function() _clock;

  Timer? _timer;
  DateTime? _lastSync;
  bool _running = false;

  /// A appeler a chaque synchro terminee (celle du lancement comprise).
  void markSynced() => _lastSync = _clock();

  void start() {
    _timer ??= Timer.periodic(interval, (_) => unawaited(_maybeRefresh()));
  }

  /// Retour au premier plan.
  void onResumed() => unawaited(_maybeRefresh());

  Future<void> _maybeRefresh() async {
    if (_running || !_canRefresh()) return;
    final last = _lastSync;
    if (last != null && _clock().difference(last) < minGap) return;
    _running = true;
    try {
      await _refresh();
      markSynced();
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
