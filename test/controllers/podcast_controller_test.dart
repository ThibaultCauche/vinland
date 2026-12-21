import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/controllers/podcast_controller.dart';
import 'package:vinland/domain/podcasts.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/services/profile_mirror.dart';

import '../fakes/fake_artists.dart' show MemoryProfileMirror;

class FakePlayback extends ChangeNotifier implements PodcastPlayback {
  @override
  String? accountName = 'thibault';
  @override
  Track? currentTrack;
  @override
  bool isPlaying = false;
  @override
  Duration position = Duration.zero;

  final played = <(Track, List<Track>)>[];
  Duration? seekedTo;

  @override
  Future<void> play(Track track, List<Track> queue) async {
    played.add((track, queue));
    currentTrack = track;
    isPlaying = true;
  }

  @override
  void seek(Duration p) => seekedTo = p;

  void tick(Duration p) {
    position = p;
    notifyListeners();
  }
}

class FakeSource implements PodcastSource {
  final feeds = <String, (PodcastShow, List<PodcastEpisode>)>{};
  final downloads = <String>[];
  bool failDownloads = false;

  @override
  Future<(PodcastShow, List<PodcastEpisode>)> fetchFeed(String url) async =>
      feeds[url]!;

  @override
  Future<void> downloadFile(String url, File target,
      {void Function(double? progress)? onProgress,
      bool Function()? isCancelled}) async {
    if (failDownloads) throw const HttpException('non');
    onProgress?.call(0.5);
    await target.parent.create(recursive: true);
    await target.writeAsString('audio');
    downloads.add(url);
  }
}

class MemoryStore implements PodcastStore {
  MemoryStore(this.dir);
  final Directory dir;
  PodcastData? saved;

  @override
  Future<Directory> downloadDir() async => dir;

  @override
  Future<PodcastData> load(String account) async =>
      saved ?? const PodcastData();

  @override
  Future<void> save(String account, PodcastData data) async => saved = data;
}

PodcastEpisode ep(String guid, int day, {String feed = 'f'}) => PodcastEpisode(
      guid: guid,
      feedUrl: feed,
      title: 'Épisode $guid',
      audioUrl: 'https://cdn/$guid.mp3',
      published: DateTime.utc(2026, 12, day),
      duration: const Duration(hours: 1),
    );

void main() {
  late Directory tmp;
  late FakePlayback playback;
  late FakeSource source;
  late MemoryStore store;
  const show = PodcastShow(feedUrl: 'f', title: 'Le Tunnel');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('podcasts');
    playback = FakePlayback();
    source = FakeSource()..feeds['f'] = (show, [ep('b', 20), ep('a', 13)]);
    store = MemoryStore(tmp);
  });

  tearDown(() => tmp.delete(recursive: true));

  Future<PodcastController> open(
      {ProfileMirror? mirror, DateTime Function()? clock}) async {
    final c = PodcastController(
        playback: playback,
        source: source,
        store: store,
        mirror: mirror,
        clock: clock);
    await pumpEventQueue();
    return c;
  }

  test('s abonner charge les episodes et les garde', () async {
    final c = await open();
    await c.subscribe(show);

    expect(c.episodesOf('f').map((e) => e.guid), ['b', 'a']);
    expect(store.saved!.shows.single.title, 'Le Tunnel');
    c.dispose();
  });

  test('telecharger un episode : il se lit depuis l appareil', () async {
    final c = await open();
    await c.subscribe(show);
    final e = c.episodesOf('f').first;

    expect(await c.download(e), isTrue);

    expect(c.isDownloaded(e), isTrue);
    expect(c.trackFor(e).filePath, endsWith('.mp3'));
    expect(c.trackFor(e).filePath, startsWith(tmp.path));
    await c.deleteDownload(e);
    expect(c.isDownloaded(e), isFalse);
    expect(c.trackFor(e).filePath, 'https://cdn/b.mp3');
    c.dispose();
  });

  test('ecouter reprend la ou on s etait arrete, puis les plus anciens',
      () async {
    final c = await open();
    await c.subscribe(show);
    final e = c.episodesOf('f').first;

    await c.play(e);
    playback.tick(const Duration(minutes: 20));
    expect(c.savedPosition(e), const Duration(minutes: 20));

    playback.currentTrack = null;
    playback.tick(Duration.zero);
    await c.play(e);

    expect(playback.seekedTo, const Duration(minutes: 20));
    expect(playback.played.last.$2.map((t) => t.title),
        ['Épisode b', 'Épisode a']);
    c.dispose();
  });

  test('un episode ecoute jusqu au bout est marque ecoute', () async {
    final c = await open();
    await c.subscribe(show);
    final e = c.episodesOf('f').first;
    await c.play(e);

    playback.tick(const Duration(minutes: 59, seconds: 30));

    expect(c.isFinished(e), isTrue);
    expect(c.savedPosition(e), isNull);
    c.dispose();
  });

  test('telechargement auto des nouveaux episodes', () async {
    final c = await open();
    await c.subscribe(show);
    await c.setAutoDownload('f', true);
    await pumpEventQueue();
    expect(source.downloads, ['https://cdn/b.mp3']);

    source.feeds['f'] = (show, [ep('c', 27), ep('b', 20), ep('a', 13)]);
    await c.refresh('f');
    await pumpEventQueue();

    expect(source.downloads, ['https://cdn/b.mp3', 'https://cdn/c.mp3']);
    c.dispose();
  });

  test('se desabonner supprime les fichiers telecharges', () async {
    final c = await open();
    await c.subscribe(show);
    final e = c.episodesOf('f').first;
    await c.download(e);
    final path = c.trackFor(e).filePath!;

    await c.unsubscribe('f');

    expect(File(path).existsSync(), isFalse);
    expect(c.shows, isEmpty);
    c.dispose();
  });

  test('un echec de telechargement est signale', () async {
    final notices = <String>[];
    final c = await open()
      ..onNotice = notices.add;
    await c.subscribe(show);
    source.failDownloads = true;

    expect(await c.download(c.episodesOf('f').first), isFalse);
    expect(notices.single, contains('impossible'));
    c.dispose();
  });

  group('meme profil sur tous les appareils', () {
    test('podcasts, position et episodes ecoutes retrouves ailleurs', () async {
      final mirror = MemoryProfileMirror();
      final pc = await open(mirror: mirror);
      await pc.subscribe(show);
      final e = pc.episodesOf('f').first;
      await pc.play(e);
      playback.tick(const Duration(minutes: 20));
      await pc.markFinished(pc.episodesOf('f').last, true);
      pc.dispose();
      await pumpEventQueue();

      // Nouvel appareil : rien en local.
      store = MemoryStore(tmp);
      playback = FakePlayback();
      final phone = await open(mirror: mirror);
      await pumpEventQueue();

      expect(phone.shows.single.title, 'Le Tunnel');
      expect(phone.episodesOf('f'), hasLength(2));
      expect(phone.savedPosition(e), const Duration(minutes: 20));
      expect(phone.isFinished(phone.episodesOf('f').last), isTrue);
      phone.dispose();
    });

    test('la position la plus recente gagne', () async {
      final now = DateTime(2026, 12, 21, 12);
      final mirror = MemoryProfileMirror();
      final c = await open(mirror: mirror, clock: () => now);
      await c.subscribe(show);
      final e = c.episodesOf('f').first;
      await c.play(e);
      playback.tick(const Duration(minutes: 5));

      // Un autre appareil a ecoute plus loin, plus tard.
      final later = now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
      mirror.data[PodcastController.profileKey] = {
        'shows': [show.toJson()],
        'positions': {
          e.key: [1800, later]
        },
        'finished': [],
      };
      await c.pullProfile();
      expect(c.savedPosition(e), const Duration(minutes: 30));

      // Une position plus ancienne ne l'ecrase pas.
      mirror.data[PodcastController.profileKey]!['positions'] = {
        e.key: [
          60,
          now.subtract(const Duration(days: 1)).millisecondsSinceEpoch
        ]
      };
      await c.pullProfile();
      expect(c.savedPosition(e), const Duration(minutes: 30));
      c.dispose();
    });

    test('desabonne sur un autre appareil : fichiers supprimes ici aussi',
        () async {
      final mirror = MemoryProfileMirror();
      final c = await open(mirror: mirror);
      await c.subscribe(show);
      final e = c.episodesOf('f').first;
      await c.download(e);
      final path = c.trackFor(e).filePath!;

      mirror.data[PodcastController.profileKey] = {
        'shows': [],
        'positions': {},
        'finished': []
      };
      await c.pullProfile();

      expect(c.shows, isEmpty);
      expect(File(path).existsSync(), isFalse);
      c.dispose();
    });
  });
}
