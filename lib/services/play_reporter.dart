import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/download_worker_config.dart';
import '../domain/listening_stats.dart';
import 'service_auth.dart';

/// Ecoute prete a etre comptee : l'evenement du journal et la duree
/// vraiment ecoulee.
typedef FinishedPlay = ({PlayEvent event, Duration listened});

/// Ecoutes de [history] posterieures a [after] dont on connait la duree. Le
/// journal ne note que les debuts : un titre dure jusqu'au debut du suivant,
/// sans depasser sa propre longueur. Le dernier attend donc d'avoir pu finir.
List<FinishedPlay> finishedPlays(
    List<PlayEvent> history, DateTime after, DateTime now) {
  final events = [...history]..sort((a, b) => a.at.compareTo(b.at));
  final finished = <FinishedPlay>[];
  for (var i = 0; i < events.length; i++) {
    final event = events[i];
    if (!event.at.isAfter(after)) continue;
    final next = i + 1 < events.length ? events[i + 1].at : null;
    if (next == null && now.isBefore(event.at.add(event.duration))) break;
    final elapsed = (next ?? now).difference(event.at);
    finished.add((
      event: event,
      listened: elapsed < event.duration ? elapsed : event.duration,
    ));
  }
  return finished;
}

/// Vrai si l'ecoute compte : 30 secondes, ou le titre entier s'il est plus
/// court. Un titre passe aussitot n'est pas une ecoute.
bool countsAsPlay(FinishedPlay play) =>
    play.listened >= const Duration(seconds: 30) ||
    play.listened >= play.event.duration;

/// Envoie les ecoutes du journal local (ListeningLog) aux compteurs du NAS,
/// pour l'espace admin. Ce que le NAS en garde : services/download-worker/
/// stats.py et docs/confidentialite.md.
///
/// Part du journal plutot que du lecteur : les ecoutes hors ligne arrivent
/// au retour du reseau. Rien ne part avant que la personne ait lu l'avis de
/// ListeningNoticeGate, et rien de ce qui le precede n'est envoye.
class PlayReporter {
  PlayReporter({
    required this.account,
    required this.history,
    http.Client? client,
    String? baseUrl,
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? kDownloadWorkerServiceBaseUrl,
        _clock = clock ?? DateTime.now;

  final String? Function() account;
  final Future<List<PlayEvent>> Function() history;
  final http.Client _client;
  final String _baseUrl;
  final DateTime Function() _clock;

  /// Limite de services/download-worker/stats.py.
  static const batchSize = 100;

  static bool get isConfigured => kDownloadWorkerServiceBaseUrl.isNotEmpty;

  /// Date de la derniere ecoute traitee ; absente tant que l'avis n'a pas
  /// ete lu.
  static String _key(String user) =>
      'plays_reported_until_${user.toLowerCase()}';

  static Future<bool> isAcknowledged(String user) async =>
      (await SharedPreferences.getInstance()).containsKey(_key(user));

  static Future<void> acknowledge(String user, {DateTime? at}) async =>
      (await SharedPreferences.getInstance())
          .setInt(_key(user), (at ?? DateTime.now()).millisecondsSinceEpoch);

  Timer? _timer;
  bool _sending = false;

  /// Envoi un peu plus tard : le journal s'ecrit en arriere-plan, et sauter
  /// plusieurs titres d'affilee ne doit pas faire autant d'envois.
  void schedule([Duration delay = const Duration(seconds: 15)]) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }

  void dispose() => _timer?.cancel();

  Future<void> flush() async {
    final user = account();
    if (_sending || _baseUrl.isEmpty || user == null) return;
    _sending = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(user);
      final until = prefs.getInt(key);
      if (until == null) return;
      final events = await history();
      final pending = finishedPlays(
          events, DateTime.fromMillisecondsSinceEpoch(until), _clock());
      for (var i = 0; i < pending.length; i += batchSize) {
        final batch = pending.skip(i).take(batchSize).toList();
        // Un changement de compte entre-temps attribuerait ces ecoutes a
        // quelqu'un d'autre.
        if (account() != user || !await _send(batch)) return;
        await prefs.setInt(key, batch.last.event.at.millisecondsSinceEpoch);
      }
    } catch (e) {
      debugPrint('PlayReporter: $e');
    } finally {
      _sending = false;
    }
  }

  /// Vrai si ce lot n'est plus a envoyer.
  Future<bool> _send(List<FinishedPlay> batch) async {
    final plays = [
      for (final p in batch.where(countsAsPlay))
        {
          'id': p.event.trackId,
          'title': p.event.title,
          'artist': p.event.artist,
          'seconds': p.listened.inSeconds,
          'day': p.event.at.toIso8601String().substring(0, 10),
          'hour': p.event.at.hour,
        },
    ];
    if (plays.isEmpty) return true;
    final auth = ServiceAuth.headers();
    if (auth.isEmpty) return false;
    final response = await _client
        .post(Uri.parse('$_baseUrl/plays'),
            headers: {'Content-Type': 'application/json', ...auth},
            body: jsonEncode({'plays': plays}))
        .timeout(const Duration(seconds: 20));
    // 400 : ce lot ne passera jamais, il ne doit pas bloquer les suivants.
    return response.statusCode == 200 || response.statusCode == 400;
  }
}
