import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/controllers/tiktok_share_controller.dart';
import 'package:vinland/domain/tiktok_share.dart';
import 'package:vinland/services/download_worker_service.dart';
import 'package:vinland/services/tiktok/tiktok_video.dart';
import 'package:vinland/services/tiktok/web_audio_link.dart';

import '../fakes/fake_screen_deps.dart';

class _FakeLibrary extends ChangeNotifier implements TikTokLibrary {
  bool ready = true;
  String? account = 'thibault';

  /// 'artiste|titre' -> id
  final owned = <String, String>{};
  final liked = <String>{};
  final arrivesAfterDownload = <String, String>{};

  @override
  bool get isReady => ready;

  @override
  String? get accountName => account;

  @override
  Future<String?> findTrack(String artist, String title) async =>
      owned['$artist|$title'];

  @override
  Future<void> ensureLiked(String trackId) async => liked.add(trackId);

  @override
  Future<String?> adoptDownloadedTrack(String artist, String title) async {
    final id = arrivesAfterDownload['$artist|$title'];
    if (id != null) owned['$artist|$title'] = id;
    return id;
  }
}

class _MemoryStore implements TikTokShareStore {
  final saved = <String, List<Map<String, dynamic>>>{};

  @override
  Future<List<TikTokShare>> load(String account) async => (saved[account] ?? [])
      .map(TikTokShare.fromJson)
      .whereType<TikTokShare>()
      .toList();

  @override
  Future<void> save(String account, List<TikTokShare> shares) async {
    saved[account] = shares.map((s) => s.toJson()).toList();
  }
}

const _link = 'Regarde ! https://vm.tiktok.com/ZMabc/';

void main() {
  late _FakeLibrary library;
  late _MemoryStore store;
  late FakeDownloadWorker worker;
  late ManualWait wait;
  late Map<String, TikTokVideoInfo?> videos;
  late Map<String, TikTokCandidate?> deezer;
  late List<String> notices;
  late Map<String, TikTokCandidate> byCaption;
  late Map<String, WebAudioInfo> webs;

  TikTokShareController build() {
    final c = TikTokShareController(
      library: library,
      lookup: (url) async => videos[url.toString()],
      searchCandidate: (artist, title) async => deezer['$artist|$title'],
      searchFromCaption: (artists, caption) async {
        for (final a in artists) {
          final found = byCaption[a];
          if (found != null) return found;
        }
        return null;
      },
      worker: worker,
      store: store,
      wait: wait.call,
      webLookup: (url) async => webs[url.toString()],
    )..onNotice = notices.add;
    addTearDown(c.dispose);
    return c;
  }

  Future<void> settle() => pumpEventQueue();

  setUp(() {
    library = _FakeLibrary();
    store = _MemoryStore();
    worker = FakeDownloadWorker();
    wait = ManualWait();
    notices = [];
    videos = {
      'https://vm.tiktok.com/ZMabc/': const TikTokVideoInfo(
        caption: 'trop bien',
        author: 'dj',
        musicTitle: 'Blinding Lights',
        musicArtist: 'The Weeknd',
      ),
    };
    deezer = {};
    byCaption = {};
    webs = {
      'https://www.youtube.com/watch?v=abcdefghijk': const WebAudioInfo(
        url: 'https://www.youtube.com/watch?v=abcdefghijk',
        source: WebAudioSource.youtube,
        title: 'Nuit blanche',
        artist: 'Petit Groupe',
        channel: 'Petit Groupe',
        thumbnailUrl: 'https://i.ytimg.com/vi/abcdefghijk/hq.jpg',
      ),
    };
  });

  test('morceau deja dans la bibliotheque : like direct, rien a telecharger',
      () async {
    library.owned['The Weeknd|Blinding Lights'] = 't1';
    final c = build();
    await settle();

    expect(await c.addFromText(_link), isTrue);
    await settle();

    final share = c.shares.single;
    expect(share.status, TikTokShareStatus.liked);
    expect(share.trackId, 't1');
    expect(library.liked, {'t1'});
    expect(worker.requests, isEmpty);
    expect(notices.single, contains('Blinding Lights'));
  });

  test('absent : proposition a valider, aucun telechargement sans accord',
      () async {
    deezer['The Weeknd|Blinding Lights'] = const TikTokCandidate(
        title: 'Blinding Lights', artist: 'The Weeknd', album: 'After Hours');
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();

    final share = c.shares.single;
    expect(share.status, TikTokShareStatus.toConfirm);
    expect(share.candidate!.album, 'After Hours');
    expect(worker.requests, isEmpty);
    expect(c.pendingActionCount, 1);

    library.arrivesAfterDownload['The Weeknd|Blinding Lights'] = 't9';
    unawaited(c.confirm(share.id));
    await settle();
    expect(share.status, TikTokShareStatus.downloading);
    expect(
        worker.requests.single, 'The Weeknd - Blinding Lights (After Hours)');

    wait.finish(DownloadJobState.done);
    await settle();
    expect(share.status, TikTokShareStatus.liked);
    expect(library.liked, {'t9'});
    expect(c.pendingActionCount, 0);
  });

  test('Deezer nomme le morceau autrement et on l\'a deja sous ce nom',
      () async {
    deezer['The Weeknd|Blinding Lights'] =
        const TikTokCandidate(title: 'Blinding Lights (Remix)', artist: 'X');
    library.owned['X|Blinding Lights (Remix)'] = 't2';
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.liked);
    expect(library.liked, {'t2'});
  });

  test('son original : a completer, puis correction a la main', () async {
    videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
      caption: 'sped up',
      musicTitle: 'son original - dj',
      musicArtist: 'dj',
      isOriginalSound: true,
    );
    library.owned['Daft Punk|One More Time'] = 't3';
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();

    final share = c.shares.single;
    expect(share.status, TikTokShareStatus.needsInfo);
    expect(share.message, contains('Son original'));

    await c.correct(share.id, artist: ' Daft Punk ', title: 'One More Time');
    await settle();
    expect(share.status, TikTokShareStatus.liked);
    expect(library.liked, {'t3'});
  });

  test('video illisible : echec, et reessayer relit la video', () async {
    videos.clear();
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.failed);

    videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        musicTitle: 'Blinding Lights', musicArtist: 'The Weeknd');
    library.owned['The Weeknd|Blinding Lights'] = 't1';
    await c.retry(c.shares.single.id);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.liked);
  });

  test('telechargement en echec : message et possibilite de reessayer',
      () async {
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    final share = c.shares.single;
    // Pas de proposition Deezer : on propose les noms TikTok tels quels.
    expect(share.candidate!.title, 'Blinding Lights');
    expect(share.message, contains('Deezer'));

    unawaited(c.confirm(share.id));
    await settle();
    wait.finish(DownloadJobState.failed);
    await settle();
    expect(share.status, TikTokShareStatus.failed);
    expect(share.jobId, isNull);
  });

  test('le meme lien partage deux fois ne cree qu\'une entree', () async {
    library.owned['The Weeknd|Blinding Lights'] = 't1';
    final c = build();
    await settle();
    await c.addFromText(_link);
    await c.addFromText('https://vm.tiktok.com/ZMabc/');
    await settle();
    expect(c.shares, hasLength(1));
    expect(notices, contains(contains('déjà')));
  });

  test('texte sans lien TikTok refuse', () async {
    final c = build();
    await settle();
    expect(await c.addFromText('https://youtube.com/x'), isFalse);
    expect(c.shares, isEmpty);
  });

  test('partage recu avant la connexion : traite une fois pret', () async {
    library
      ..account = null
      ..ready = false
      ..owned['The Weeknd|Blinding Lights'] = 't1';
    final c = build();
    await c.addFromText(_link);
    await settle();
    expect(c.shares, isEmpty);

    library.account = 'thibault';
    library.notifyListeners();
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.analyzing);

    library.ready = true;
    library.notifyListeners();
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.liked);
  });

  test('sauvegarde par compte, telechargement repris apres relance', () async {
    deezer['The Weeknd|Blinding Lights'] =
        const TikTokCandidate(title: 'Blinding Lights', artist: 'The Weeknd');
    final first = build();
    await settle();
    await first.addFromText(_link);
    await settle();
    unawaited(first.confirm(first.shares.single.id));
    await settle();
    expect(store.saved['thibault']!.single['status'], 'downloading');
    expect(store.saved['thibault']!.single['jobId'], 'job-1');

    // L'app est fermee pendant le telechargement puis relancee.
    final restarted = build();
    await settle();
    expect(restarted.shares.single.status, TikTokShareStatus.downloading);
    library.arrivesAfterDownload['The Weeknd|Blinding Lights'] = 't7';
    // Deux attentes : celle de la premiere instance et celle reprise.
    wait.finish(DownloadJobState.done);
    wait.finish(DownloadJobState.done);
    await settle();
    expect(restarted.shares.single.status, TikTokShareStatus.liked);
    expect(store.saved['thibault']!.single['trackId'], 't7');
  });

  test('retirer une video de la liste', () async {
    library.owned['The Weeknd|Blinding Lights'] = 't1';
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    await c.remove(c.shares.single.id);
    expect(c.shares, isEmpty);
    expect(store.saved['thibault'], isEmpty);
  });

  test('a completer : « Relire la video » relit la page depuis le debut',
      () async {
    videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        caption: 'x', musicTitle: 'son original - dj', isOriginalSound: true);
    library.owned['The Weeknd|Blinding Lights'] = 't1';
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.needsInfo);

    videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        musicTitle: 'Blinding Lights', musicArtist: 'The Weeknd');
    await c.retry(c.shares.single.id);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.liked);
  });

  test('titre connu sans artiste : message adapte', () async {
    videos['https://vm.tiktok.com/ZMabc/'] =
        const TikTokVideoInfo(musicTitle: 'What the Hell');
    final c = build();
    await settle();
    await c.addFromText(_link);
    await settle();
    expect(c.shares.single.status, TikTokShareStatus.needsInfo);
    expect(c.shares.single.message, contains('artiste'));
  });

  group('createur qui presente son propre morceau', () {
    const kandelan = TikTokCandidate(title: 'Kandelan', artist: 'Lucid Monday');
    const tropTard = TikTokCandidate(title: 'Trop tard', artist: 'Vink');

    setUp(() {
      videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        caption: 'Mon nouveau single Trop tard est dispo 🔥',
        author: 'vink_officiel',
        authorNickname: 'Vink',
        musicTitle: 'Kandelan',
        musicArtist: 'Lucid Monday',
        recognizedByTikTok: true,
      );
      deezer['Lucid Monday|Kandelan'] = kandelan;
      byCaption['Vink'] = tropTard;
    });

    test('la legende passe en premier, le son TikTok en second', () async {
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();

      final share = c.shares.single;
      expect(share.status, TikTokShareStatus.toConfirm);
      expect(share.candidate!.title, 'Trop tard');
      expect(share.alternative!.title, 'Kandelan');
      expect(worker.requests, isEmpty);

      await c.swapCandidate(share.id);
      expect(share.candidate!.title, 'Kandelan');
      expect(share.alternative!.title, 'Trop tard');
    });

    test('jamais de like du son devine par TikTok avant la legende', () async {
      library.owned['Lucid Monday|Kandelan'] = 'k1';
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      expect(library.liked, isEmpty);
      expect(c.shares.single.status, TikTokShareStatus.toConfirm);
    });

    test('morceau de la legende deja possede : like direct', () async {
      library.owned['Vink|Trop tard'] = 'v1';
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      expect(c.shares.single.status, TikTokShareStatus.liked);
      expect(library.liked, {'v1'});
    });

    test('legende sans annonce : le son TikTok reste en premier', () async {
      videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        caption: 'Trop tard pour regretter',
        authorNickname: 'Vink',
        musicTitle: 'Kandelan',
        musicArtist: 'Lucid Monday',
        recognizedByTikTok: true,
      );
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      final share = c.shares.single;
      expect(share.candidate!.title, 'Kandelan');
      expect(share.alternative!.title, 'Trop tard');
      expect(share.message, contains('deviné par TikTok'));
    });

    test('choisir l autre proposition deja possedee la like', () async {
      videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
        caption: 'Trop tard pour regretter',
        authorNickname: 'Vink',
        musicTitle: 'Kandelan',
        musicArtist: 'Lucid Monday',
      );
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      library.owned['Vink|Trop tard'] = 'v1';
      await c.swapCandidate(c.shares.single.id);
      expect(c.shares.single.status, TikTokShareStatus.liked);
    });
  });

  group('morceau choisi dans la recherche (commentaire colle)', () {
    setUp(() {
      videos['https://vm.tiktok.com/ZMabc/'] = const TikTokVideoInfo(
          caption: 'x', musicTitle: 'son original - dj', isOriginalSound: true);
    });

    test('deja dans la bibliotheque : like direct', () async {
      library.owned['Vink|Trop tard'] = 'v1';
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      await c.chooseCandidate(c.shares.single.id,
          const TikTokCandidate(title: 'Trop tard', artist: 'Vink'));
      expect(c.shares.single.status, TikTokShareStatus.liked);
      expect(library.liked, {'v1'});
      expect(c.shares.single.musicTitle, 'Trop tard');
    });

    test('absent : a valider, rien de telecharge', () async {
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      await c.chooseCandidate(c.shares.single.id,
          const TikTokCandidate(title: 'Trop tard', artist: 'Vink'));
      expect(c.shares.single.status, TikTokShareStatus.toConfirm);
      expect(c.shares.single.candidate!.artist, 'Vink');
      expect(worker.requests, isEmpty);
    });
  });

  group('liens YouTube / SoundCloud', () {
    const yt = 'https://youtu.be/abcdefghijk?si=xyz';
    const ytNormal = 'https://www.youtube.com/watch?v=abcdefghijk';

    test('lien partage : proposition a valider, telechargee depuis le lien',
        () async {
      final c = build();
      await settle();
      expect(await c.addFromText(yt), isTrue);
      await settle();

      final share = c.shares.single;
      expect(share.url, ytNormal);
      expect(share.status, TikTokShareStatus.toConfirm);
      expect(share.candidate!.title, 'Nuit blanche');
      expect(share.candidate!.sourceUrl, ytNormal);
      expect(worker.requests, isEmpty);

      unawaited(c.confirm(share.id));
      await settle();
      expect(
          worker.requests.single, 'Petit Groupe - Nuit blanche (sans album)');
      expect(worker.urls.single, ytNormal);
    });

    test('deja dans la bibliotheque : like direct', () async {
      library.owned['Petit Groupe|Nuit blanche'] = 't9';
      final c = build();
      await settle();
      await c.addFromText(yt);
      await settle();
      expect(c.shares.single.status, TikTokShareStatus.liked);
      expect(library.liked, {'t9'});
    });

    test('correction du titre : garde le lien', () async {
      final c = build();
      await settle();
      await c.addFromText(yt);
      await settle();
      final id = c.shares.single.id;
      await c.correct(id, artist: 'Petit Groupe', title: 'Nuit Blanche (live)');
      await settle();
      final share = c.byId(id)!;
      expect(share.status, TikTokShareStatus.toConfirm);
      expect(share.candidate!.title, 'Nuit Blanche (live)');
      expect(share.candidate!.sourceUrl, ytNormal);
    });

    test('lien colle dans « Corriger » d\'une video TikTok', () async {
      final c = build();
      await settle();
      await c.addFromText(_link);
      await settle();
      final id = c.shares.single.id;

      final choice = await c.candidateFromLink('regarde $yt');
      expect(choice!.sourceUrl, ytNormal);
      await c.chooseCandidate(id, choice);
      unawaited(c.confirm(id));
      await settle();
      expect(worker.urls.single, ytNormal);

      // Une correction a la main ensuite garde le lien.
      wait.finish(DownloadJobState.failed);
      await settle();
      await c.correct(id, artist: 'Autre', title: 'Nom');
      await settle();
      expect(c.byId(id)!.candidate!.sourceUrl, ytNormal);
    });

    test('lien illisible : echec explique', () async {
      final c = build();
      await settle();
      await c.addFromText('https://soundcloud.com/inconnu/son');
      await settle();
      final share = c.shares.single;
      expect(share.status, TikTokShareStatus.failed);
      expect(share.message, contains('lien'));
    });

    test('texte sans lien reconnu : refuse', () async {
      final c = build();
      await settle();
      expect(await c.addFromText('https://example.com/x'), isFalse);
    });
  });
}
