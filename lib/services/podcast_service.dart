import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../controllers/podcast_controller.dart';
import '../domain/podcasts.dart';

/// Recherche de podcasts (annuaire Apple Podcasts, public et sans clé) et
/// lecture de leurs flux RSS. Tout se passe sur l'appareil : le NAS n'est
/// pas concerné.
class PodcastService implements PodcastSource {
  PodcastService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 20);

  /// Cherche un podcast par son nom (« Le Tunnel Nova »...).
  Future<List<PodcastShow>> search(String term) async {
    final query = term.trim();
    if (query.isEmpty) return const [];
    final uri = Uri.https('itunes.apple.com', '/search', {
      'media': 'podcast',
      'entity': 'podcast',
      'country': 'FR',
      'limit': '25',
      'term': query,
    });
    final response = await _client.get(uri).timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException('Recherche impossible (${response.statusCode})');
    }
    return parseItunesSearch(utf8.decode(response.bodyBytes));
  }

  /// Télécharge et lit le flux RSS [feedUrl].
  @override
  Future<(PodcastShow, List<PodcastEpisode>)> fetchFeed(String feedUrl) async {
    final response = await _client.get(Uri.parse(feedUrl),
        headers: {'User-Agent': 'Vinland'}).timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException('Flux injoignable (${response.statusCode})');
    }
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    return compute(_parse, (body, feedUrl));
  }

  /// Télécharge [url] dans [target] (fichier .part puis renommage), en
  /// signalant l'avancement (0 à 1, null si la taille est inconnue).
  @override
  Future<void> downloadFile(String url, File target,
      {void Function(double? progress)? onProgress,
      bool Function()? isCancelled}) async {
    final part = File('${target.path}.part');
    await part.parent.create(recursive: true);
    final request = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = 'Vinland';
    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException('Téléchargement impossible (${response.statusCode})');
    }
    final total = response.contentLength;
    var received = 0;
    final sink = part.openWrite();
    try {
      await for (final chunk in response.stream) {
        if (isCancelled?.call() ?? false) {
          throw const HttpException('Annulé');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(total != null && total > 0 ? received / total : null);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      if (await part.exists()) await part.delete();
      rethrow;
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
  }
}

(PodcastShow, List<PodcastEpisode>) _parse((String, String) args) =>
    parsePodcastFeed(args.$1, args.$2);

/// Résultats de l'annuaire Apple Podcasts.
List<PodcastShow> parseItunesSearch(String body) {
  final json = jsonDecode(body);
  if (json is! Map) return const [];
  final results = json['results'];
  if (results is! List) return const [];
  return [
    for (final r in results)
      if (r is Map && r['feedUrl'] is String && r['collectionName'] is String)
        PodcastShow(
          feedUrl: r['feedUrl'] as String,
          title: r['collectionName'] as String,
          author: '${r['artistName'] ?? ''}',
          artworkUrl: (r['artworkUrl600'] ?? r['artworkUrl100']) as String?,
        ),
  ];
}
