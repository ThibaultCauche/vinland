import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/artist_follow.dart';
import '../models/discovered_album.dart';
import '../models/discovered_artist.dart';
import '../models/discovered_track.dart';
import '../models/track.dart';
import '../services/download_worker_service.dart';
import '../services/matching_service.dart';
import '../services/profile_mirror.dart';

/// Ce dont les artistes suivis ont besoin de la bibliothèque (AppState en
/// vrai, un faux dans les tests).
abstract class ArtistFollowLibrary implements Listenable {
  /// Connecté au NAS et première synchro finie.
  bool get isReady;

  /// Chaque compte a ses propres abonnements.
  String? get accountName;

  List<Track> get allTracks;

  /// Fait apparaître un titre tout juste téléchargé par le worker.
  Future<void> handleTrackDownloaded(String artist, String title);
}

/// Deezer, vu des artistes suivis (DiscoveryService en vrai).
abstract class ArtistCatalog {
  Future<DiscoveredArtist?> findArtist(String name);
  Future<List<DiscoveredAlbum>> artistReleases(int artistId);
  Future<List<DiscoveredTrack>> releaseTracks(int albumId);
}

/// Attend la fin d'un téléchargement sur le NAS.
typedef ArtistDownloadWait = Future<DownloadJobStatus> Function(
    DownloadWorkerService worker, String jobId);

/// Ce qui est gardé sur l'appareil pour un compte.
class ArtistFollowData {
  final List<FollowedArtist> follows;
  final List<NewRelease> releases;
  final List<(String, PlannedDownload)> pending;
  final DateTime? lastCheck;
  const ArtistFollowData({
    this.follows = const [],
    this.releases = const [],
    this.pending = const [],
    this.lastCheck,
  });
}

abstract class ArtistFollowStore {
  Future<ArtistFollowData> load(String account);
  Future<void> save(String account, ArtistFollowData data);
}

/// Un fichier JSON par compte dans userdata/, écriture atomique.
class FileArtistFollowStore implements ArtistFollowStore {
  FileArtistFollowStore(this._dir);

  final Future<Directory> Function() _dir;

  Future<File> _file(String account) async {
    final safe = account.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dir = await _dir();
    return File(
        '${dir.path}${Platform.pathSeparator}artist_follows_$safe.json');
  }

  @override
  Future<ArtistFollowData> load(String account) async {
    try {
      final file = await _file(account);
      if (!await file.exists()) return const ArtistFollowData();
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return const ArtistFollowData();
      return ArtistFollowData(
        follows: [
          for (final f in (json['follows'] as List? ?? const []))
            if (FollowedArtist.fromJson(f) case final v?) v,
        ],
        releases: [
          for (final r in (json['releases'] as List? ?? const []))
            if (NewRelease.fromJson(r) case final v?) v,
        ],
        pending: [
          for (final p in (json['pending'] as List? ?? const []))
            if (p is Map &&
                p['group'] is String &&
                PlannedDownload.fromJson(p['track']) != null)
              (p['group'] as String, PlannedDownload.fromJson(p['track'])!),
        ],
        lastCheck: DateTime.tryParse('${json['lastCheck']}'),
      );
    } catch (e) {
      debugPrint('[Artistes] fichier illisible: $e');
      return const ArtistFollowData();
    }
  }

  @override
  Future<void> save(String account, ArtistFollowData data) async {
    final file = await _file(account);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
        jsonEncode({
          'follows': data.follows.map((f) => f.toJson()).toList(),
          'releases': data.releases.map((r) => r.toJson()).toList(),
          'pending': [
            for (final (group, item) in data.pending)
              {'group': group, 'track': item.toJson()},
          ],
          'lastCheck': data.lastCheck?.toIso8601String(),
        }),
        flush: true);
    await tmp.rename(file.path);
  }
}

/// Avancement d'un lot de téléchargements (un artiste entier, une
/// nouvelle sortie).
class BatchProgress {
  final int total;
  final int done;
  final int failed;
  const BatchProgress({this.total = 0, this.done = 0, this.failed = 0});

  int get remaining => total - done - failed;
  bool get isFinished => remaining <= 0;

  BatchProgress copyWith({int? total, int? done, int? failed}) => BatchProgress(
        total: total ?? this.total,
        done: done ?? this.done,
        failed: failed ?? this.failed,
      );
}

/// Artistes : abonnements, nouvelles sorties et téléchargement d'une
/// discographie entière sur le NAS.
///
/// - S'abonner retient toutes les sorties actuelles de l'artiste ; ensuite
///   chaque vérification (au lancement puis toutes les 6 h, app ouverte)
///   signale ce qui est sorti depuis.
/// - « Téléchargement auto » (par artiste, désactivé par défaut) envoie
///   directement les titres d'une nouvelle sortie au NAS.
/// - « Tout télécharger » envoie au NAS tous les titres de l'artiste qui y
///   manquent, un par un (le worker les traite à la suite). La file est
///   gardée sur l'appareil : elle reprend au prochain lancement si l'app
///   est fermée en cours de route.
class ArtistController extends ChangeNotifier {
  ArtistController({
    required ArtistFollowLibrary library,
    required ArtistCatalog catalog,
    required DownloadWorkerService worker,
    required ArtistFollowStore store,
    ArtistDownloadWait? wait,
    DateTime Function()? clock,
    this.checkInterval = const Duration(hours: 6),
    ProfileMirror? mirror,
  })  : _library = library,
        _mirror = mirror,
        _writer =
            mirror == null ? null : DebouncedProfileWriter(mirror, profileKey),
        _catalog = catalog,
        _worker = worker,
        _store = store,
        _wait = wait ?? ((w, id) => w.waitForCompletion(id)),
        _clock = clock ?? DateTime.now {
    _library.addListener(_onLibraryChanged);
    _onLibraryChanged();
  }

  final ArtistFollowLibrary _library;
  final ArtistCatalog _catalog;
  final DownloadWorkerService _worker;
  final ArtistFollowStore _store;
  final ArtistDownloadWait _wait;
  final DateTime Function() _clock;
  final Duration checkInterval;

  /// Abonnements et nouveautes gardes aussi sur le compte Navidrome : le
  /// meme profil sur le PC, le telephone et tout nouvel appareil. La file
  /// de telechargement, elle, reste propre a l'appareil qui l'a lancee.
  final ProfileMirror? _mirror;
  final DebouncedProfileWriter? _writer;
  static const profileKey = 'artists';

  /// Court message à afficher (nouvelle sortie, téléchargement fini).
  void Function(String message)? onNotice;

  String? _account;
  bool _loaded = false;
  bool _disposed = false;
  List<FollowedArtist> _follows = [];
  List<NewRelease> _releases = [];
  DateTime? _lastCheck;
  Timer? _timer;
  bool _checking = false;

  final List<(String, PlannedDownload)> _queue = [];
  final Map<String, BatchProgress> _progress = {};
  bool _running = false;
  final Set<String> _planning = {};

  List<FollowedArtist> get follows => List.unmodifiable(_follows);
  List<NewRelease> get releases => List.unmodifiable(_releases);
  int get unseenReleaseCount => _releases.where((r) => !r.seen).length;
  bool get isChecking => _checking;
  bool get canDownload => _worker.isConfigured;

  FollowedArtist? followOf(String artistName) {
    final key = MatchingService.normalize(artistName);
    for (final f in _follows) {
      if (MatchingService.normalize(f.name) == key) return f;
    }
    return null;
  }

  bool isFollowing(String artistName) => followOf(artistName) != null;

  static String artistGroup(String artistName) =>
      'artist:${MatchingService.normalize(artistName)}';
  static String releaseGroup(int albumId) => 'release:$albumId';

  /// Avancement du téléchargement de tout l'artiste (null : rien en cours).
  BatchProgress? artistProgress(String artistName) =>
      _progress[artistGroup(artistName)];

  BatchProgress? releaseProgress(int albumId) =>
      _progress[releaseGroup(albumId)];

  /// Calcul de la liste des titres manquants en cours pour cet artiste.
  bool isPlanning(String artistName) =>
      _planning.contains(artistGroup(artistName));

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _onLibraryChanged() {
    final account = _library.isReady ? _library.accountName : null;
    if (account == _account) return;
    _account = account;
    _loaded = false;
    _follows = [];
    _releases = [];
    _queue.clear();
    _progress.clear();
    _timer?.cancel();
    _writer?.cancel();
    if (account != null) unawaited(_load(account));
    _changed();
  }

  Future<void> _load(String account) async {
    final data = await _store.load(account);
    if (_account != account || _disposed) return;
    _follows = [...data.follows];
    _releases = [...data.releases];
    _lastCheck = data.lastCheck;
    for (final (group, item) in data.pending) {
      _enqueue(group, item);
    }
    _loaded = true;
    _changed();
    // Le serveur fait foi : un abonnement pris sur un autre appareil (ou
    // avant d'installer celui-ci) est retrouve tout de suite. Rien encore
    // sur le serveur : on y publie ce qu'on a ici.
    if (!await pullProfile() && _follows.isNotEmpty) _publish();
    if (_account != account || _disposed) return;
    unawaited(_runQueue());
    unawaited(checkNewReleases());
    _timer =
        Timer.periodic(checkInterval, (_) => unawaited(checkNewReleases()));
  }

  Map<String, dynamic> _profileJson() => {
        'follows': _follows.map((f) => f.toJson()).toList(),
        'releases': _releases.map((r) => r.toJson()).toList(),
        'lastCheck': _lastCheck?.toIso8601String(),
      };

  void _publish() => _writer?.schedule(_profileJson);

  /// Relit les abonnements enregistres sur le compte (au lancement et au
  /// retour dans l'app). Retourne false si le serveur n'en a pas encore.
  Future<bool> pullProfile() async {
    final mirror = _mirror;
    final account = _account;
    if (mirror == null || account == null || !_loaded) return false;
    final Map<String, dynamic>? data;
    try {
      data = await mirror.read(profileKey);
    } catch (e) {
      debugPrint('[Artistes] profil illisible: $e');
      return false;
    }
    if (data == null || _account != account || _disposed) return false;
    _follows = [
      for (final f in (data['follows'] as List? ?? const []))
        if (FollowedArtist.fromJson(f) case final v?) v,
    ];
    _releases = [
      for (final r in (data['releases'] as List? ?? const []))
        if (NewRelease.fromJson(r) case final v?) v,
    ];
    final last = DateTime.tryParse('${data['lastCheck']}');
    if (last != null && (_lastCheck == null || last.isAfter(_lastCheck!))) {
      _lastCheck = last;
    }
    _changed();
    await _save(publish: false);
    return true;
  }

  Future<void> _save({bool publish = true}) async {
    final account = _account;
    if (account == null || !_loaded) return;
    if (publish) _publish();
    try {
      await _store.save(
        account,
        ArtistFollowData(
          follows: _follows,
          releases: _releases,
          pending: List.of(_queue),
          lastCheck: _lastCheck,
        ),
      );
    } catch (e) {
      debugPrint('[Artistes] sauvegarde impossible: $e');
    }
  }

  // ---------------------------------------------------------------------
  // Abonnements
  // ---------------------------------------------------------------------

  /// S'abonne à [artistName] (retrouvé sur Deezer si [artist] n'est pas
  /// donné). Retourne false si l'artiste est introuvable.
  Future<bool> follow(String artistName, {DiscoveredArtist? artist}) async {
    if (isFollowing(artistName)) return true;
    final found = artist ?? await _catalog.findArtist(artistName);
    if (found == null) return false;
    final releases = await _catalog.artistReleases(found.id);
    if (isFollowing(artistName)) return true;
    _follows = [
      ..._follows,
      FollowedArtist(
        deezerId: found.id,
        name: artistName,
        pictureUrl: found.pictureBigUrl ?? found.pictureUrl,
        followedAt: _clock(),
        knownReleaseIds: {for (final r in releases) r.id},
      ),
    ];
    _changed();
    await _save();
    return true;
  }

  Future<void> unfollow(String artistName) async {
    final f = followOf(artistName);
    if (f == null) return;
    _follows = _follows.where((x) => x.deezerId != f.deezerId).toList();
    _releases = _releases.where((r) => r.artistId != f.deezerId).toList();
    _changed();
    await _save();
  }

  Future<void> setAutoDownload(String artistName, bool enabled) async {
    final f = followOf(artistName);
    if (f == null) return;
    _follows = [
      for (final x in _follows)
        x.deezerId == f.deezerId ? x.copyWith(autoDownload: enabled) : x,
    ];
    _changed();
    await _save();
  }

  /// La page « Artistes » a été vue : plus de pastille.
  Future<void> markReleasesSeen() async {
    if (unseenReleaseCount == 0) return;
    _releases = [for (final r in _releases) r.seen ? r : r.markSeen()];
    _changed();
    await _save();
  }

  Future<void> dismissRelease(int albumId) async {
    _releases = _releases.where((r) => r.albumId != albumId).toList();
    _changed();
    await _save();
  }

  /// Regarde les sorties de chaque artiste suivi. Sans [force], pas plus
  /// d'une fois par [checkInterval].
  Future<int> checkNewReleases({bool force = false}) async {
    if (!_loaded || _checking || _follows.isEmpty) return 0;
    final now = _clock();
    final last = _lastCheck;
    if (!force && last != null && now.difference(last) < checkInterval) {
      return 0;
    }
    _checking = true;
    _changed();
    var found = 0;
    try {
      for (final artist in List.of(_follows)) {
        if (_disposed) return found;
        List<DiscoveredAlbum> albums;
        try {
          albums = await _catalog.artistReleases(artist.deezerId);
        } catch (e) {
          debugPrint('[Artistes] sorties de ${artist.name}: $e');
          continue;
        }
        if (albums.isEmpty) continue;
        final current = followOf(artist.name);
        if (current == null) continue; // désabonné entre-temps
        final fresh = detectNewReleases(current, albums, now);
        // Tout ce qui est vu est désormais connu (même les vieilles
        // sorties ajoutées tard sur Deezer : on ne les annoncera pas).
        _follows = [
          for (final x in _follows)
            x.deezerId == current.deezerId
                ? x.copyWith(knownReleaseIds: {
                    ...x.knownReleaseIds,
                    for (final a in albums) a.id
                  })
                : x,
        ];
        for (final album in fresh) {
          found++;
          _releases = [
            NewRelease.fromAlbum(album, current, now),
            ..._releases.where((r) => r.albumId != album.id),
          ];
          onNotice
              ?.call('Nouvelle sortie de ${current.name} : « ${album.title} »');
          if (current.autoDownload && canDownload) {
            unawaited(downloadRelease(album.id,
                artistName: current.name, albumTitle: album.title));
          }
        }
      }
      // Les annonces de plus de 60 jours disparaissent toutes seules.
      final cutoff = now.subtract(const Duration(days: 60));
      _releases = _releases.where((r) => r.foundAt.isAfter(cutoff)).toList();
      _lastCheck = now;
    } finally {
      _checking = false;
      _changed();
      await _save();
    }
    return found;
  }

  // ---------------------------------------------------------------------
  // Téléchargements
  // ---------------------------------------------------------------------

  /// Titres de l'artiste (albums, EP, singles Deezer) absents du NAS.
  Future<List<PlannedDownload>> planArtistDownload(String artistName,
      {DiscoveredArtist? artist}) async {
    final group = artistGroup(artistName);
    _planning.add(group);
    _changed();
    try {
      final found = artist ??
          (followOf(artistName) != null
              ? DiscoveredArtist(
                  id: followOf(artistName)!.deezerId, name: artistName)
              : await _catalog.findArtist(artistName));
      if (found == null) return const [];
      final albums = (await _catalog.artistReleases(found.id))
          .where((a) => a.recordType != 'compile')
          .toList();
      final releases = <(DiscoveredAlbum, List<DiscoveredTrack>)>[];
      // Par petits paquets : Deezer limite le nombre de requêtes.
      for (var i = 0; i < albums.length; i += 5) {
        final batch = albums.skip(i).take(5).toList();
        final tracks =
            await Future.wait(batch.map((a) => _catalog.releaseTracks(a.id)));
        for (var j = 0; j < batch.length; j++) {
          releases.add((batch[j], tracks[j]));
        }
      }
      return planMissingTracks(releases, _library.allTracks);
    } finally {
      _planning.remove(group);
      _changed();
    }
  }

  /// Envoie au NAS tous les [planned] titres de l'artiste.
  void downloadArtist(String artistName, List<PlannedDownload> planned) {
    final group = artistGroup(artistName);
    for (final item in planned) {
      _enqueue(group, item);
    }
    _changed();
    unawaited(_save(publish: false));
    unawaited(_runQueue());
  }

  /// Envoie au NAS les titres manquants d'une sortie. Retourne leur nombre.
  Future<int> downloadRelease(int albumId,
      {required String artistName, required String albumTitle}) async {
    final album =
        DiscoveredAlbum(id: albumId, title: albumTitle, artistName: artistName);
    final tracks = await _catalog.releaseTracks(albumId);
    final planned = planMissingTracks([(album, tracks)], _library.allTracks);
    final group = releaseGroup(albumId);
    for (final item in planned) {
      _enqueue(group, item);
    }
    _changed();
    unawaited(_save(publish: false));
    unawaited(_runQueue());
    return planned.length;
  }

  void _enqueue(String group, PlannedDownload item) {
    final already = _queue.any((q) => q.$2.track.id == item.track.id);
    if (already) return;
    _queue.add((group, item));
    final p = _progress[group];
    _progress[group] = p == null || p.isFinished
        ? const BatchProgress(total: 1)
        : p.copyWith(total: p.total + 1);
  }

  Future<void> _runQueue() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        final (group, item) = _queue.first;
        final ok = await _downloadOne(item);
        if (_disposed) return;
        _queue.removeAt(0);
        final p = _progress[group] ?? const BatchProgress(total: 1);
        final next = ok
            ? p.copyWith(done: p.done + 1)
            : p.copyWith(failed: p.failed + 1);
        _progress[group] = next;
        if (next.isFinished) _announceFinished(group, next);
        _changed();
        await _save(publish: false);
      }
    } finally {
      _running = false;
    }
  }

  void _announceFinished(String group, BatchProgress p) {
    final what = group.startsWith('release:') ? 'la nouvelle sortie' : null;
    final failed = p.failed > 0
        ? ' (${p.failed} introuvable${p.failed > 1 ? 's' : ''})'
        : '';
    onNotice?.call(what != null
        ? 'Téléchargement de $what terminé : ${p.done} titre${p.done > 1 ? 's' : ''}$failed'
        : 'Téléchargement de l\'artiste terminé : ${p.done} titre${p.done > 1 ? 's' : ''}$failed');
  }

  Future<bool> _downloadOne(PlannedDownload item) async {
    try {
      final jobId = await _worker.requestDownload(
        artist: item.track.artistName,
        title: item.track.title,
        album: item.album,
      );
      if (jobId == null) return false;
      final status = await _wait(_worker, jobId);
      if (status.state != DownloadJobState.done) return false;
      await _library.handleTrackDownloaded(
          item.track.artistName, item.track.title);
      return true;
    } catch (e) {
      debugPrint('[Artistes] téléchargement ${item.track.title}: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_writer?.flush());
    _library.removeListener(_onLibraryChanged);
    super.dispose();
  }
}
