import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vinland/services/deezer_playlist_import.dart';
import 'package:vinland/services/streaming_import_service.dart';

void main() {
  http.Response json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  Map<String, Object> song(int i) => {
        'title': 'Titre $i',
        'artist': {'name': 'Artiste'},
        'album': {'title': 'Album'},
        'time_add': i,
      };

  test('lien court partage par l\'app, playlist sur plusieurs pages', () async {
    final importer = DeezerPlaylistImport(client: MockClient((r) async {
      if (r.url.host == 'link.deezer.com') {
        return http.Response('', 302, headers: {
          'location': 'https://www.deezer.com/fr/playlist/42?utm_source=x'
        });
      }
      expect(r.url.host, 'api.deezer.com');
      if (r.url.path == '/playlist/42') {
        return json({'title': 'Soirée', 'is_loved_track': false});
      }
      final index = int.parse(r.url.queryParameters['index']!);
      return json({
        'data': [for (var i = index; i < 250 && i < index + 200; i++) song(i)],
        if (index == 0) 'next': 'https://api.deezer.com/...',
      });
    }));
    final list =
        await importer.read('Écoute ça : https://link.deezer.com/s/abc');
    expect(list.name, 'Soirée');
    expect(list.isLikes, isFalse);
    expect(list.tracks, hasLength(250));
    expect(list.tracks.last['title'], 'Titre 249');
  });

  test('« Coups de coeur » devient les titres likes, recents d\'abord',
      () async {
    final importer = DeezerPlaylistImport(
        client: MockClient((r) async => r.url.path.endsWith('/tracks')
            ? json({
                'data': [song(1), song(2)]
              })
            : json({'title': 'Loved Tracks', 'is_loved_track': true})));
    final list = await importer.read('https://www.deezer.com/fr/playlist/7');
    expect(list.isLikes, isTrue);
    expect(list.tracks.first['title'], 'Titre 2');
  });

  test('playlist privee, lien d\'album ou autre site : message clair',
      () async {
    final importer = DeezerPlaylistImport(
        client: MockClient((r) async => r.url.host == 'api.deezer.com'
            ? json({
                'error': {'code': 800, 'message': 'no data'}
              })
            : http.Response('', 200)));
    for (final link in [
      'https://www.deezer.com/fr/playlist/7',
      'https://www.deezer.com/fr/album/7',
      'https://exemple.com/playlist/7',
    ]) {
      await expectLater(
          importer.read(link), throwsA(isA<ImportFileException>()));
    }
  });

  test('une redirection hors de Deezer n\'est pas suivie', () async {
    final importer = DeezerPlaylistImport(client: MockClient((r) async {
      expect(r.url.host, 'link.deezer.com');
      return http.Response('', 302,
          headers: {'location': 'https://exemple.com/playlist/1'});
    }));
    await expectLater(importer.read('https://link.deezer.com/s/abc'),
        throwsA(isA<ImportFileException>()));
  });
}
