import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'streaming_import_service.dart';

/// Lit une playlist Deezer publique a partir de son lien. Deezer n'accepte
/// plus de nouvelles applications : impossible de se connecter au compte,
/// mais une playlist publique (« Coups de coeur » comprise) se lit sans.
class DeezerPlaylistImport {
  DeezerPlaylistImport({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 15);
  static const _pageSize = 200;

  /// Lien Deezer dans un texte partage par l'app, ou null.
  static Uri? linkIn(String text) {
    for (final m in RegExp(r'https?://[^\s]+').allMatches(text)) {
      final uri = Uri.tryParse(m.group(0)!);
      if (uri != null && _isDeezer(uri)) return uri;
    }
    return null;
  }

  static bool _isDeezer(Uri uri) =>
      uri.host == 'deezer.com' ||
      uri.host.endsWith('.deezer.com') ||
      uri.host == 'deezer.page.link';

  static String? _playlistId(Uri uri) =>
      RegExp(r'/playlist/(\d+)').firstMatch(uri.path)?.group(1);

  Future<ImportedList> read(String text) async {
    var uri = linkIn(text);
    if (uri == null) {
      throw const ImportFileException("Ce n'est pas un lien Deezer.");
    }
    try {
      // Les liens partages par l'app (link.deezer.com/s/...) renvoient vers
      // la vraie page. Redirections suivies a la main, chez Deezer seulement.
      for (var i = 0; i < 5 && _playlistId(uri!) == null; i++) {
        final request = http.Request('GET', uri)..followRedirects = false;
        final response = await _client.send(request).timeout(_timeout);
        await response.stream.drain<void>();
        final location = response.headers['location'];
        final next = location == null ? null : uri.resolve(location);
        if (next == null || !_isDeezer(next)) break;
        uri = next;
      }
      final id = _playlistId(uri!);
      if (id == null) {
        throw const ImportFileException(
            "Ce lien Deezer n'est pas celui d'une playlist.");
      }
      return await _readPlaylist(id);
    } on ImportFileException {
      rethrow;
    } catch (e) {
      debugPrint('[Deezer] import: $e');
      throw const ImportFileException(
          'Deezer ne répond pas. Réessaie dans un instant.');
    }
  }

  Future<Map<String, dynamic>> _get(String path,
      [Map<String, String>? query]) async {
    for (var attempt = 0;; attempt++) {
      final response = await _client
          .get(Uri.https('api.deezer.com', path, query))
          .timeout(_timeout);
      final json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final error = json['error'];
      if (error is! Map) return json;
      // Code 4 : trop de requetes, passe en quelques secondes.
      if (error['code'] == 4 && attempt < 3) {
        await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
        continue;
      }
      throw const ImportFileException(
          "Playlist introuvable. Vérifie sur Deezer qu'elle est publique.");
    }
  }

  Future<ImportedList> _readPlaylist(String id) async {
    final info = await _get('/playlist/$id');
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = await _get('/playlist/$id/tracks',
          {'index': '${rows.length}', 'limit': '$_pageSize'});
      final data = (page['data'] as List? ?? const [])
          .whereType<Map>()
          .map(Map<String, dynamic>.from);
      rows.addAll(data);
      if (data.isEmpty || page['next'] == null) break;
    }
    final isLikes = info['is_loved_track'] == true;
    if (isLikes) {
      // Les plus recents d'abord, comme la page « Titres likes ».
      int added(Map<String, dynamic> t) => (t['time_add'] as num? ?? 0).toInt();
      rows.sort((a, b) => added(b).compareTo(added(a)));
    }
    return ImportedList(
      name: (info['title'] ?? 'Playlist Deezer').toString(),
      isLikes: isLikes,
      tracks: [
        for (final t in rows)
          {
            'title': (t['title'] ?? '').toString(),
            'artist': ((t['artist'] as Map?)?['name'] ?? '').toString(),
            'album': ((t['album'] as Map?)?['title'] ?? '').toString(),
            'dateAdded': '',
          },
      ],
    );
  }
}
