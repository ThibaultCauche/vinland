import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/download_worker_config.dart';
import '../domain/missing_tracks.dart';
import 'service_auth.dart';

/// Avancement du telechargement de tous les titres manquants par le NAS.
@immutable
class MissingBatch {
  const MissingBatch({
    this.total = 0,
    this.done = 0,
    this.remaining = 0,
    this.failed = const [],
    this.paused,
  });

  factory MissingBatch.fromJson(Map<String, dynamic> json) => MissingBatch(
        total: (json['total'] as num? ?? 0).toInt(),
        done: (json['done'] as num? ?? 0).toInt(),
        remaining: (json['remaining'] as num? ?? 0).toInt(),
        failed: [
          for (final t in json['failed'] as List? ?? const [])
            Map<String, dynamic>.from(t as Map),
        ],
        paused: json['paused']?.toString(),
      );

  final int total;
  final int done;
  final int remaining;

  /// Titres que le NAS n'a trouves nulle part.
  final List<MissingTrack> failed;

  /// Pourquoi ca n'avance pas en ce moment (`disk_full`,
  /// `too_many_failures`), null si tout va bien.
  final String? paused;

  bool get isRunning => remaining > 0;

  bool hasFailed(MissingTrack track) => failed.any((f) => _same(f, track));

  static bool _same(MissingTrack a, MissingTrack b) =>
      '${a['title']}'.trim().toLowerCase() ==
          '${b['title']}'.trim().toLowerCase() &&
      '${a['artist']}'.trim().toLowerCase() ==
          '${b['artist']}'.trim().toLowerCase();
}

/// Refus ou panne, avec un message a montrer tel quel.
class MissingBatchException implements Exception {
  const MissingBatchException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Confie au NAS la liste entiere des titres manquants : il les telecharge
/// un par un, meme app fermee (voir services/download-worker/batches.py).
class MissingBatchService {
  MissingBatchService({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? kDownloadWorkerServiceBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  bool get isConfigured => _baseUrl.isNotEmpty;

  Future<MissingBatch> start(List<MissingTrack> tracks) async =>
      MissingBatch.fromJson(await _call('POST', {
        'tracks': [
          for (final t in tracks)
            {
              'artist': t['artist'],
              'title': t['title'],
              'album': t['album'],
            },
        ],
      }));

  Future<MissingBatch> status() async =>
      MissingBatch.fromJson(await _call('GET'));

  Future<void> cancel() => _call('DELETE');

  Future<Map<String, dynamic>> _call(String method,
      [Map<String, dynamic>? body]) async {
    final request = http.Request(method, Uri.parse('$_baseUrl/batches'))
      ..headers.addAll(ServiceAuth.headers());
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
              await _client.send(request).timeout(const Duration(seconds: 30)))
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      debugPrint('[Serie] ${e.runtimeType}');
      throw const MissingBatchException(
          'Le serveur ne répond pas. Réessaie dans un instant.');
    }
    if (response.statusCode == 200 || response.statusCode == 202) {
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
    }
    throw MissingBatchException(switch (response.statusCode) {
      // Le NAS n'a pas encore la version qui connait les series.
      404 => 'Le serveur ne sait pas encore tout télécharger d\'un coup.',
      401 || 403 => 'Le serveur a refusé ton compte. Reconnecte-toi.',
      _ => 'Le serveur n\'a pas pu répondre '
          '(erreur ${response.statusCode}).',
    });
  }
}
