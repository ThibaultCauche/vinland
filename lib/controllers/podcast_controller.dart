import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/podcasts.dart';
import '../models/track.dart';
import '../services/profile_mirror.dart';

/// Ce dont les podcasts ont besoin du lecteur et du compte (AppState en
/// vrai, un faux dans les tests).
abstract class PodcastPlayback implements Listenable {
  /// Compte connecté : chaque compte a ses propres abonnements.
  String? get accountName;

  /// Titre en cours dans le lecteur.
  Track? get currentTrack;
  bool get isPlaying;
  Duration get position;

  Future<void> play(Track track, List<Track> queue);
  void seek(Duration position);
}

/// Lecture d'un flux et téléchargement d'un fichier (PodcastService en
/// vrai).
abstract class PodcastSource {
  Future<(PodcastShow, List<PodcastEpisode>)> fetchFeed(String feedUrl);
  Future<void> downloadFile(String url, File target,
      {void Function(double? progress)? onProgress,
      bool Function()? isCancelled});
}

/// Ce qui est gardé sur l'appareil pour un compte.
class PodcastData {
  final List<PodcastShow> shows;
  final Map<String, List<PodcastEpisode>> episodes;
  final Map<String, int> positions;

  /// Quand chaque position a ete notee (ms depuis 1970) : entre deux
  /// appareils, la plus recente gagne.
  final Map<String, int> positionTimes;
  final Set<String> finished;
  final Map<String, String> downloads;
  const PodcastData({
    this.shows = const [],
    this.episodes = const {},
    this.positions = const {},
    this.positionTimes = const {},
    this.finished = const {},
    this.downloads = const {},
  });
}

abstract class PodcastStore {
  Future<PodcastData> load(String account);
  Future<void> save(String account, PodcastData data);

  /// Dossier des épisodes téléchargés.
  Future<Directory> downloadDir();
}

/// Un fichier JSON par compte dans userdata/, les épisodes dans
/// podcasts/ (dossier de l'app, comme la musique hors-ligne).
class FilePodcastStore implements PodcastStore {
  FilePodcastStore({required this.userdata, required this.downloads});

  final Future<Directory> Function() userdata;
  final Future<Directory> Function() downloads;

  Future<File> _file(String account) async {
    final safe = account.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dir = await userdata();
    return File('${dir.path}${Platform.pathSeparator}podcasts_$safe.json');
  }

  @override
  Future<Directory> downloadDir() => downloads();

  @override
  Future<PodcastData> load(String account) async {
    try {
      final file = await _file(account);
      if (!await file.exists()) return const PodcastData();
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return const PodcastData();
      final episodes = <String, List<PodcastEpisode>>{};
      final rawEpisodes = json['episodes'];
      if (rawEpisodes is Map) {
        rawEpisodes.forEach((k, v) {
          if (k is String && v is List) {
            episodes[k] = [
              for (final e in v)
                if (PodcastEpisode.fromJson(e) case final ep?) ep,
            ];
          }
        });
      }
      return PodcastData(
        shows: [
          for (final s in (json['shows'] as List? ?? const []))
            if (PodcastShow.fromJson(s) case final show?) show,
        ],
        episodes: episodes,
        positions: {
          for (final e in ((json['positions'] as Map?) ?? const {}).entries)
            if (e.key is String && e.value is int)
              e.key as String: e.value as int,
        },
        positionTimes: {
          for (final e in ((json['positionTimes'] as Map?) ?? const {}).entries)
            if (e.key is String && e.value is int)
              e.key as String: e.value as int,
        },
        finished: {
          for (final f in (json['finished'] as List? ?? const []))
            if (f is String) f,
        },
        downloads: {
          for (final e in ((json['downloads'] as Map?) ?? const {}).entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
        },
      );
    } catch (e) {
      debugPrint('[Podcasts] fichier illisible: $e');
      return const PodcastData();
    }
  }

  @override
  Future<void> save(String account, PodcastData data) async {
    final file = await _file(account);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
        jsonEncode({
          'shows': data.shows.map((s) => s.toJson()).toList(),
          'episodes': {
            for (final e in data.episodes.entries)
              e.key: e.value.map((ep) => ep.toJson()).toList(),
          },
          'positions': data.positions,
          'positionTimes': data.positionTimes,
          'finished': data.finished.toList(),
          'downloads': data.downloads,
        }),
        flush: true);
    await tmp.rename(file.path);
  }
}

/// Podcasts : abonnements, épisodes, téléchargement sur l'appareil et
/// reprise là où on s'était arrêté.
///
/// Contrairement à la musique, rien ne passe par le NAS : les épisodes
/// sont lus depuis le site du podcast, ou depuis le fichier téléchargé sur
/// l'appareil pour une écoute sans réseau.
class PodcastController extends ChangeNotifier {
  PodcastController({
    required PodcastPlayback playback,
    required PodcastSource source,
    required PodcastStore store,
    this.keepEpisodes = 100,
    ProfileMirror? mirror,
    DateTime Function()? clock,
  })  : _playback = playback,
        _mirror = mirror,
        _clock = clock ?? DateTime.now,
        _writer = mirror == null
            ? null
            : DebouncedProfileWriter(mirror, profileKey,
                delay: const Duration(seconds: 30)),
        _source = source,
        _store = store {
    _playback.addListener(_onPlaybackChanged);
    _onPlaybackChanged();
    // Le lecteur ne previent pas a chaque seconde : on releve la position
    // regulierement pendant l'ecoute d'un episode.
    _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_playback.isPlaying) _trackPosition();
    });
  }

  Timer? _ticker;

  final PodcastPlayback _playback;
  final PodcastSource _source;
  final PodcastStore _store;

  /// Épisodes gardés en mémoire par podcast (les plus récents).
  final int keepEpisodes;

  /// Abonnements, positions d'écoute et épisodes écoutés gardés aussi sur
  /// le compte Navidrome : le même profil sur tous les appareils. Les
  /// fichiers téléchargés, eux, restent propres à chaque appareil.
  final ProfileMirror? _mirror;
  final DebouncedProfileWriter? _writer;
  final DateTime Function() _clock;
  static const profileKey = 'podcasts';

  /// Court message à afficher.
  void Function(String message)? onNotice;

  String? _account;
  bool _loaded = false;
  bool _disposed = false;
  List<PodcastShow> _shows = [];
  Map<String, List<PodcastEpisode>> _episodes = {};
  Map<String, int> _positions = {};
  Map<String, int> _positionTimes = {};
  Set<String> _finished = {};
  Map<String, String> _downloads = {};
  final Map<String, double?> _downloading = {};
  final Set<String> _cancelled = {};
  final Set<String> _refreshing = {};
  String? _lastTrackId;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  List<PodcastShow> get shows => List.unmodifiable(_shows);
  bool get isLoaded => _loaded;
  bool isRefreshing(String feedUrl) => _refreshing.contains(feedUrl);
  bool get isRefreshingAny => _refreshing.isNotEmpty;

  bool isSubscribed(String feedUrl) => _shows.any((s) => s.feedUrl == feedUrl);

  PodcastShow? showFor(String feedUrl) =>
      _shows.where((s) => s.feedUrl == feedUrl).firstOrNull;

  List<PodcastEpisode> episodesOf(String feedUrl) =>
      List.unmodifiable(_episodes[feedUrl] ?? const []);

  /// Derniers épisodes de tous les podcasts suivis, le plus récent d'abord.
  List<PodcastEpisode> latestEpisodes({int limit = 30}) {
    final all = [
      for (final s in _shows) ...?_episodes[s.feedUrl]?.take(10),
    ]..sort((a, b) =>
        (b.published ?? DateTime(0)).compareTo(a.published ?? DateTime(0)));
    return all.take(limit).toList();
  }

  /// Épisodes téléchargés sur l'appareil.
  List<PodcastEpisode> get downloadedEpisodes => [
        for (final list in _episodes.values)
          for (final e in list)
            if (_downloads.containsKey(e.key)) e,
      ];

  bool isDownloaded(PodcastEpisode e) => _downloads.containsKey(e.key);

  /// null : pas en cours ; sinon avancement (0 à 1, ou -1 si inconnu).
  double? downloadProgress(PodcastEpisode e) {
    if (!_downloading.containsKey(e.key)) return null;
    return _downloading[e.key] ?? -1;
  }

  Duration? savedPosition(PodcastEpisode e) {
    final s = _positions[e.key];
    return s == null ? null : Duration(seconds: s);
  }

  bool isFinished(PodcastEpisode e) => _finished.contains(e.key);

  bool isCurrent(PodcastEpisode e) => _playback.currentTrack?.id == e.trackId;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Compte, lecteur
  // ---------------------------------------------------------------------

  void _onPlaybackChanged() {
    final account = _playback.accountName;
    if (account != _account) {
      _account = account;
      _loaded = false;
      _shows = [];
      _episodes = {};
      _positions = {};
      _positionTimes = {};
      _finished = {};
      _writer?.cancel();
      _downloads = {};
      if (account != null) unawaited(_load(account));
      _changed();
    }
    _trackPosition();
  }

  /// Retient où on en est de l'épisode en cours (sauvegarde au plus toutes
  /// les 15 s, et au changement de titre).
  void _trackPosition() {
    if (!_loaded) return;
    final track = _playback.currentTrack;
    final id = track?.id;
    final episode =
        id != null && isPodcastTrackId(id) ? _episodeByTrackId(id) : null;
    if (episode != null) {
      final pos = _playback.position;
      if (pos > Duration.zero) {
        _positions[episode.key] = pos.inSeconds;
        _positionTimes[episode.key] = _clock().millisecondsSinceEpoch;
        if (isEpisodeFinished(pos, episode.duration ?? track!.duration)) {
          _finished.add(episode.key);
          _positions.remove(episode.key);
        }
      }
    }
    final changedTrack = id != _lastTrackId;
    _lastTrackId = id;
    final now = DateTime.now();
    if ((episode != null || changedTrack) &&
        (changedTrack || now.difference(_lastSave).inSeconds >= 15)) {
      _lastSave = now;
      unawaited(_save());
    }
  }

  PodcastEpisode? _episodeByTrackId(String trackId) {
    for (final list in _episodes.values) {
      for (final e in list) {
        if (e.trackId == trackId) return e;
      }
    }
    return null;
  }

  Future<void> _load(String account) async {
    final data = await _store.load(account);
    if (_account != account || _disposed) return;
    _shows = [...data.shows];
    _episodes = {
      for (final e in data.episodes.entries) e.key: [...e.value]
    };
    _positions = {...data.positions};
    _positionTimes = {...data.positionTimes};
    _finished = {...data.finished};
    _downloads = {...data.downloads};
    // Un fichier supprimé à la main n'est plus « téléchargé ».
    for (final entry in _downloads.entries.toList()) {
      if (!await File(entry.value).exists()) _downloads.remove(entry.key);
    }
    _loaded = true;
    _changed();
    // Le compte fait foi : un podcast suivi sur un autre appareil est
    // retrouvé tout de suite. Rien sur le serveur : on y publie ce qu'on a.
    if (!await pullProfile() && _shows.isNotEmpty) _publish();
    if (_account != account || _disposed) return;
    unawaited(refreshAll());
  }

  /// Ce qui suit le compte. Les positions les plus anciennes sont
  /// laissées de côté au-delà de 300 épisodes.
  Map<String, dynamic> _profileJson() {
    final recent = _positionTimes.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final keep = recent.take(300).map((e) => e.key).toSet();
    return {
      'shows': _shows.map((s) => s.toJson()).toList(),
      'positions': {
        for (final k in keep)
          if (_positions[k] != null) k: [_positions[k], _positionTimes[k]],
      },
      'finished': _finished.toList().reversed.take(1000).toList(),
    };
  }

  void _publish() => _writer?.schedule(_profileJson);

  /// Envoie tout de suite ce qui attendait (l'app passe en arrière-plan :
  /// l'autre appareil doit retrouver la bonne position d'écoute).
  Future<void> flushProfile() async {
    if (_playback.isPlaying) _trackPosition();
    await _writer?.flush();
  }

  /// Relit le profil podcasts du compte (au lancement et au retour dans
  /// l'app). Les abonnements et les épisodes écoutés du serveur font foi ;
  /// pour chaque position d'écoute, la plus récente des deux gagne.
  /// Retourne false si le serveur n'a encore rien.
  Future<bool> pullProfile() async {
    final mirror = _mirror;
    final account = _account;
    if (mirror == null || account == null || !_loaded) return false;
    final Map<String, dynamic>? data;
    try {
      data = await mirror.read(profileKey);
    } catch (e) {
      debugPrint('[Podcasts] profil illisible: $e');
      return false;
    }
    if (data == null || _account != account || _disposed) return false;

    final shows = [
      for (final s in (data['shows'] as List? ?? const []))
        if (PodcastShow.fromJson(s) case final show?) show,
    ];
    final removed = _shows
        .where((s) => !shows.any((x) => x.feedUrl == s.feedUrl))
        .map((s) => s.feedUrl)
        .toList();
    final added = shows
        .where((s) => !_shows.any((x) => x.feedUrl == s.feedUrl))
        .map((s) => s.feedUrl)
        .toList();
    _shows = shows;
    // Désabonné ailleurs : ses fichiers quittent aussi cet appareil.
    for (final feed in removed) {
      for (final e in _episodes.remove(feed) ?? const <PodcastEpisode>[]) {
        await _deleteFile(e);
      }
    }
    _finished = {
      for (final f in (data['finished'] as List? ?? const []))
        if (f is String) f,
    };
    final positions = data['positions'];
    if (positions is Map) {
      positions.forEach((k, v) {
        if (k is! String || v is! List || v.length != 2) return;
        final (sec, at) = (v[0], v[1]);
        if (sec is! int || at is! int) return;
        if ((_positionTimes[k] ?? 0) < at) {
          _positions[k] = sec;
          _positionTimes[k] = at;
        }
      });
    }
    for (final k in _finished) {
      _positions.remove(k);
    }
    _changed();
    await _save(publish: false);
    for (final feed in added) {
      unawaited(refresh(feed));
    }
    return true;
  }

  Future<void> _save({bool publish = true}) async {
    final account = _account;
    if (account == null || !_loaded) return;
    if (publish) _publish();
    try {
      await _store.save(
        account,
        PodcastData(
          shows: _shows,
          episodes: _episodes,
          positions: _positions,
          positionTimes: _positionTimes,
          finished: _finished,
          downloads: _downloads,
        ),
      );
    } catch (e) {
      debugPrint('[Podcasts] sauvegarde impossible: $e');
    }
  }

  // ---------------------------------------------------------------------
  // Abonnements
  // ---------------------------------------------------------------------

  /// Lit le flux d'un podcast sans s'y abonner (page d'un résultat de
  /// recherche).
  Future<(PodcastShow, List<PodcastEpisode>)> preview(String feedUrl) =>
      _source.fetchFeed(feedUrl);

  Future<void> subscribe(PodcastShow show,
      {List<PodcastEpisode>? episodes}) async {
    if (isSubscribed(show.feedUrl)) return;
    _shows = [..._shows, show];
    if (episodes != null) {
      _episodes[show.feedUrl] = episodes.take(keepEpisodes).toList();
    }
    _changed();
    await _save();
    if (episodes == null) await refresh(show.feedUrl);
  }

  /// Se désabonne et supprime les épisodes téléchargés de ce podcast.
  Future<void> unsubscribe(String feedUrl) async {
    final episodes = _episodes.remove(feedUrl) ?? const [];
    _shows = _shows.where((s) => s.feedUrl != feedUrl).toList();
    for (final e in episodes) {
      await _deleteFile(e);
      _positions.remove(e.key);
      _finished.remove(e.key);
    }
    _changed();
    await _save();
  }

  Future<void> setAutoDownload(String feedUrl, bool enabled) async {
    _shows = [
      for (final s in _shows)
        s.feedUrl == feedUrl ? s.copyWith(autoDownload: enabled) : s,
    ];
    _changed();
    await _save();
    if (enabled) {
      final latest = _episodes[feedUrl]?.firstOrNull;
      if (latest != null && !isDownloaded(latest)) {
        unawaited(download(latest));
      }
    }
  }

  /// Relit les flux de tous les podcasts suivis.
  Future<void> refreshAll() async {
    for (final s in List.of(_shows)) {
      await refresh(s.feedUrl);
    }
  }

  /// Relit le flux d'un podcast ; télécharge les nouveaux épisodes si
  /// demandé pour ce podcast.
  Future<void> refresh(String feedUrl) async {
    if (_refreshing.contains(feedUrl)) return;
    _refreshing.add(feedUrl);
    _changed();
    try {
      final (fresh, episodes) = await _source.fetchFeed(feedUrl);
      final show = showFor(feedUrl);
      if (show == null) return;
      final known = {for (final e in _episodes[feedUrl] ?? const []) e.guid};
      final hadEpisodes = known.isNotEmpty;
      _shows = [
        for (final s in _shows)
          s.feedUrl == feedUrl ? s.copyWith(from: fresh) : s,
      ];
      _episodes[feedUrl] = episodes.take(keepEpisodes).toList();
      if (show.autoDownload && hadEpisodes) {
        for (final e in episodes.where((e) => !known.contains(e.guid))) {
          unawaited(download(e));
        }
      }
      await _save(publish: false);
    } catch (e) {
      debugPrint('[Podcasts] flux $feedUrl: $e');
    } finally {
      _refreshing.remove(feedUrl);
      _changed();
    }
  }

  // ---------------------------------------------------------------------
  // Téléchargements
  // ---------------------------------------------------------------------

  Future<bool> download(PodcastEpisode e) async {
    if (isDownloaded(e) || _downloading.containsKey(e.key)) return true;
    _cancelled.remove(e.key);
    _downloading[e.key] = null;
    _changed();
    try {
      final dir = await _store.downloadDir();
      final ext = _extensionOf(e.audioUrl);
      final target = File('${dir.path}${Platform.pathSeparator}${e.key}$ext');
      var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
      await _source.downloadFile(e.audioUrl, target,
          isCancelled: () => _cancelled.contains(e.key) || _disposed,
          onProgress: (p) {
            _downloading[e.key] = p;
            final now = DateTime.now();
            if (now.difference(lastNotify).inMilliseconds > 300) {
              lastNotify = now;
              _changed();
            }
          });
      _downloads[e.key] = target.path;
      await _save(publish: false);
      return true;
    } catch (err) {
      if (!_cancelled.contains(e.key)) {
        debugPrint('[Podcasts] téléchargement ${e.title}: $err');
        onNotice?.call('Téléchargement impossible : « ${e.title} »');
      }
      return false;
    } finally {
      _downloading.remove(e.key);
      _cancelled.remove(e.key);
      _changed();
    }
  }

  void cancelDownload(PodcastEpisode e) {
    if (_downloading.containsKey(e.key)) {
      _cancelled.add(e.key);
      _changed();
    }
  }

  Future<void> deleteDownload(PodcastEpisode e) async {
    await _deleteFile(e);
    _changed();
    await _save(publish: false);
  }

  Future<void> _deleteFile(PodcastEpisode e) async {
    final path = _downloads.remove(e.key);
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (err) {
      debugPrint('[Podcasts] suppression $path: $err');
    }
  }

  static String _extensionOf(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    for (final ext in ['.mp3', '.m4a', '.aac', '.ogg', '.opus']) {
      if (path.endsWith(ext)) return ext;
    }
    return '.mp3';
  }

  // ---------------------------------------------------------------------
  // Lecture
  // ---------------------------------------------------------------------

  Track trackFor(PodcastEpisode e) {
    final show =
        showFor(e.feedUrl) ?? PodcastShow(feedUrl: e.feedUrl, title: 'Podcast');
    return e.toTrack(show, localPath: _downloads[e.key]);
  }

  /// Lance [e] (puis les épisodes plus anciens du même podcast), en
  /// reprenant là où on s'était arrêté.
  Future<void> play(PodcastEpisode e, {PodcastShow? show}) async {
    // Épisode d'un podcast pas (encore) suivi : on garde ses infos pour
    // la reprise.
    if (show != null && !isSubscribed(e.feedUrl)) {
      final list = _episodes[e.feedUrl];
      if (list == null || !list.any((x) => x.guid == e.guid)) {
        _episodes[e.feedUrl] = [...?list, e];
      }
    }
    final s = show ?? showFor(e.feedUrl);
    Track toTrack(PodcastEpisode ep) =>
        s != null ? ep.toTrack(s, localPath: _downloads[ep.key]) : trackFor(ep);
    final all = _episodes[e.feedUrl] ?? [e];
    final index = all.indexWhere((x) => x.guid == e.guid);
    final following = index < 0 ? [e] : all.sublist(index);
    final track = toTrack(e);
    await _playback.play(track, [for (final ep in following) toTrack(ep)]);
    final resume = resumePosition(savedPosition(e), e.duration);
    if (resume != null) _playback.seek(resume);
  }

  Future<void> markFinished(PodcastEpisode e, bool finished) async {
    if (finished) {
      _finished.add(e.key);
      _positions.remove(e.key);
    } else {
      _finished.remove(e.key);
    }
    _changed();
    await _save();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    unawaited(_writer?.flush());
    _playback.removeListener(_onPlaybackChanged);
    unawaited(_save());
    super.dispose();
  }
}
