import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/controllers/artist_controller.dart';
import 'package:vinland/domain/artist_follow.dart';
import 'package:vinland/models/discovered_album.dart';
import 'package:vinland/models/discovered_artist.dart';
import 'package:vinland/models/discovered_track.dart';
import 'package:vinland/services/download_worker_service.dart';
import 'package:vinland/services/profile_mirror.dart';

import '../fakes/fake_artists.dart';
import '../fakes/fake_screen_deps.dart';

DiscoveredAlbum release(int id, String title,
        {String date = '2020-01-01', String type = 'album'}) =>
    DiscoveredAlbum(
        id: id,
        title: title,
        artistName: 'Sleep Token',
        releaseDate: date,
        recordType: type);

DiscoveredTrack t(int id, String title) => DiscoveredTrack(
    id: id, title: title, artistName: 'Sleep Token', albumName: 'Inconnu');

void main() {
  final now = DateTime(2026, 12, 21, 12);
  late FakeArtistLibrary library;
  late FakeArtistCatalog catalog;
  late FakeDownloadWorker worker;
  late MemoryArtistFollowStore store;
  late List<String> notices;
  late DateTime clock;

  setUp(() {
    clock = now;
    library = FakeArtistLibrary();
    catalog = FakeArtistCatalog()
      ..artists['Sleep Token'] = DiscoveredArtist(id: 7, name: 'Sleep Token')
      ..releases[7] = [
        release(1, 'Sundowning', date: '2019-11-22'),
        release(2, 'Take Me Back to Eden', date: '2023-05-19'),
      ];
    worker = FakeDownloadWorker();
    store = MemoryArtistFollowStore();
    notices = [];
  });

  Future<ArtistController> open(
      {ArtistDownloadWait? wait, ProfileMirror? mirror}) async {
    final c = ArtistController(
      mirror: mirror,
      library: library,
      catalog: catalog,
      worker: worker,
      store: store,
      wait: wait ??
          (w, id) async =>
              const DownloadJobStatus(state: DownloadJobState.done),
      clock: () => clock,
    )..onNotice = notices.add;
    await pumpEventQueue();
    return c;
  }

  group('abonnements', () {
    test('s abonner retient les sorties actuelles, sans les annoncer',
        () async {
      final c = await open();
      expect(await c.follow('Sleep Token'), isTrue);

      expect(c.isFollowing('sleep token'), isTrue);
      expect(c.followOf('Sleep Token')!.knownReleaseIds, {1, 2});
      expect(await c.checkNewReleases(force: true), 0);
      expect(c.releases, isEmpty);
      c.dispose();
    });

    test('une sortie recente apparait dans les nouvelles sorties', () async {
      final c = await open();
      await c.follow('Sleep Token');
      catalog.releases[7]!
          .add(release(3, 'Even in Arcadia', date: '2026-12-15'));

      expect(await c.checkNewReleases(force: true), 1);

      expect(c.releases.single.title, 'Even in Arcadia');
      expect(c.unseenReleaseCount, 1);
      expect(notices.single, contains('Even in Arcadia'));
      // Pas d'annonce en double a la verification suivante.
      expect(await c.checkNewReleases(force: true), 0);

      await c.markReleasesSeen();
      expect(c.unseenReleaseCount, 0);
      c.dispose();
    });

    test('un vieil album ajoute tard sur Deezer n est pas une nouveaute',
        () async {
      final c = await open();
      await c.follow('Sleep Token');
      catalog.releases[7]!.add(release(4, 'One', date: '2016-01-01'));

      expect(await c.checkNewReleases(force: true), 0);
      expect(c.followOf('Sleep Token')!.knownReleaseIds, contains(4));
      c.dispose();
    });

    test('pas plus d une verification toutes les 6 heures', () async {
      final c = await open();
      await c.follow('Sleep Token');
      await c.checkNewReleases(force: true);
      final calls = catalog.releaseCalls;

      clock = now.add(const Duration(hours: 1));
      await c.checkNewReleases();
      expect(catalog.releaseCalls, calls);

      clock = now.add(const Duration(hours: 7));
      await c.checkNewReleases();
      expect(catalog.releaseCalls, calls + 1);
      c.dispose();
    });

    test('telechargement auto : la nouvelle sortie part vers le NAS', () async {
      final c = await open();
      await c.follow('Sleep Token');
      await c.setAutoDownload('Sleep Token', true);
      catalog.releases[7]!
          .add(release(3, 'Even in Arcadia', date: '2026-12-15'));
      catalog.tracks[3] = [t(30, 'Look to Windward'), t(31, 'Emergence')];

      await c.checkNewReleases(force: true);
      await pumpEventQueue();

      expect(worker.requests, [
        'Sleep Token - Look to Windward (Even in Arcadia)',
        'Sleep Token - Emergence (Even in Arcadia)',
      ]);
      expect(c.releaseProgress(3)!.done, 2);
      c.dispose();
    });

    test('sans telechargement auto, rien ne part vers le NAS', () async {
      final c = await open();
      await c.follow('Sleep Token');
      catalog.releases[7]!
          .add(release(3, 'Even in Arcadia', date: '2026-12-15'));
      catalog.tracks[3] = [t(30, 'Look to Windward')];

      await c.checkNewReleases(force: true);
      await pumpEventQueue();

      expect(worker.requests, isEmpty);
      c.dispose();
    });

    test('les abonnements sont gardes par compte', () async {
      final c = await open();
      await c.follow('Sleep Token');
      c.dispose();

      final again = await open();
      expect(again.isFollowing('Sleep Token'), isTrue);
      again.dispose();
    });
  });

  group('meme profil sur tous les appareils', () {
    test('un abonnement pris sur le PC est retrouve sur un nouvel appareil',
        () async {
      final mirror = MemoryProfileMirror();
      final pc = await open(mirror: mirror);
      await pc.follow('Sleep Token');
      await pc.setAutoDownload('Sleep Token', true);
      pc.dispose(); // envoie ce qui attendait encore
      await pumpEventQueue();

      // Nouvel appareil : rien en local.
      store = MemoryArtistFollowStore();
      final phone = await open(mirror: mirror);
      await pumpEventQueue();

      expect(phone.isFollowing('Sleep Token'), isTrue);
      expect(phone.followOf('Sleep Token')!.autoDownload, isTrue);
      phone.dispose();
    });

    test('un desabonnement sur un autre appareil arrive au retour dans l app',
        () async {
      final mirror = MemoryProfileMirror();
      final c = await open(mirror: mirror);
      await c.follow('Sleep Token');
      c.dispose();
      await pumpEventQueue();
      final phone = await open(mirror: mirror);
      await pumpEventQueue();

      mirror.data[ArtistController.profileKey] = {
        'follows': [],
        'releases': []
      };
      await phone.pullProfile();

      expect(phone.follows, isEmpty);
      phone.dispose();
    });

    test('rien sur le serveur : les abonnements de l appareil y sont publies',
        () async {
      await store.save(
          'thibault',
          ArtistFollowData(follows: [
            FollowedArtist(deezerId: 7, name: 'Sleep Token', followedAt: now),
          ]));
      final mirror = MemoryProfileMirror();
      final c = await open(mirror: mirror);
      c.dispose();
      await pumpEventQueue();

      expect(
          (mirror.data[ArtistController.profileKey]!['follows'] as List)
              .single['name'],
          'Sleep Token');
    });
  });

  test('le miroir du profil est retrouve parmi les playlists du compte', () {
    final playlists = [
      {
        'id': '9',
        'owner': 'ami',
        'comment': '${profileMirrorTagPrefix}artists:{"x":1}'
      },
      {
        'id': '5',
        'owner': 'thibault',
        'comment': '${profileMirrorTagPrefix}podcasts:{"p":1}'
      },
      {
        'id': '3',
        'owner': 'thibault',
        'comment': '${profileMirrorTagPrefix}artists:{"follows":[]}'
      },
    ];
    final found = findProfileMirror(playlists, 'thibault', 'artists');
    expect(found!.$1, '3');
    expect(found.$2, {'follows': []});
    expect(findProfileMirror(playlists, 'ami', 'podcasts'), isNull);
  });

  group('tout telecharger', () {
    test('albums d abord, sans doublon de single, sans ce qui est deja la',
        () async {
      catalog.releases[7] = [
        release(10, 'Granite', type: 'single', date: '2023-01-01'),
        release(11, 'Take Me Back to Eden', date: '2023-05-19'),
      ];
      catalog.tracks[10] = [t(100, 'Granite')];
      catalog.tracks[11] = [
        t(110, 'Chokehold'),
        t(111, 'Granite'),
        t(112, 'Aqua Regia'),
      ];
      library.allTracks = [track('x', 'Chokehold', artist: 'Sleep Token')];
      final c = await open();

      final planned = await c.planArtistDownload('Sleep Token');

      expect(planned.map((p) => '${p.track.title} (${p.album})'), [
        'Granite (Take Me Back to Eden)',
        'Aqua Regia (Take Me Back to Eden)'
      ]);
      c.dispose();
    });

    test('un titre a la fois, avec l avancement', () async {
      final pending = <Completer<DownloadJobStatus>>[];
      final c = await open(wait: (w, id) {
        final done = Completer<DownloadJobStatus>();
        pending.add(done);
        return done.future;
      });
      c.downloadArtist('Sleep Token', [
        PlannedDownload(t(1, 'A'), 'Album'),
        PlannedDownload(t(2, 'B'), 'Album'),
      ]);
      await pumpEventQueue();
      expect(worker.requests, hasLength(1));
      expect(c.artistProgress('Sleep Token')!.total, 2);
      // La file est gardee : elle reprendra si l'app est fermee.
      expect(store.data['thibault']!.pending, hasLength(2));

      pending
          .removeAt(0)
          .complete(const DownloadJobStatus(state: DownloadJobState.done));
      await pumpEventQueue();
      expect(worker.requests, hasLength(2));
      expect(c.artistProgress('Sleep Token')!.done, 1);

      pending
          .removeAt(0)
          .complete(const DownloadJobStatus(state: DownloadJobState.failed));
      await pumpEventQueue();
      final p = c.artistProgress('Sleep Token')!;
      expect((p.done, p.failed, p.isFinished), (1, 1, true));
      expect(notices.last, contains('1 introuvable'));
      expect(store.data['thibault']!.pending, isEmpty);
      expect(library.downloaded, ['Sleep Token - A']);
      c.dispose();
    });

    test('une file interrompue reprend au lancement suivant', () async {
      await store.save(
          'thibault',
          ArtistFollowData(pending: [
            ('artist:sleep token', PlannedDownload(t(1, 'A'), 'Album')),
          ]));

      final c = await open();
      await pumpEventQueue();

      expect(worker.requests, ['Sleep Token - A (Album)']);
      c.dispose();
    });
  });

  test('section Artistes : un artiste par nom, suivis inclus', () {
    final artists = libraryArtists([
      track('1', 'A', artist: 'Sleep Token'),
      track('2', 'B', artist: 'sleep token'),
      track('3', 'C', artist: 'Bring Me The Horizon'),
    ], [
      FollowedArtist(deezerId: 7, name: 'Sleep Token', followedAt: now),
      FollowedArtist(deezerId: 8, name: 'Ghost', followedAt: now),
    ]);

    expect(artists.map((a) => '${a.name}:${a.trackCount}:${a.followed}'), [
      'Bring Me The Horizon:1:false',
      'Ghost:0:true',
      'Sleep Token:2:true',
    ]);
  });
}
