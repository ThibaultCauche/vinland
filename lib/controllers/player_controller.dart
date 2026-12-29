import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/track_repository.dart';
import '../domain/offline_playback.dart';
import '../domain/queue.dart';
import '../domain/replay_gain.dart';
import '../models/track.dart';
import '../services/offline/offline_covers.dart';
import '../services/player_engine.dart';
import 'jam_playback.dart';
import 'playback_settings.dart';

/// Lecture locale : titre en cours, play/pause, seek, passage au suivant
/// (fin de titre, titre injouable, filet de securite en fin de titre),
/// lecture aleatoire/repetition et sauvegarde de l'etat de lecture.
/// Prepare aussi le titre suivant pendant la fin du titre en cours
/// (prechargement, fondu enchaine) et applique la normalisation ReplayGain.
///
/// Ne connait ni le Jam ni la synchro perso : JamController le pilote a
/// travers JamPlayback, AppState lui demande avant chaque action si le Jam
/// la prend en charge et se branche sur les crochets (onPlayingChanged,
/// onTrackStarted...) pour diffuser l'etat. Le moteur et
/// la bibliotheque sont injectes (PlaybackOutput, TrackRepository) pour
/// pouvoir tester tout ca avec un faux moteur (voir test/fakes/).
class PlayerController extends ChangeNotifier implements JamPlayback {
  PlayerController({
    required PlaybackOutput output,
    required TrackRepository tracks,
    PlayQueue? queue,
    PlaybackSettings? settings,
  })  : _output = output,
        _tracks = tracks,
        _queue = queue ?? PlayQueue(),
        settings = settings ?? PlaybackSettings() {
    this.settings.addListener(_onSettingsChanged);
    final engine = _output.player;
    // Position : mise a jour du champ SANS notifier. Rien dans l'UI ne lit
    // position (MiniPlayer/PlayerSlider pollent le player directement) :
    // notifier ici reconstruisait TOUS les ecrans abonnes a AppState ~2x/
    // seconde pendant la lecture, pour rien.
    _subs.add(engine.positionStream.listen((pos) {
      position = pos;
      _checkStall(pos);
      _checkUpcoming(pos);
    }));
    _subs.add(engine.durationStream.listen((dur) {
      if (dur != null && dur != duration) {
        duration = dur;
        _notify();
      }
    }));
    _subs.add(engine.playingStream.listen((playing) {
      // Ignore tant que le moteur n'a pas rattrape le dernier ordre manuel
      // (voir _setPlayingIntent) -- pas de fenetre de temps fixe : le
      // premier chargement reseau d'une session peut prendre plus ou moins
      // longtemps selon l'appareil/le reseau, un delai fixe finit toujours
      // par etre trop court sur l'un d'eux. Des qu'un evenement d'accord
      // arrive, on arrete d'ignorer -- une vraie interruption externe
      // (perte du focus audio, appel telephonique...) survenant APRES cet
      // accord est donc toujours prise en compte normalement.
      final contradictsManualIntent = _lastManualPlaybackIntent != null &&
          _lastManualPlaybackIntent != playing;
      if (!contradictsManualIntent) {
        _lastManualPlaybackIntent = null;
        if (playing != isPlaying) {
          isPlaying = playing;
          _notify();
          onPlayingChanged?.call();
        }
      }
      onEngineEvent?.call();
    }));
    // Le titre en cours est toujours pousse explicitement par _playSingle,
    // jamais deduit d'un index rapporte par le moteur (un seul titre a la
    // fois lui est confie) : cet evenement ne sert plus qu'a rediffuser.
    _subs.add(engine.currentIndexStream.listen((_) => onEngineEvent?.call()));
    // File terminee : au lieu de couper brutalement, on reboucle sur la
    // meme file (playlist/titres likes/album lances) plutot que de devier
    // vers un autre contenu (cf. le retour des beta testeurs : la lecture
    // "quittait" leur liste pour jouer des titres du meme artiste).
    _subs.add(engine.completedStream.listen((_) {
      unawaited(_continueQueueAutomatically());
    }));
  }

  final PlaybackOutput _output;
  final TrackRepository _tracks;
  final PlayQueue _queue;
  final List<StreamSubscription<Object?>> _subs = [];
  bool _disposed = false;

  /// Fondu enchaine et normalisation (Parametres > Lecture).
  final PlaybackSettings settings;

  /// Le fondu avance la file avant la fin du titre : un participant de Jam
  /// qui suit un hote ne doit pas le faire de son cote (il changerait de
  /// titre avant l'hote, puis recevrait le meme titre de l'hote). Branche
  /// par AppState sur l'etat du Jam.
  bool Function() allowCrossfade = () => true;

  /// Faux pour un titre qui ne peut pas etre lu en ce moment : en mode
  /// hors-ligne, un titre du NAS qui n'a pas ete telecharge (voir
  /// AppState.isOfflineMode). Ces titres sont sautes au lieu d'etre charges
  /// puis de rester muets.
  bool Function(Track track) isAvailable = (_) => true;

  /// Aucun titre jouable dans ce qu'on a demande de lancer (hors-ligne,
  /// rien de telecharge).
  void Function()? onNothingAvailable;

  /// Le moteur n'a pas reussi a charger ce titre (reseau, fichier).
  void Function(Track track)? onLoadFailed;

  /// Un titre va etre charge (couleur d'ambiance de sa pochette).
  void Function(Track track)? onTrackLoading;

  /// Un titre a bien demarre et l'etat de lecture est sauvegarde : mirroir
  /// "now playing", scrobble, prise d'hote de la synchro perso.
  void Function(Track track)? onTrackStarted;

  /// Vraie bascule lecture/pause rapportee par le moteur.
  void Function()? onPlayingChanged;

  /// Tout evenement lecture/index du moteur (rediffusion de l'etat en Jam).
  void Function()? onEngineEvent;

  @override
  Track? currentTrack;
  @override
  bool isPlaying = false;
  @override
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  // Geres ici (pas delegues au moteur audio, qui ne charge qu'un seul titre
  // a la fois -- voir _playSingle) pour melanger/reboucler notre propre file.
  bool isShuffled = false;
  LoopMode loopMode = LoopMode.off;
  bool get isRepeatEnabled => loopMode != LoopMode.off;

  /// Titres a venir (voir PlayQueue.upcoming, y compris pourquoi cette
  /// liste est exposee telle quelle).
  @override
  List<Track> get queue => _queue.upcoming;

  @override
  int get chosenQueueCount => _queue.chosenCount;

  PlayerEngine get player => _output.player;
  bool get hasSource => _output.player.hasSource;

  /// Marque une bascule play/pause explicite de l'utilisateur, pour que le
  /// listener sur playingStream (voir le constructeur) puisse ignorer tout
  /// evenement "en retard" qui la contredirait tant qu'un evenement d'accord
  /// n'est pas arrive. Sur le tout premier titre charge dans une session, le
  /// moteur audio natif peut mettre du temps a emettre son evenement
  /// "playing=true" initial (chargement/warm-up du codec + 1re connexion
  /// reseau vers le NAS, plus lente qu'une reconnexion) -- si l'utilisateur a
  /// deja tape pause entre-temps, cet evenement en retard arrivait APRES le
  /// isPlaying = false pose par togglePlayPause() et l'ecrasait,
  /// desynchronisant le bouton de l'etat reel (l'audio, lui, etait bien en
  /// pause). Une premiere version (corrigee le 2026-09-15) utilisait une
  /// fenetre fixe de 700ms plutot qu'une vraie attente d'accord -- trop court
  /// pour le premier chargement reseau sur certains appareils/reseaux
  /// mobiles (retour utilisateur, 2026-09-17 : desync systematique au tout
  /// premier titre de chaque session, quel que soit le delai ecoule apres
  /// l'ouverture de l'app).
  bool? _lastManualPlaybackIntent;

  /// Incremente a chaque action qui va finir par appeler _setPlayingIntent
  /// (togglePlayPause, _playSingle) : permet a _setPlayingIntent de detecter
  /// qu'un appel est perime (une action plus recente l'a deja supplantee)
  /// et de s'auto-ignorer plutot que d'ecraser l'etat a tort. Necessaire en
  /// plus du filtre sur playingStream ci-dessus : celui-la ne protege que
  /// des evenements EN RETARD du moteur, pas du cas ou c'est l'appel a
  /// _setPlayingIntent lui-meme qui est en retard -- _playSingle est async
  /// (attend loadAndPlay, un appel reseau vers le NAS) et peut donc se
  /// resoudre APRES qu'un togglePlayPause() plus recent ait deja pose le bon
  /// isPlaying, ecrasant alors ce bon etat avec le sien, perime (retour
  /// utilisateur, 2026-09-17 : bouton reste bloque sur "lecture" apres une
  /// pause au tout premier titre d'une session, reseau mobile plus lent que
  /// d'habitude a etablir la connexion initiale vers le NAS).
  int _playbackActionSeq = 0;

  void _setPlayingIntent(bool value, int seq) {
    if (seq != _playbackActionSeq) return;
    isPlaying = value;
    _lastManualPlaybackIntent = value;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // --- Lecture ---------------------------------------------------------

  /// Lance `track` et construit la file a partir de `trackList` (le
  /// contexte -- album, playlist, titres likes, artiste...) : voir
  /// PlayQueue.start.
  @override
  Future<void> playTrack(Track track, {List<Track>? trackList}) async {
    // Hors-ligne : le titre tape n'est peut-etre pas telecharge. On part du
    // premier titre jouable qui le suit, et la file ne garde que les titres
    // jouables (les autres seraient sautes un par un, en silence).
    final list = trackList ?? [track];
    final start = firstPlayableFrom(track, list, isAvailable);
    if (start == null) {
      onNothingAvailable?.call();
      return;
    }
    final playable = list.where(isAvailable).toList();
    _queue.start(start, trackList == null ? null : playable,
        shuffled: isShuffled);
    _consecutiveLoadFailures = 0;
    await _playSingle(start);
  }

  /// Charge et joue un seul titre dans le moteur audio, sans toucher a la
  /// file : c'est le point commun a playTrack, _advanceQueue, previous et
  /// togglePlayPause (reprise apres redemarrage de l'app). Retourne false si
  /// le moteur n'a pas reussi a charger le titre (voir _advanceQueue, qui
  /// saute au suivant plutot que de laisser la lecture bloquee en silence).
  Future<bool> _playSingle(
    Track track, {
    Duration crossfade = Duration.zero,
  }) async {
    final seq = ++_playbackActionSeq;
    currentTrack = track;
    final item = _mediaItemFor(track);
    // Le titre precharge est soit celui-ci (le moteur bascule dessus), soit
    // perime (le moteur le libere en chargeant celui-ci).
    _preloadedNext = null;
    _preloadReady = false;
    _crossfadeStarted = false;

    onTrackLoading?.call(track);
    _notify();
    _loading++;
    final bool loaded;
    try {
      await Future<void>.delayed(Duration.zero);
      loaded = await _output
          .loadAndPlay([item], 0, crossfade: crossfade, gain: _gainFor(track));
    } finally {
      _loading--;
    }
    _setPlayingIntent(loaded, seq);
    if (!loaded) {
      onLoadFailed?.call(track);
      _notify();
      return false;
    }
    final pendingSeek = _pendingSeek;
    _pendingSeek = null;
    if (pendingSeek != null &&
        pendingSeek.trackId == track.id &&
        seq == _playbackActionSeq) {
      await _output.seek(pendingSeek.position);
    }
    await _tracks.recordPlay(track.id);
    // Attend (contrairement aux autres sauvegardes, fire-and-forget) :
    // c'est la valeur relue par la reprise Bluetooth (app redemarree
    // sans ecran, voir ResumePlaybackService.kt) quand Android a deja tue le
    // process principal -- un titre change juste avant que l'app soit
    // reclamee en arriere-plan pouvait laisser cette ecriture jamais flushee
    // sur le disque, et le resume Bluetooth relancait alors le titre
    // PRECEDENT (dernier vraiment ecrit) au lieu du bon (retour utilisateur,
    // 2026-09-15 : "je reviens sur la musique d'avant apres une pause
    // externe", reproduit surtout avec un appareil Bluetooth de confiance --
    // voiture/casque -- qui se reconnecte pendant que l'app est en pause en
    // arriere-plan).
    await _savePlaybackState();
    onTrackStarted?.call(track);
    _notify();
    return true;
  }

  MediaItem _mediaItemFor(Track track) {
    final streamPath = track.playbackPath!;
    final path = _tracks.offlinePath(track.id) ?? streamPath;
    final isRemote = path.startsWith('http');

    Uri? artUri;
    final offlineCover = OfflineCovers.pathFor(track.coverArtId);
    if (offlineCover != null) {
      artUri = Uri.file(offlineCover);
    } else if (track.coverPath != null) {
      artUri = track.coverPath!.startsWith('http')
          ? Uri.parse(track.coverPath!)
          : Uri.file(track.coverPath!);
    }

    return MediaItem(
      id: path,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.duration,
      artUri: artUri,
      extras: {
        'isRemote': isRemote,
        // Titre telecharge : la Chromecast le lira depuis le serveur.
        if (!isRemote && streamPath.startsWith('http')) 'streamUrl': streamPath,
      },
    );
  }

  double _gainFor(Track track) =>
      replayGainVolume(track.replayGain, settings.replayGainMode,
          preampDb: kReplayGainPreampDb);

  void _onSettingsChanged() {
    final track = currentTrack;
    if (track != null && !_disposed) {
      unawaited(_output.setTrackGain(_gainFor(track)));
    }
  }

  /// Retourne false quand il a fallu recharger le titre (redemarrage de
  /// l'app : le mini-player affiche le dernier titre joue mais aucune
  /// source n'est encore chargee dans le moteur, et un simple play() sur un
  /// moteur vide ne fait rien), true pour une vraie bascule play/pause.
  @override
  bool togglePlayPause() {
    if (currentTrack != null && !_output.player.hasSource) {
      unawaited(_playSingle(currentTrack!));
      return false;
    }
    final seq = ++_playbackActionSeq;
    final newIntent = !isPlaying;
    if (isPlaying) {
      unawaited(_output.pause());
    } else {
      unawaited(_output.play());
    }
    _setPlayingIntent(newIntent, seq);
    _notify();
    return true;
  }

  @override
  void seek(Duration pos) {
    // Pendant un chargement (ou avant le tout premier, apres un redemarrage
    // de l'app), le moteur n'a pas encore la source du titre : le seek
    // serait perdu et le titre repartirait de 0 une fois charge. On le garde
    // pour l'appliquer des que le chargement de CE titre aboutit.
    final track = currentTrack;
    if (track != null && (_loading > 0 || !_output.player.hasSource)) {
      _pendingSeek = (trackId: track.id, position: pos);
    }
    unawaited(_output.seek(pos));
    _notify();
  }

  @override
  Future<void> next() => _advanceQueue();

  /// Avant 3s de lecture : revient au titre precedent (file d'attente
  /// remise en tete). Au-dela : redemarre simplement le titre en cours,
  /// comme la plupart des lecteurs.
  @override
  Future<void> previous() async {
    if (position > const Duration(seconds: 3) || !_queue.hasHistory) {
      seek(Duration.zero);
      return;
    }
    // Hors-ligne : remonte jusqu'au dernier titre jouable de l'historique
    // (s'il n'y en a aucun, on redemarre simplement le titre en cours).
    if (!_queue.history.any(isAvailable)) {
      seek(Duration.zero);
      return;
    }
    var target = _queue.back(currentTrack)!;
    while (!isAvailable(target)) {
      target = _queue.back(target)!;
    }
    await _playSingle(target);
  }

  Future<void> playFromQueue(int index) async {
    final target = _queue.skipTo(index, currentTrack);
    if (target != null) await _playSingle(target);
  }

  // --- Fin de titre ----------------------------------------------------

  bool _autoContinuing = false;

  // Filet de securite : sur certains appareils Android, en arriere-plan
  // (ecran eteint, telephone en poche en exterieur), le processingState
  // just_audio n'atteint parfois jamais `completed` en fin de titre -- rien
  // ne declenche alors _continueQueueAutomatically et la lecture reste
  // bloquee, position figee en fin de titre, jusqu'a ce qu'on relance a la
  // main (retour testeur). Des qu'on approche de la fin, on arme un minuteur
  // qui force le passage au titre suivant si rien n'a bouge 2s plus tard --
  // annule/reutilise en boucle sinon, donc sans effet en fonctionnement
  // normal (completedStream a largement le temps de faire avancer la file
  // avant que ce filet ne se declenche).
  Timer? _stallWatchdog;

  void _checkStall(Duration pos) {
    // Comme dans _SeekBar (desktop) : la duree rapportee par le moteur
    // audio peut etre fausse/trop courte en debut de lecture d'un flux
    // Navidrome sans Content-Length (elle "grimpe" par paliers) -- s'y fier
    // ici declenchait ce filet bien avant la vraie fin et redemarrait le
    // titre depuis 0 (retour testeur). La duree des metadonnees du titre
    // est fiable des le debut, on la prefere. pos > 3s ecarte en plus toute
    // lecture a peine demarree d'un declenchement immediat.
    final track = currentTrack;
    final dur = (track != null && track.duration.inMilliseconds > 0)
        ? track.duration
        : duration;
    final nearEnd = isPlaying &&
        dur.inMilliseconds > 0 &&
        pos.inMilliseconds > 3000 &&
        (dur - pos).inMilliseconds < 800;
    if (!nearEnd) {
      _stallWatchdog?.cancel();
      _stallWatchdog = null;
      return;
    }
    if (_stallWatchdog != null) return; // deja arme pour ce titre
    final stalledTrackId = currentTrack?.id;
    final armedPosition = pos;
    _stallWatchdog = Timer(const Duration(seconds: 2), () {
      _stallWatchdog = null;
      // Un vrai blocage laisse la position figee. La duree metadonnee ID3
      // reste parfois sous-estimee meme apres avoir prefere celle-ci a
      // celle du moteur (bibliotheque en partie rippee depuis YouTube, voir
      // les notes de known-issues) : si la position a quand meme avance
      // depuis l'armement, le titre joue normalement au-dela de sa duree
      // annoncee -- ne pas le couper/redemarrer a tort (retour testeur :
      // "le titre redemarre de 0 vers la fin").
      final stillStalled = (position - armedPosition).inMilliseconds < 300;
      if (stillStalled && isPlaying && currentTrack?.id == stalledTrackId) {
        unawaited(_continueQueueAutomatically());
      }
    });
  }

  // --- Titre suivant : prechargement et fondu ----------------------------

  /// Le titre suivant est prepare pendant les 20 dernieres secondes : assez
  /// pour remplir le tampon en 4G, assez tard pour que la file ne change
  /// presque plus.
  static const preloadWindow = Duration(seconds: 20);

  /// Titre confie au moteur pour etre prepare (null : rien de prepare).
  Track? _preloadedNext;
  bool _preloadReady = false;
  bool _crossfadeStarted = false;

  /// > 0 pendant un chargement : la position recue vient encore du titre
  /// precedent, alors que currentTrack est deja le nouveau.
  int _loading = 0;

  /// Seek demande pendant un chargement, rejoue une fois le titre charge
  /// (voir seek).
  ({String trackId, Duration position})? _pendingSeek;

  /// Titre qui sera joue a la fin de celui-ci, sans toucher a la file. Null
  /// si on ne peut pas le savoir a l'avance : repetition d'un titre (il est
  /// simplement recharge), ou file epuisee (regeneree, et melangee au
  /// hasard en mode aleatoire, au moment d'avancer -- voir
  /// PlayQueue.advance).
  Track? _peekNext() {
    if (loopMode == LoopMode.one || _queue.upcoming.isEmpty) return null;
    final next = _queue.upcoming.first;
    if (next.isPlaceholder && _tracks.offlinePath(next.id) == null) {
      return null;
    }
    if (!isAvailable(next)) return null;
    return next;
  }

  Duration _crossfadeFor(Track current, Track next) {
    final fade = settings.crossfade;
    if (fade <= Duration.zero || !allowCrossfade()) return Duration.zero;
    if (continuesOnDisc(current, next)) return Duration.zero;
    return fade;
  }

  void _checkUpcoming(Duration pos) {
    final track = currentTrack;
    if (track == null || !isPlaying || _loading > 0 || _disposed) return;
    // Meme choix de duree que _checkStall (celle du moteur peut etre fausse
    // en debut de flux).
    final dur = track.duration.inMilliseconds > 0 ? track.duration : duration;
    if (dur <= Duration.zero || pos < const Duration(seconds: 3)) return;
    final remaining = dur - pos;
    if (remaining > preloadWindow) return;
    final next = _peekNext();
    if (next == null) return;
    if (_preloadedNext?.id != next.id) {
      _startPreload(next);
      return;
    }
    final fade = _crossfadeFor(track, next);
    if (fade > Duration.zero &&
        _preloadReady &&
        !_crossfadeStarted &&
        remaining <= fade) {
      _crossfadeStarted = true;
      final effective = remaining < fade ? remaining : fade;
      unawaited(_continueQueueAutomatically(crossfade: effective));
    }
  }

  void _startPreload(Track next) {
    _preloadedNext = next;
    _preloadReady = false;
    unawaited(
        _output.preload(_mediaItemFor(next), gain: _gainFor(next)).then((ok) {
      if (_preloadedNext?.id == next.id) _preloadReady = ok;
    }));
  }

  /// La file a change : si le titre prepare n'est plus le suivant, il est
  /// oublie (le prochain evenement de position preparera le bon).
  void _syncPreload() {
    final planned = _preloadedNext;
    if (planned == null || _peekNext()?.id == planned.id) return;
    _preloadedNext = null;
    _preloadReady = false;
    _output.cancelPreload();
  }

  Future<void> _continueQueueAutomatically({
    Duration crossfade = Duration.zero,
  }) async {
    if (_autoContinuing || _disposed) return;
    _autoContinuing = true;
    try {
      if (loopMode == LoopMode.one) {
        if (currentTrack != null) await _playSingle(currentTrack!);
        return;
      }
      await _advanceQueue(crossfade: crossfade);
    } finally {
      _autoContinuing = false;
    }
  }

  /// Nombre de titres consecutifs qu'on a du sauter faute d'avoir reussi a
  /// les charger (voir _advanceQueue) -- protege contre une boucle infinie
  /// si le reseau est completement coupe (sinon chaque titre de la file
  /// echouerait et relancerait immediatement le suivant, sans jamais
  /// s'arreter).
  int _consecutiveLoadFailures = 0;
  static const _maxConsecutiveLoadFailures = 3;

  /// Passe au titre suivant de la file (regeneree depuis le contexte lance
  /// si elle est vide, voir PlayQueue.advance).
  Future<void> _advanceQueue({Duration crossfade = Duration.zero}) async {
    var next = _queue.advance(currentTrack, shuffled: isShuffled);
    // Hors-ligne : saute sans les charger les titres non telecharges (file
    // remplie avant la coupure, titres ajoutes a la main...). Borne par la
    // taille de la file pour ne jamais tourner en rond si aucun ne l'est.
    var skipped = 0;
    final maxSkips = _queue.upcoming.length + _queue.sourceOrder.length + 1;
    while (next != null && !isAvailable(next) && skipped < maxSkips) {
      skipped++;
      next = _queue.advance(next, shuffled: isShuffled);
    }
    if (next == null) return;
    if (!isAvailable(next)) {
      onNothingAvailable?.call();
      return;
    }
    final loaded = await _playSingle(next, crossfade: crossfade);
    if (!loaded) {
      // Titre injouable (reseau/fichier) : plutot que de rester bloque en
      // silence dessus (le bug remonte par un testeur en exterieur), on
      // passe au suivant -- sauf si plusieurs echecs de suite suggerent que
      // le reseau est totalement coupe, auquel cas on abandonne pour de bon
      // au lieu de vider toute la file d'attente en boucle.
      _consecutiveLoadFailures++;
      if (_consecutiveLoadFailures < _maxConsecutiveLoadFailures) {
        await _advanceQueue();
      }
      return;
    }
    _consecutiveLoadFailures = 0;
  }

  // --- File d'attente --------------------------------------------------

  @override
  void addToQueue(Track track) {
    _queue.add(track);
    _queueChanged();
  }

  @override
  void playNext(Track track) {
    _queue.insertNext(track);
    _queueChanged();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.upcoming.length) return;
    _queue.removeAt(index);
    _queueChanged();
  }

  /// Reordonnancement par glisser-deposer (voir QueueScreen) : voir
  /// PlayQueue.reorder pour la convention de `newIndex`.
  void reorderQueue(int oldIndex, int newIndex, {bool? chosen}) {
    _queue.reorder(oldIndex, newIndex, chosen: chosen);
    _queueChanged();
  }

  void clearChosenQueue() {
    _queue.clearChosen();
    _queueChanged();
  }

  void _queueChanged() {
    _syncPreload();
    unawaited(_savePlaybackState());
    _notify();
  }

  /// File de l'hote recue en Jam : remplace la notre telle quelle.
  @override
  void replaceQueue(List<Track> tracks, {int chosen = 0}) {
    _queue.replaceUpcoming(tracks, chosen: chosen);
    _syncPreload();
    _notify();
  }

  /// Suivi d'un hote de Jam : aligne lecture/pause sur lui.
  @override
  Future<void> setPlaying(bool playing) async {
    if (playing && !isPlaying) {
      await _output.play();
    } else if (!playing && isPlaying) {
      await _output.pause();
    }
  }

  @override
  Duration get livePosition => _output.player.position;

  @override
  Future<void> setSpeed(double speed) => _output.player.setSpeed(speed);

  /// Bascule le mode aleatoire (voir PlayQueue.reshuffle : les titres
  /// ajoutes a la main restent en tete, inchanges).
  Future<void> toggleShuffle() async {
    isShuffled = !isShuffled;
    _queue.reshuffle(shuffled: isShuffled, current: currentTrack);
    _syncPreload();
    unawaited(_saveShuffleLoopState());
    _notify();
  }

  Future<void> toggleLoopMode() async {
    loopMode = {
      LoopMode.off: LoopMode.all,
      LoopMode.all: LoopMode.one,
      LoopMode.one: LoopMode.off,
    }[loopMode]!;
    _syncPreload();
    unawaited(_saveShuffleLoopState());
    _notify();
  }

  // --- Sauvegarde ------------------------------------------------------

  // Derniere lecture (mini-player) + lecture aleatoire/repetition :
  // memorises pour survivre a un redemarrage de l'app.
  static const _keyLastTrackId = 'vinland_last_track_id';
  static const _keyLastQueueIds = 'vinland_last_queue_ids';
  static const _keyLastQueueChosen = 'vinland_last_queue_chosen';
  static const _keyLastSourceIds = 'vinland_last_source_ids';
  static const _keyLastQueueIndex = 'vinland_last_queue_index';
  static const _keyShuffleEnabled = 'vinland_shuffle_enabled';
  static const _keyLoopMode = 'vinland_loop_mode';

  /// Recharge le dernier titre joue (pour l'affichage dans le mini-player,
  /// sans relancer la lecture automatiquement) ainsi que les modes lecture
  /// aleatoire/repetition, a partir de la bibliotheque deja chargee depuis
  /// le cache local (pas besoin d'attendre la sync Navidrome).
  Future<void> restore(SharedPreferences prefs) async {
    isShuffled = prefs.getBool(_keyShuffleEnabled) ?? false;
    final loopName = prefs.getString(_keyLoopMode);
    if (loopName != null) {
      loopMode = LoopMode.values
          .firstWhere((m) => m.name == loopName, orElse: () => LoopMode.off);
    }

    final lastTrackId = prefs.getString(_keyLastTrackId);
    if (lastTrackId == null) return;
    final track = _tracks.findById(lastTrackId);
    if (track == null) return;

    final queueIds = prefs.getStringList(_keyLastQueueIds) ?? [];
    final sourceIds =
        prefs.getStringList(_keyLastSourceIds) ?? [lastTrackId, ...queueIds];
    // Compte sur les titres encore presents : un titre choisi disparu du
    // serveur ne doit pas faire passer un titre automatique pour choisi.
    final chosen = queueIds
        .take(prefs.getInt(_keyLastQueueChosen) ?? 0)
        .where((id) => _tracks.findById(id) != null)
        .length;
    _queue.restore(
      chosen: chosen,
      upcoming: queueIds.map(_tracks.findById).whereType<Track>().toList(),
      source: sourceIds.map(_tracks.findById).whereType<Track>().toList(),
    );
    currentTrack = track;
    onTrackLoading?.call(track);
    // isPlaying reste false : on affiche juste le dernier titre, on ne
    // relance pas un flux reseau tant que l'utilisateur n'a pas appuye play.
  }

  Future<void> _savePlaybackState() async {
    if (currentTrack == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastTrackId, currentTrack!.id);
    await prefs.setStringList(
        _keyLastQueueIds, _queue.upcoming.map((t) => t.id).toList());
    await prefs.setInt(_keyLastQueueChosen, _queue.chosenCount);
    await prefs.setStringList(
        _keyLastSourceIds, _queue.sourceOrder.map((t) => t.id).toList());
  }

  Future<void> _saveShuffleLoopState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShuffleEnabled, isShuffled);
    await prefs.setString(_keyLoopMode, loopMode.name);
  }

  /// La coupure du lecteur passe par un canal de plateforme (audio_service) :
  /// si le service audio est dans un mauvais etat (ex: coupure reseau au NAS,
  /// foreground service tue par l'OS), cet appel peut planter ou rester
  /// bloque indefiniment. Ne doit jamais empecher une deconnexion : tente
  /// avec un timeout, sans jamais propager d'erreur.
  Future<void> stopOutput() async {
    try {
      await _output.stop().timeout(const Duration(seconds: 2));
    } catch (e) {
      debugPrint('PlayerController: stop() a echoue/timeout: $e');
    }
  }

  /// Oublie tout (deconnexion) : titre, file, historique et etat sauvegarde.
  Future<void> reset() async {
    currentTrack = null;
    isPlaying = false;
    _queue.clear();
    _syncPreload();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyLastTrackId);
    await prefs.remove(_keyLastQueueIds);
    await prefs.remove(_keyLastQueueChosen);
    await prefs.remove(_keyLastSourceIds);
    await prefs.remove(_keyLastQueueIndex);
    await prefs.remove(_keyShuffleEnabled);
    await prefs.remove(_keyLoopMode);
  }

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(_onSettingsChanged);
    _stallWatchdog?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }
}
