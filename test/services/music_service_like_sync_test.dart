import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vinland/data/subsonic/subsonic_client.dart';
import 'package:vinland/domain/like_sync.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/services/music_service.dart';
import 'package:vinland/services/navidrome_service.dart';

import '../subsonic/fake_subsonic_server.dart';

/// Audit de decembre 2026 : un like fait sans reseau n'arrivait jamais sur
/// le NAS, et un titre retire des likes sur un appareil restait like sur
/// les autres pour toujours.
void main() {
  late Directory dir;

  /// Faux NAS : titres likes (id Subsonic -> date du like), et coupure
  /// reseau a la demande.
  late Map<String, String> serverStarred;
  late bool offline;

  Future<NavidromeService> connectedNavidrome() async {
    final client = MockClient((request) async {
      final endpoint = request.url.pathSegments.last;
      if (offline && endpoint != 'ping.view') {
        throw const SocketException('pas de reseau');
      }
      final id = request.url.queryParameters['id'];
      switch (endpoint) {
        case 'ping.view':
          return http.Response(fixture('ping_ok'), 200);
        case 'search3.view':
          final offset =
              int.parse(request.url.queryParameters['songOffset'] ?? '0');
          return http.Response(
              okResponse({
                'searchResult3': {
                  'song': offset == 0 ? fakeSongs(5) : <Object>[]
                }
              }),
              200);
        case 'getStarred2.view':
          return http.Response(
              okResponse({
                'starred2': {
                  'song': [
                    for (final e in serverStarred.entries)
                      {
                        ...fakeSongs(5).firstWhere((s) => s['id'] == e.key),
                        'starred': e.value,
                      }
                  ]
                }
              }),
              200);
        case 'star.view':
          serverStarred[id!] = '2026-12-11T10:00:00Z';
          return http.Response(okResponse(), 200);
        case 'unstar.view':
          serverStarred.remove(id);
          return http.Response(okResponse(), 200);
        case 'getPlaylists.view':
          return http.Response(
              okResponse({
                'playlists': {'playlist': <Object>[]}
              }),
              200);
        case 'getAlbumList2.view':
          return http.Response(
              okResponse({
                'albumList2': {'album': <Object>[]}
              }),
              200);
      }
      return http.Response(okResponse(), 200);
    });
    final navidrome = NavidromeService.withClient(SubsonicClient(
      httpClient: client,
      maxRetries: 0,
      sleep: (_) async {},
    ));
    navidrome.debugSetCredentials('https://nas.example', 'thibault', 'mdp');
    expect(await navidrome.authenticate(), isTrue);
    return navidrome;
  }

  Future<MusicService> launchApp() async {
    final music =
        MusicService(await connectedNavidrome(), storageRoot: () async => dir);
    music.setCurrentUser('u1');
    await music.initialize();
    expect(await music.syncWithNavidrome(), isTrue);
    return music;
  }

  Track trackOf(MusicService music, int i) =>
      music.allTracks.firstWhere((t) => t.id == 'navidrome_tr-$i');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vinland_like_sync_');
    serverStarred = {};
    offline = false;
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('un like fait sans reseau arrive sur le NAS des que le reseau revient',
      () async {
    final music = await launchApp();
    offline = true;
    await music.toggleLike('navidrome_tr-1');
    expect(trackOf(music, 1).isLiked, isTrue);
    expect(serverStarred, isEmpty);

    offline = false;
    await music.lightSync();
    expect(serverStarred.keys, contains('tr-1'));
    expect(music.likeSyncState.pending, isEmpty);
  });

  test('un like en attente survit a un redemarrage de l app', () async {
    final first = await launchApp();
    offline = true;
    await first.toggleLike('navidrome_tr-2');

    offline = false;
    final relaunched = await launchApp();
    expect(serverStarred.keys, contains('tr-2'),
        reason: 'renvoye a la synchro du lancement');
    expect(trackOf(relaunched, 2).isLiked, isTrue);
  });

  test('un titre retire des likes sur un autre appareil est retire ici aussi',
      () async {
    serverStarred['tr-3'] = '2026-12-01T10:00:00Z';
    final music = await launchApp();
    expect(trackOf(music, 3).isLiked, isTrue);

    // Retire sur le PC.
    serverStarred.remove('tr-3');
    await music.lightSync();
    expect(trackOf(music, 3).isLiked, isFalse);
  });

  test('le retrait fait ailleurs passe aussi par la synchro complete',
      () async {
    serverStarred['tr-3'] = '2026-12-01T10:00:00Z';
    final music = await launchApp();
    serverStarred.remove('tr-3');
    expect(await music.syncWithNavidrome(), isTrue);
    expect(trackOf(music, 3).isLiked, isFalse);
  });

  test('NAS injoignable pendant la synchro : aucun like n est retire',
      () async {
    serverStarred['tr-3'] = '2026-12-01T10:00:00Z';
    final music = await launchApp();
    offline = true;
    await music.lightSync();
    expect(trackOf(music, 3).isLiked, isTrue);
  });

  test('un retrait fait ici sans reseau n est pas annule par la synchro',
      () async {
    serverStarred['tr-4'] = '2026-12-01T10:00:00Z';
    final music = await launchApp();
    offline = true;
    await music.toggleLike('navidrome_tr-4');
    expect(trackOf(music, 4).isLiked, isFalse);

    offline = false;
    await music.lightSync();
    expect(trackOf(music, 4).isLiked, isFalse);
    expect(serverStarred.keys, isNot(contains('tr-4')));
  });

  group('applyServerLikeChanges', () {
    Track track(String id, {bool liked = false}) => Track(
          id: id,
          title: id,
          artist: 'a',
          album: 'b',
          duration: Duration.zero,
          isLiked: liked,
        );

    test('premiere synchro : rien n est retire, faute de point de comparaison',
        () {
      final t = track('x', liked: true);
      final state = LikeSyncState();
      expect(applyServerLikeChanges([t], {}, state), isFalse);
      expect(t.isLiked, isTrue);
      expect(state.starredSnapshot, isEmpty);
    });

    test('un super-like retire ailleurs perd aussi son super-like', () {
      final t = track('x', liked: true)..superLiked = true;
      final state = LikeSyncState(starredSnapshot: {'x'});
      expect(applyServerLikeChanges([t], {}, state), isTrue);
      expect(t.isLiked, isFalse);
      expect(t.superLiked, isFalse);
    });

    test('l etat se relit tel qu il a ete enregistre', () {
      final state = LikeSyncState(
          pending: {'a': true, 'b': false}, starredSnapshot: {'c'});
      final back = LikeSyncState.fromJson(state.toJson());
      expect(back.pending, {'a': true, 'b': false});
      expect(back.starredSnapshot, {'c'});
    });
  });
}
