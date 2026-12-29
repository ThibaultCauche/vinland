import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vinland/data/subsonic/subsonic_client.dart';
import 'package:vinland/domain/missing_tracks.dart';
import 'package:vinland/domain/offline_playback.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/services/music_service.dart';
import 'package:vinland/services/navidrome_service.dart';
import 'package:vinland/services/profile_mirror.dart';

import '../subsonic/fake_subsonic_server.dart';

/// Import d'un compte (Spotify...) : playlists et likes arrivent sur le NAS
/// dans l'ordre d'origine, et les titres manquants suivent le compte.
void main() {
  late List<Directory> dirs;

  // Etat du faux NAS.
  late int songCount;
  late List<String> starred;
  late int starCalls;
  late Map<String, Map<String, Object?>> playlists;
  late bool refusePlaylistEdits;

  http.Response handle(http.Request request) {
    final endpoint = request.url.pathSegments.last;
    final params = {
      ...request.url.queryParametersAll,
      if (request.method == 'POST')
        ...Uri(query: request.body).queryParametersAll,
    };
    String? one(String key) => params[key]?.first;
    Map<String, Object?> meta(MapEntry<String, Map<String, Object?>> e) => {
          'id': e.key,
          'name': e.value['name'],
          'comment': e.value['comment'],
          'owner': 'thibault',
          'public': false,
        };
    List<Map<String, Object?>> songs(List<String> ids) => [
          for (final id in ids)
            fakeSongs(1, from: int.parse(id.substring(3))).single
        ];

    switch (endpoint) {
      case 'ping.view':
        return http.Response(fixture('ping_ok'), 200);
      case 'search3.view':
        final offset = int.parse(one('songOffset') ?? '0');
        return http.Response(
            okResponse({
              'searchResult3': {
                'song': offset == 0 ? fakeSongs(songCount) : <Object>[]
              }
            }),
            200);
      case 'getStarred2.view':
        return http.Response(
            okResponse({
              'starred2': {
                'song': [
                  for (final s in songs(starred))
                    {...s, 'starred': '2026-12-29T10:00:00Z'}
                ]
              }
            }),
            200);
      case 'star.view':
        starCalls++;
        starred.addAll(params['id'] ?? const []);
      case 'getAlbumList2.view':
        return http.Response(
            okResponse({
              'albumList2': {'album': <Object>[]}
            }),
            200);
      case 'getPlaylists.view':
        return http.Response(
            okResponse({
              'playlists': {'playlist': playlists.entries.map(meta).toList()}
            }),
            200);
      case 'createPlaylist.view':
        final id = 'pl-${playlists.length}';
        playlists[id] = {'name': one('name'), 'songs': <String>[]};
        return http.Response(
            okResponse({'playlist': meta(MapEntry(id, playlists[id]!))}), 200);
      case 'getPlaylist.view':
        final entry = playlists[one('id')]!;
        return http.Response(
            okResponse({
              'playlist': {'entry': songs(entry['songs']! as List<String>)}
            }),
            200);
      case 'updatePlaylist.view':
        final entry = playlists[one('playlistId')]!;
        if (one('comment') != null) entry['comment'] = one('comment');
        final adds = params['songIdToAdd'];
        if (adds != null || params['songIndexToRemove'] != null) {
          if (refusePlaylistEdits) return http.Response('non', 500);
          entry['songs'] = [...?adds];
        }
      case 'deletePlaylist.view':
        playlists.remove(one('id'));
    }
    return http.Response(okResponse(), 200);
  }

  /// Un appareil de plus sur le meme compte (son propre dossier).
  Future<MusicService> device() async {
    final navidrome = NavidromeService.withClient(SubsonicClient(
      httpClient: MockClient((r) async => handle(r)),
      maxRetries: 0,
      sleep: (_) async {},
    ));
    navidrome.debugSetCredentials('https://nas.example', 'thibault', 'mdp');
    expect(await navidrome.authenticate(), isTrue);
    final dir = await Directory.systemTemp.createTemp('vinland_import_');
    dirs.add(dir);
    final music = MusicService(navidrome, storageRoot: () async => dir)
      ..profileMirror = NavidromeProfileMirror(navidrome, labels: const {});
    music.setCurrentUser('u1');
    await music.initialize();
    expect(await music.syncWithNavidrome(), isTrue);
    return music;
  }

  setUp(() {
    dirs = [];
    songCount = 6;
    starred = [];
    starCalls = 0;
    playlists = {};
    refusePlaylistEdits = false;
  });
  tearDown(() async {
    for (final d in dirs) {
      await d.delete(recursive: true);
    }
  });

  /// Titre [i] de l'export : sur le NAS si i < 6.
  (Map<String, String>, Track?) row(MusicService music, int i) => (
        {'title': 'Titre $i', 'artist': 'Artiste ${i % 7}', 'album': ''},
        music.allTracks.where((t) => t.id == 'navidrome_tr-$i').firstOrNull,
      );

  MatchedList list(MusicService music, String name, List<int> rows,
          {bool isLikes = false}) =>
      (
        name: name,
        isLikes: isLikes,
        tracks: [for (final i in rows) row(music, i)],
      );

  Map<String, Object?> serverPlaylist(String name) =>
      playlists.values.singleWhere((p) => p['name'] == name);

  test('les likes gardent l\'ordre de l\'export et partent en une fois',
      () async {
    final music = await device();
    final summary = await music.importLibrary([
      list(music, 'Titres likés', [4, 1, 8, 5], isLikes: true)
    ]);
    expect(summary, (liked: 3, playlists: 0, missing: 1));
    expect(music.likedTracks.map((t) => t.id),
        ['navidrome_tr-4', 'navidrome_tr-1', 'navidrome_tr-5']);
    expect(starred, unorderedEquals(['tr-4', 'tr-1', 'tr-5']));
    expect(starCalls, 1);
    expect(music.likeSyncState.pending, isEmpty);
  });

  test('une playlist garde nom et ordre ; relancer l\'import ne double rien',
      () async {
    final music = await device();
    final import = [
      list(music, 'Road trip', [3, 9, 0, 3, 5])
    ];
    await music.importLibrary(import);
    await music.importLibrary(import);
    expect(serverPlaylist('Road trip')['songs'], ['tr-3', 'tr-0', 'tr-5']);
    expect(music.playlists.where((p) => p.name == 'Road trip'), hasLength(1));
    expect(music.missingTracks, hasLength(1));
    expect(music.likedTracks, isEmpty);
  });

  test('un titre manquant arrive sur le NAS prend sa place dans la playlist',
      () async {
    final music = await device();
    await music.importLibrary([
      list(music, 'Road trip', [3, 8, 0, 9, 5])
    ]);
    songCount = 10;
    expect(await music.syncWithNavidrome(), isTrue);
    expect(await music.adoptFoundMissingTracks(), 2);
    final playlist = music.playlists.singleWhere((p) => p.name == 'Road trip');
    expect(playlist.trackIds, [
      for (final i in [3, 8, 0, 9, 5]) 'navidrome_tr-$i'
    ]);
    expect(music.missingTracks, isEmpty);
    expect(music.likedTracks, isEmpty,
        reason: 'il venait d\'une playlist, pas des likes');
  });

  test('les titres manquants se retrouvent sur un autre appareil', () async {
    final phone = await device();
    await phone.importLibrary([
      list(phone, 'Road trip', [3, 8, 0])
    ]);
    await phone.syncMissingTracks();

    final pc = await device();
    await pc.syncMissingTracks();
    final playlist = pc.playlists.singleWhere((p) => p.name == 'Road trip');
    final shown = playlistWithMissing(
        playlist,
        [
          for (final id in playlist.trackIds)
            pc.allTracks.firstWhere((t) => t.id == id)
        ],
        pc.missingTracks);
    expect(shown.map((t) => t.title), ['Titre 3', 'Titre 8', 'Titre 0']);

    // « Effacer » sur le PC vaut aussi pour le telephone.
    pc.clearMissingTracks();
    await pc.syncMissingTracks();
    await phone.syncMissingTracks();
    expect(phone.missingTracks, isEmpty);
  });

  test('deux appareils deja remplis avant la mise a jour : rien n\'est perdu',
      () async {
    MissingTrack old(String title) =>
        {'title': title, 'artist': 'A', 'album': ''};
    final phone = await device();
    phone.addMissingTracks([old('telephone')]);
    await phone.syncMissingTracks();
    final pc = await device();
    // Comme une liste d'avant la mise a jour : jamais comparee au compte.
    await pc.syncMissingTracks();
    pc.addMissingTracks([old('pc')]);
    await pc.syncMissingTracks();
    await phone.syncMissingTracks();
    expect(phone.missingTracks.map((m) => m['title']), ['telephone', 'pc']);
  });

  test('NAS qui refuse le contenu : la playlist n\'est pas perdue', () async {
    final music = await device();
    refusePlaylistEdits = true;
    await music.importLibrary([
      list(music, 'Road trip', [3, 0])
    ]);
    refusePlaylistEdits = false;
    expect(await music.syncWithNavidrome(), isTrue);
    expect(music.playlists.singleWhere((p) => p.name == 'Road trip').trackIds,
        ['navidrome_tr-3', 'navidrome_tr-0']);
    expect(serverPlaylist('Road trip')['songs'], ['tr-3', 'tr-0']);
  });

  group('super-likes', () {
    List<String> supers(MusicService m) =>
        m.superLikedTracks.map((t) => t.id).toList()..sort();

    test('un super-like se retrouve sur un autre appareil', () async {
      final phone = await device();
      await phone.toggleSuperLike('navidrome_tr-2');
      await phone.syncSuperLikes();

      final pc = await device();
      await pc.syncSuperLikes();
      expect(supers(pc), ['navidrome_tr-2']);
      expect(starred, ['tr-2'], reason: 'un super-like est aussi un like');

      // Retire sur le PC : le telephone le perd et saura l'enlever de ses
      // telechargements.
      await pc.toggleSuperLike('navidrome_tr-2');
      await pc.syncSuperLikes();
      await phone.syncSuperLikes();
      expect(supers(phone), isEmpty);
      expect(phone.droppedSuperLikes, {'navidrome_tr-2'});
      expect(phone.likedTracks, hasLength(1), reason: 'le like reste');
    });

    test('deux appareils en meme temps : aucun super-like perdu', () async {
      final phone = await device();
      final pc = await device();
      await phone.toggleSuperLike('navidrome_tr-1');
      await pc.toggleSuperLike('navidrome_tr-3');
      await phone.syncSuperLikes();
      await pc.syncSuperLikes();
      await phone.lightSync();
      await phone.syncSuperLikes();
      expect(supers(phone), ['navidrome_tr-1', 'navidrome_tr-3']);
    });

    test('ne plus liker un titre retire aussi son super-like', () async {
      final phone = await device();
      await phone.toggleSuperLike('navidrome_tr-1');
      await phone.syncSuperLikes();
      await phone.toggleLike('navidrome_tr-1');
      await phone.syncSuperLikes();
      await phone.toggleLike('navidrome_tr-1');
      await phone.syncSuperLikes();
      expect(phone.likedTracks, hasLength(1));
      expect(supers(phone), isEmpty);
    });

    test('gardes sur le telephone par defaut, pas sur PC', () async {
      final music = await device();
      const key = OfflineCollection.superLiked;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(music.isOfflineCollection(key), isTrue);
      expect(music.offlineCollections, contains(key));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(music.isOfflineCollection(key), isFalse);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await music.removeAllDownloads();
      expect(music.isOfflineCollection(key), isFalse,
          reason: '« Tout supprimer » ne doit pas tout retelecharger');
    });
  });
}
