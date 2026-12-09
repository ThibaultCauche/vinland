import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/tiktok_share.dart';
import '../services/download_worker_service.dart';
import '../services/tiktok/tiktok_video.dart';
import '../services/tiktok/web_audio_link.dart';

/// Ce dont le partage TikTok a besoin de la bibliotheque (AppState en vrai,
/// un faux dans les tests).
abstract class TikTokLibrary implements Listenable {
  /// Connecte au NAS et premiere synchro finie : on peut chercher.
  bool get isReady;

  /// Compte connecte : chaque compte a sa propre liste de partages.
  String? get accountName;

  /// Id du morceau s'il est deja dans la bibliotheque.
  Future<String?> findTrack(String artist, String title);

  /// Like le morceau s'il ne l'est pas deja (jamais de « delike »).
  Future<void> ensureLiked(String trackId);

  /// Fait apparaitre un morceau tout juste telecharge et renvoie son id.
  Future<String?> adoptDownloadedTrack(String artist, String title);
}

/// Cherche une proposition de morceau a telecharger (Deezer en vrai).
typedef TikTokCandidateSearch = Future<TikTokCandidate?> Function(
    String artist, String title);

/// Cherche, d'apres la legende, un morceau du createur de la video
/// (artiste qui presente son propre titre). [artists] : noms possibles du
/// createur (nom affiche, pseudo).
typedef TikTokCaptionSearch = Future<TikTokCandidate?> Function(
    List<String> artists, String caption);

/// Lit les infos d'une video a partir de son lien (TikTokResolver en vrai).
typedef TikTokVideoLookup = Future<TikTokVideoInfo?> Function(Uri url);

/// Attend la fin d'un telechargement sur le NAS.
typedef TikTokDownloadWait = Future<DownloadJobStatus> Function(
    DownloadWorkerService worker, String jobId);

/// Ou sont gardes les partages d'un compte sur cet appareil.
abstract class TikTokShareStore {
  Future<List<TikTokShare>> load(String account);
  Future<void> save(String account, List<TikTokShare> shares);
}

/// Un fichier JSON par compte dans userdata/, a cote des ecoutes et des
/// likes. Ecriture atomique (fichier temporaire puis renommage).
class FileTikTokShareStore implements TikTokShareStore {
  FileTikTokShareStore(this._dir);

  final Future<Directory> Function() _dir;

  Future<File> _file(String account) async {
    final safe = account.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dir = await _dir();
    return File('${dir.path}${Platform.pathSeparator}tiktok_shares_$safe.json');
  }

  @override
  Future<List<TikTokShare>> load(String account) async {
    try {
      final file = await _file(account);
      if (!await file.exists()) return [];
      final json = jsonDecode(await file.readAsString());
      if (json is! List) return [];
      return json.map(TikTokShare.fromJson).whereType<TikTokShare>().toList();
    } catch (e) {
      debugPrint('[TikTok] partages illisibles: $e');
      return [];
    }
  }

  @override
  Future<void> save(String account, List<TikTokShare> shares) async {
    final file = await _file(account);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(shares.map((s) => s.toJson()).toList()),
        flush: true);
    await tmp.rename(file.path);
  }
}

/// Page « Partagé à Vinland » : une video TikTok partagee depuis le
/// telephone (ou un lien colle sur PC) devient un morceau like.
///
/// 1. On lit le titre et l'artiste du son de la video.
/// 2. S'il est deja dans la bibliotheque, il est like tout de suite.
/// 3. Sinon on propose un morceau (Deezer) : rien n'est telecharge tant que
///    l'utilisateur n'a pas valide, pour ne jamais ajouter un mauvais
///    morceau a la bibliotheque commune.
/// 4. « Son original » ou infos illisibles : a completer a la main.
///
/// Un lien YouTube ou SoundCloud (partage depuis ces apps, ou colle dans
/// « Corriger la musique ») est telecharge tel quel par le NAS : pour les
/// sons qui ne sont ni sur Deezer ni sur Spotify.
class TikTokShareController extends ChangeNotifier {
  TikTokShareController({
    required TikTokLibrary library,
    required TikTokVideoLookup lookup,
    required TikTokCandidateSearch searchCandidate,
    TikTokCaptionSearch? searchFromCaption,
    required DownloadWorkerService worker,
    required TikTokShareStore store,
    TikTokDownloadWait? wait,
    WebAudioLookup? webLookup,
    DateTime Function()? clock,
  })  : _library = library,
        _lookup = lookup,
        _searchCandidate = searchCandidate,
        _searchFromCaption = searchFromCaption ?? ((_, __) async => null),
        _worker = worker,
        _store = store,
        _wait = wait ?? ((w, jobId) => w.waitForCompletion(jobId)),
        _webLookup = webLookup ?? ((_) async => null),
        _clock = clock ?? DateTime.now {
    _library.addListener(_onLibraryChanged);
    _onLibraryChanged();
  }

  final TikTokLibrary _library;
  final TikTokVideoLookup _lookup;
  final TikTokCandidateSearch _searchCandidate;
  final TikTokCaptionSearch _searchFromCaption;
  final DownloadWorkerService _worker;
  final TikTokShareStore _store;
  final TikTokDownloadWait _wait;
  final WebAudioLookup _webLookup;
  final DateTime Function() _clock;

  /// Messages courts a afficher en bas de l'ecran (SnackBar).
  void Function(String message)? onNotice;

  List<TikTokShare> _shares = [];
  String? _account;
  bool _loading = false;
  bool _disposed = false;
  final List<String> _incoming = [];
  final Set<String> _running = {};
  Future<void> _queue = Future.value();

  /// Plus recents d'abord.
  List<TikTokShare> get shares => List.unmodifiable(_shares);

  /// Videos qui attendent une validation ou une correction.
  int get pendingActionCount =>
      _shares.where((s) => s.status.needsAction).length;

  bool get isLoaded => _account != null && !_loading;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _onLibraryChanged() {
    final account = _library.accountName;
    if (account != null && account != _account && !_loading) {
      unawaited(_load(account));
    } else if (isLoaded && _library.isReady) {
      _processPending();
    }
  }

  Future<void> _load(String account) async {
    _loading = true;
    final loaded = await _store.load(account);
    if (_disposed) return;
    _shares = loaded;
    _account = account;
    _loading = false;
    _changed();
    // Partages recus avant que le compte soit connu.
    final waiting = List.of(_incoming);
    _incoming.clear();
    for (final text in waiting) {
      await addFromText(text);
    }
    _processPending();
  }

  Future<void> _save() async {
    final account = _account;
    if (account == null) return;
    try {
      await _store.save(account, _shares);
    } catch (e) {
      debugPrint('[TikTok] sauvegarde impossible: $e');
    }
  }

  TikTokShare? byId(String id) => _shares.where((s) => s.id == id).firstOrNull;

  /// Ajoute la video dont le lien est dans [text] (texte partage par TikTok,
  /// YouTube ou SoundCloud, ou lien colle). Retourne false si aucun de ces
  /// liens n'y est.
  Future<bool> addFromText(String text) async {
    final webUrl =
        extractTikTokUrl(text) == null ? extractWebAudioUrl(text) : null;
    final url = extractTikTokUrl(text) ?? webUrl;
    if (url == null) return false;
    if (!isLoaded) {
      _incoming.add(text);
      return true;
    }
    final existing = _shares.where((s) => s.url == url.toString()).firstOrNull;
    if (existing != null) {
      // Deja partagee : on la remonte en haut de la liste.
      _shares
        ..remove(existing)
        ..insert(0, existing);
      onNotice?.call('Cette vidéo est déjà dans « Partagé à Vinland ».');
      _changed();
      await _save();
      return true;
    }
    final now = _clock();
    final share = TikTokShare(
      id: '${now.microsecondsSinceEpoch}',
      url: url.toString(),
      sharedAt: now,
      sourceUrl: webUrl?.toString(),
    );
    _shares.insert(0, share);
    _changed();
    await _save();
    _processPending();
    return true;
  }

  /// Valide la proposition : lance le telechargement sur le NAS.
  Future<void> confirm(String id) async {
    final share = byId(id);
    final candidate = share?.candidate;
    if (share == null || candidate == null) return;
    await _download(share, candidate);
  }

  /// Corrige le titre et l'artiste (son original, mauvaise proposition)
  /// puis relance la recherche.
  Future<void> correct(String id,
      {required String artist, required String title}) async {
    final share = byId(id);
    if (share == null) return;
    share
      ..musicArtist = artist.trim()
      ..musicTitle = title.trim()
      ..isOriginalSound = false
      ..recognizedByTikTok = false
      ..candidate = null
      ..alternative = null
      ..message = null
      ..status = TikTokShareStatus.analyzing;
    _changed();
    await _save();
    _processPending();
  }

  /// Morceau choisi a la main dans la recherche (« Corriger ») : like s'il
  /// est deja dans la bibliotheque, sinon propose au telechargement.
  Future<void> chooseCandidate(String id, TikTokCandidate choice) async {
    final share = byId(id);
    if (share == null || share.status == TikTokShareStatus.downloading) return;
    share
      ..musicTitle = choice.title
      ..musicArtist = choice.artist
      ..isOriginalSound = false
      ..recognizedByTikTok = false
      ..alternative = null
      ..sourceUrl = choice.sourceUrl
      ..message = null;
    final owned = await _library.findTrack(choice.artist, choice.title);
    if (!_stillHere(share)) return;
    if (owned != null) {
      await _markLiked(share, owned, '${choice.title} – ${choice.artist}');
    } else if (_worker.isConfigured) {
      share
        ..candidate = choice
        ..status = TikTokShareStatus.toConfirm;
    } else {
      share
        ..candidate = choice
        ..status = TikTokShareStatus.failed
        ..message = 'Pas dans ta bibliothèque, et le téléchargement n\'est '
            'pas configuré sur cet appareil.';
    }
    _changed();
    await _save();
  }

  /// Recommence la recherche (apres un echec, ou un NAS injoignable).
  Future<void> retry(String id) async {
    final share = byId(id);
    if (share == null) return;
    if (share.status == TikTokShareStatus.downloading) return;
    if (share.status != TikTokShareStatus.failed) {
      // Relit la video depuis le debut (TikTok a pu reconnaitre le morceau
      // depuis, ou une version precedente de l'app lisait mal la page).
      share
        ..caption = ''
        ..author = ''
        ..thumbnailUrl = null
        ..musicTitle = ''
        ..musicArtist = ''
        ..isOriginalSound = false
        ..recognizedByTikTok = false
        ..candidate = null
        ..alternative = null
        ..sourceUrl = _isWebLink(share) ? share.url : null;
    }
    share
      ..status = TikTokShareStatus.analyzing
      ..message = null
      ..jobId = null;
    _changed();
    await _save();
    _processPending();
  }

  Future<void> remove(String id) async {
    _shares.removeWhere((s) => s.id == id);
    _changed();
    await _save();
  }

  /// Lance ce qui attend : analyses (une a la fois) et telechargements
  /// interrompus par une fermeture de l'app.
  void _processPending() {
    if (!isLoaded || !_library.isReady) return;
    for (final share in _shares) {
      if (_running.contains(share.id)) continue;
      if (share.status == TikTokShareStatus.analyzing) {
        _running.add(share.id);
        _queue = _queue.then((_) => _analyze(share)).whenComplete(
              () => _running.remove(share.id),
            );
      } else if (share.status == TikTokShareStatus.downloading &&
          share.jobId != null) {
        _running.add(share.id);
        unawaited(_awaitDownload(share, share.jobId!)
            .whenComplete(() => _running.remove(share.id)));
      }
    }
  }

  bool _stillHere(TikTokShare share) => !_disposed && _shares.contains(share);

  Future<void> _analyze(TikTokShare share) async {
    try {
      await _analyzeUnsafe(share);
    } catch (e) {
      debugPrint('[TikTok] analyse en echec: $e');
      if (!_stillHere(share)) return;
      share
        ..status = TikTokShareStatus.failed
        ..message = 'Erreur inattendue, réessaie plus tard.';
    }
    if (!_stillHere(share)) return;
    _changed();
    await _save();
  }

  /// Partage venu de YouTube ou SoundCloud (et non de TikTok).
  static bool _isWebLink(TikTokShare share) {
    final uri = Uri.tryParse(share.url);
    return uri != null && webAudioSourceOf(uri) != null;
  }

  /// Lit un lien YouTube / SoundCloud colle dans « Corriger la musique » :
  /// une proposition a telecharger depuis ce lien, ou null si ce n'en est
  /// pas un (ou s'il est illisible).
  Future<TikTokCandidate?> candidateFromLink(String text) async {
    final url = extractWebAudioUrl(text);
    if (url == null) return null;
    final info = await _webLookup(url);
    if (info == null || info.title.isEmpty) return null;
    return TikTokCandidate(
      title: info.title,
      artist: info.artist,
      coverUrl: info.thumbnailUrl,
      sourceUrl: url.toString(),
    );
  }

  Future<void> _analyzeUnsafe(TikTokShare share) async {
    if (_isWebLink(share) && share.musicTitle.isEmpty) {
      final info = await _webLookup(Uri.parse(share.url));
      if (!_stillHere(share)) return;
      if (info == null) {
        share
          ..status = TikTokShareStatus.failed
          ..message = 'Impossible de lire ce lien (réseau, ou vidéo privée).';
        return;
      }
      share
        ..author = info.channel
        ..authorNickname = info.channel
        ..thumbnailUrl = info.thumbnailUrl
        ..musicTitle = info.title
        ..musicArtist = info.artist
        ..sourceUrl ??= share.url;
      _changed();
    }
    if (share.sourceUrl != null && share.musicTitle.isNotEmpty) {
      await _proposeLink(share);
      return;
    }
    if (_neverResolved(share)) {
      final info = await _lookup(Uri.parse(share.url));
      if (!_stillHere(share)) return;
      if (info == null) {
        share
          ..status = TikTokShareStatus.failed
          ..message = 'Impossible de lire la vidéo (réseau ou TikTok '
              'indisponible).';
        return;
      }
      share
        ..caption = info.caption
        ..author = info.author
        ..thumbnailUrl = info.thumbnailUrl
        ..musicTitle = info.musicTitle
        ..musicArtist = info.musicArtist
        ..isOriginalSound = info.isOriginalSound
        ..authorNickname = info.authorNickname
        ..recognizedByTikTok = info.recognizedByTikTok;
      _changed();
    }

    if (share.isOriginalSound ||
        share.musicTitle.isEmpty ||
        share.musicArtist.isEmpty) {
      share
        ..status = TikTokShareStatus.needsInfo
        ..message = share.isOriginalSound
            ? 'Son original : TikTok ne donne pas le vrai titre.'
            : share.musicTitle.isNotEmpty
                ? 'Titre trouvé, il manque l\'artiste.'
                : 'TikTok n\'a pas donné le nom de la musique.';
      return;
    }

    final artist = share.musicArtist;
    final title = share.musicTitle;
    // Son devine par TikTok alors que le createur annonce son propre
    // morceau : on ne like rien avant d'avoir lu la legende.
    final doubtful =
        share.recognizedByTikTok && _announcesOwnSong(share.caption);
    final owned = await _library.findTrack(artist, title);
    if (!_stillHere(share)) return;
    if (owned != null && !doubtful) {
      await _markLiked(share, owned, '$title – $artist');
      return;
    }

    final candidate = await _searchCandidate(artist, title);
    if (!_stillHere(share)) return;
    // Deezer nomme parfois le morceau autrement que TikTok : il est peut-
    // etre deja dans la bibliotheque sous ce nom-la.
    if (candidate != null &&
        (candidate.title != title || candidate.artist != artist)) {
      final ownedAs =
          await _library.findTrack(candidate.artist, candidate.title);
      if (!_stillHere(share)) return;
      if (ownedAs != null) {
        await _markLiked(
            share, ownedAs, '${candidate.title} – ${candidate.artist}');
        return;
      }
    }

    final proposal = candidate ?? TikTokCandidate(title: title, artist: artist);

    // Le createur presente peut-etre son propre morceau dans la legende
    // (« mon nouveau single Trop tard ») alors que TikTok a rattache la
    // video a un autre son (l'instru, un sample...).
    final alternative = await _captionAlternative(share, proposal);
    if (!_stillHere(share)) return;
    if (alternative != null && _announcesOwnSong(share.caption)) {
      final ownedAlt =
          await _library.findTrack(alternative.artist, alternative.title);
      if (!_stillHere(share)) return;
      if (ownedAlt != null) {
        await _markLiked(
            share, ownedAlt, '${alternative.title} – ${alternative.artist}');
        return;
      }
    }

    if (!_worker.isConfigured) {
      share
        ..status = TikTokShareStatus.failed
        ..message = 'Pas dans ta bibliothèque, et le téléchargement n\'est '
            'pas configuré sur cet appareil.';
      return;
    }
    // « nouveau single », « mon son »... : la legende passe en premier.
    final captionFirst =
        alternative != null && _announcesOwnSong(share.caption);
    share
      ..candidate = captionFirst ? alternative : proposal
      ..alternative = captionFirst ? proposal : alternative
      ..status = TikTokShareStatus.toConfirm
      ..message = candidate == null && !captionFirst
          ? 'Pas trouvé sur Deezer : vérifie le nom avant de télécharger.'
          : share.recognizedByTikTok && !captionFirst
              ? 'Morceau deviné par TikTok : vérifie que c\'est le bon.'
              : null;
  }

  /// Son a telecharger depuis un lien : like s'il est deja dans la
  /// bibliotheque (sous ce nom ou celui de Deezer), sinon a valider avec le
  /// titre et l'artiste lus sur le lien, que l'utilisateur peut corriger.
  Future<void> _proposeLink(TikTokShare share) async {
    final artist = share.musicArtist;
    final title = share.musicTitle;
    final owned = await _library.findTrack(artist, title);
    if (!_stillHere(share)) return;
    if (owned != null) {
      await _markLiked(share, owned, '$title – $artist');
      return;
    }
    if (artist.isNotEmpty) {
      final known = await _searchCandidate(artist, title);
      if (!_stillHere(share)) return;
      if (known != null) {
        final ownedAs = await _library.findTrack(known.artist, known.title);
        if (!_stillHere(share)) return;
        if (ownedAs != null) {
          await _markLiked(share, ownedAs, '${known.title} – ${known.artist}');
          return;
        }
      }
    }
    if (!_worker.isConfigured) {
      share
        ..status = TikTokShareStatus.failed
        ..message = 'Pas dans ta bibliothèque, et le téléchargement n\'est '
            'pas configuré sur cet appareil.';
      return;
    }
    final source = webAudioSourceOf(Uri.parse(share.sourceUrl!));
    share
      ..candidate = TikTokCandidate(
        title: title,
        artist: artist,
        coverUrl: share.thumbnailUrl,
        sourceUrl: share.sourceUrl,
      )
      ..alternative = null
      ..status = artist.isEmpty
          ? TikTokShareStatus.needsInfo
          : TikTokShareStatus.toConfirm
      ..message = artist.isEmpty
          ? 'Titre lu sur le lien, il manque l\'artiste.'
          : source == WebAudioSource.soundcloud
              ? 'Depuis SoundCloud : vérifie le titre et l\'artiste.'
              : 'Depuis YouTube : vérifie le titre et l\'artiste.';
  }

  static final _ownSongPattern = RegExp(
    r'(nouveau|nouvelle|new|mon|ma|notre)\s+(single|son|titre|morceau|'
    r'clip|track|song|chanson|album|ep|projet|musique|sortie)|'
    r'dispo partout|out now',
    caseSensitive: false,
  );

  static bool _announcesOwnSong(String caption) =>
      _ownSongPattern.hasMatch(caption);

  Future<TikTokCandidate?> _captionAlternative(
      TikTokShare share, TikTokCandidate proposal) async {
    if (share.caption.trim().isEmpty) return null;
    final artists = {share.authorNickname.trim(), share.author.trim()}
        .where((a) => a.isNotEmpty)
        .toList();
    if (artists.isEmpty) return null;
    final found = await _searchFromCaption(artists, share.caption);
    if (found == null || found.sameSongAs(proposal)) return null;
    return found;
  }

  /// Garde l'autre proposition (« D'apres la description ») a la place de
  /// celle du son TikTok, ou inversement.
  Future<void> swapCandidate(String id) async {
    final share = byId(id);
    final other = share?.alternative;
    if (share == null || other == null) return;
    share
      ..alternative = share.candidate
      ..candidate = other
      ..message = null;
    // Peut-etre deja dans la bibliotheque : alors on like directement.
    final owned = await _library.findTrack(other.artist, other.title);
    if (!_stillHere(share)) return;
    if (owned != null) {
      await _markLiked(share, owned, '${other.title} – ${other.artist}');
    }
    _changed();
    await _save();
  }

  /// Rien lu de la video pour l'instant (ni son, ni legende).
  bool _neverResolved(TikTokShare share) =>
      share.musicTitle.isEmpty &&
      share.caption.isEmpty &&
      share.author.isEmpty &&
      share.thumbnailUrl == null &&
      !share.isOriginalSound;

  Future<void> _markLiked(
      TikTokShare share, String trackId, String label) async {
    await _library.ensureLiked(trackId);
    if (!_stillHere(share)) return;
    share
      ..trackId = trackId
      ..jobId = null
      ..message = null
      ..status = TikTokShareStatus.liked;
    onNotice?.call('« $label » ajouté à tes titres likés.');
  }

  Future<void> _download(TikTokShare share, TikTokCandidate candidate) async {
    if (_running.contains(share.id)) return;
    _running.add(share.id);
    try {
      share
        ..status = TikTokShareStatus.downloading
        ..message = null;
      _changed();
      final jobId = await _worker.requestDownload(
        artist: candidate.artist,
        title: candidate.title,
        album: candidate.album,
        url: candidate.sourceUrl,
      );
      if (!_stillHere(share)) return;
      if (jobId == null) {
        share
          ..status = TikTokShareStatus.failed
          ..message = 'Service de téléchargement injoignable.';
        _changed();
        await _save();
        return;
      }
      share.jobId = jobId;
      await _save();
      await _awaitDownload(share, jobId);
    } finally {
      _running.remove(share.id);
    }
  }

  Future<void> _awaitDownload(TikTokShare share, String jobId) async {
    final candidate = share.candidate ??
        TikTokCandidate(title: share.musicTitle, artist: share.musicArtist);
    final status = await _wait(_worker, jobId);
    if (!_stillHere(share)) return;
    if (status.state != DownloadJobState.done) {
      share
        ..status = TikTokShareStatus.failed
        ..jobId = null
        ..message = status.error ?? 'Le téléchargement a échoué.';
    } else {
      final trackId = await _library.adoptDownloadedTrack(
          candidate.artist, candidate.title);
      if (!_stillHere(share)) return;
      if (trackId == null) {
        share
          ..status = TikTokShareStatus.failed
          ..jobId = null
          ..message = 'Téléchargé, mais pas encore visible dans la '
              'bibliothèque. Réessaie dans un moment.';
      } else {
        await _markLiked(
            share, trackId, '${candidate.title} – ${candidate.artist}');
      }
    }
    if (!_stillHere(share)) return;
    _changed();
    await _save();
  }

  @override
  void dispose() {
    _disposed = true;
    _library.removeListener(_onLibraryChanged);
    super.dispose();
  }
}
