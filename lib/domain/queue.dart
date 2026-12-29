import 'dart:math';

import '../models/track.dart';

/// File d'attente de lecture : titres a venir, ordre d'origine du contexte
/// lance (album, playlist, titres likes, artiste) et historique pour le
/// bouton "precedent". Logique pure, sans Flutter ni moteur audio, pour
/// pouvoir la tester exhaustivement (voir test/domain/queue_test.dart) --
/// c'est PlayerController qui decide quand l'appeler et quoi jouer ensuite.
///
/// Un seul titre a la fois est confie au moteur audio : next/previous/
/// shuffle sont geres ici, jamais delegues au shuffle natif de just_audio/
/// mpv (source du bug ou le titre affiche desynchronisait du titre
/// reellement joue, et ou le tout premier titre de "Titres likes" revenait
/// bien plus souvent que les autres a chaque fin de cycle melange).
class PlayQueue {
  PlayQueue({Random? random}) : _random = random ?? Random();

  final Random _random;

  /// Bornee pour ne pas grossir indefiniment sur une tres longue session
  /// d'ecoute.
  static const int maxHistory = 200;

  /// "Titres a venir", dans l'ordre d'ecoute -- visible/reordonnable par
  /// l'utilisateur (voir QueueScreen), completee par "Ajouter a la file
  /// d'attente". Ne contient JAMAIS le titre en cours.
  ///
  /// Toujours remplacee, jamais modifiee sur place : les Selector de
  /// QueueScreen/DesktopQueuePanel comparent cette liste par identite (un
  /// titre retire restait affiche jusqu'au prochain changement de titre).
  List<Track> upcoming = [];

  /// Les [chosenCount] premiers titres de [upcoming] ont ete choisis par
  /// l'utilisateur (« Ajouter a la file d'attente », « Lire ensuite »,
  /// glisser). Le reste est la suite automatique de l'album ou de la
  /// playlist. Les titres choisis passent donc toujours avant, et restent
  /// quand on lance autre chose.
  int get chosenCount => _chosenCount;
  int _chosenCount = 0;

  List<Track> get _chosen => upcoming.sublist(0, _chosenCount);

  // Ordre d'origine de la collection lancee : sert a regenerer `upcoming`
  // quand on (re)active le mode aleatoire ou quand la file est epuisee (on
  // reboucle sur ce meme contexte plutot que de s'arreter net, cf. retour
  // des beta-testeurs).
  List<Track> _sourceOrder = [];
  final List<Track> _history = [];

  List<Track> get sourceOrder => List.unmodifiable(_sourceOrder);
  List<Track> get history => List.unmodifiable(_history);
  bool get hasHistory => _history.isNotEmpty;

  void _pushHistory(Track track) {
    _history.add(track);
    if (_history.length > maxHistory) _history.removeAt(0);
  }

  /// Nouveau contexte : tout ce qui suit `track` dans `trackList` devient la
  /// suite automatique (melangee une fois si `shuffled`), et `trackList`
  /// devient l'ordre d'origine. Les titres choisis restent devant.
  /// L'historique repart de zero.
  void start(Track track, List<Track>? trackList, {required bool shuffled}) {
    _history.clear();
    _sourceOrder = trackList ?? [track];
    final startIndex = _sourceOrder.indexWhere((t) => t.id == track.id);
    // En aleatoire, toute la liste sauf le titre tape (comme reshuffle) : se
    // limiter a ce qui le suit laissait la file vide en tapant le dernier
    // titre d'une liste, et ne melangeait jamais ceux d'avant.
    final following = shuffled
        ? (_sourceOrder.where((t) => t.id != track.id).toList()
          ..shuffle(_random))
        : startIndex == -1
            ? const <Track>[]
            : _sourceOrder.sublist(startIndex + 1);
    upcoming = [..._chosen, ...following];
  }

  /// Titre suivant (retire de la file), `current` passant dans
  /// l'historique. File vide : la regenere depuis l'ordre d'origine au lieu
  /// de s'arreter net -- c'est le "reboucler sur la meme file" attendu par
  /// les beta-testeurs, que la lecture aleatoire soit active ou non (avant,
  /// ce rebouclage rejouait toujours le tout premier titre de la liste
  /// d'origine meme en mode aleatoire). Null s'il n'y a rien a jouer.
  Track? advance(Track? current, {required bool shuffled}) {
    if (upcoming.isEmpty) {
      if (_sourceOrder.isEmpty) return null;
      final playedIds = {if (current != null) current.id};
      var refill =
          _sourceOrder.where((t) => !playedIds.contains(t.id)).toList();
      if (refill.isEmpty) refill = List<Track>.of(_sourceOrder);
      if (shuffled) refill.shuffle(_random);
      upcoming = refill;
    }
    if (upcoming.isEmpty) return null;
    if (current != null) _pushHistory(current);
    final next = upcoming.first;
    removeAt(0);
    return next;
  }

  /// Saute directement au titre en position `index` : ce qui le precedait
  /// est abandonne (jamais joue, donc pas ajoute a l'historique). Sauter
  /// dans la suite automatique garde les titres choisis : ils passeront
  /// juste apres.
  Track? skipTo(int index, Track? current) {
    if (index < 0 || index >= upcoming.length) return null;
    if (current != null) _pushHistory(current);
    final target = upcoming[index];
    if (index < _chosenCount) {
      _chosenCount -= index + 1;
      upcoming = upcoming.sublist(index + 1);
    } else {
      upcoming = [..._chosen, ...upcoming.skip(index + 1)];
    }
    return target;
  }

  /// Revient au dernier titre de l'historique, `current` repassant en tete
  /// de file. Null si l'historique est vide.
  Track? back(Track? current) {
    if (_history.isEmpty) return null;
    if (current != null) {
      upcoming = [current, ...upcoming];
      // Doit rester le tout prochain titre, donc devant les titres choisis.
      if (_chosenCount > 0) _chosenCount++;
    }
    return _history.removeLast();
  }

  /// "Ajouter a la file d'attente" : apres les titres deja choisis, avant
  /// la suite automatique.
  void add(Track track) => _insertChosen(_chosenCount, track);

  /// "Lire ensuite" : en tete, donc juste apres le titre en cours. Pour
  /// plusieurs titres d'un coup (ex: un album entier), appeler dans l'ordre
  /// inverse voulu.
  void insertNext(Track track) => _insertChosen(0, track);

  void _insertChosen(int index, Track track) {
    upcoming = [...upcoming]..insert(index, track);
    _chosenCount++;
  }

  void removeAt(int index) {
    if (index < 0 || index >= upcoming.length) return;
    if (index < _chosenCount) _chosenCount--;
    upcoming = [...upcoming]..removeAt(index);
  }

  /// Retire tous les titres choisis, la suite automatique reste.
  void clearChosen() {
    upcoming = upcoming.sublist(_chosenCount);
    _chosenCount = 0;
  }

  /// [newIndex] est la position finale du titre (convention de
  /// ReorderableListView.onReorderItem, utilisee par QueueReorderableList
  /// depuis le passage a Flutter 3.47) : pas de "newIndex -= 1" a faire ici,
  /// sinon un titre glisse vers le bas atterrit une place trop haut.
  ///
  /// [chosen] : dans quelle partie le titre est depose. Indispensable a la
  /// limite entre les deux, ou la position seule ne suffit pas.
  void reorder(int oldIndex, int newIndex, {bool? chosen}) {
    if (oldIndex < 0 || oldIndex >= upcoming.length) return;
    final item = upcoming[oldIndex];
    final wasChosen = oldIndex < _chosenCount;
    removeAt(oldIndex);
    final target = newIndex.clamp(0, upcoming.length);
    final becomesChosen = target < _chosenCount ||
        (target == _chosenCount && (chosen ?? wasChosen));
    upcoming = [...upcoming]..insert(target, item);
    if (becomesChosen) _chosenCount++;
  }

  /// Regenere la partie "contexte" de la file (ce qui reste de l'ordre
  /// d'origine a jouer) -- melangee si `shuffled`, ordre d'origine sinon --
  /// en preservant en tete, inchanges, les titres choisis, puis ceux qui ne
  /// font pas partie de ce contexte (file recue d'un autre appareil).
  void reshuffle({required bool shuffled, Track? current}) {
    final playedIds = {
      ..._history.map((t) => t.id),
      if (current != null) current.id,
    };
    final contextRemainder =
        _sourceOrder.where((t) => !playedIds.contains(t.id)).toList();
    if (shuffled) contextRemainder.shuffle(_random);
    final outsideContext = upcoming
        .skip(_chosenCount)
        .where((t) => !_sourceOrder.any((s) => s.id == t.id));
    upcoming = [..._chosen, ...outsideContext, ...contextRemainder];
  }

  /// Remplace la file telle quelle (file de l'hote recue en Jam), sans
  /// toucher a l'ordre d'origine ni a l'historique.
  void replaceUpcoming(List<Track> tracks, {int chosen = 0}) {
    upcoming = tracks;
    _chosenCount = chosen.clamp(0, tracks.length);
  }

  /// Restaure une file sauvegardee (redemarrage de l'app).
  void restore(
      {required List<Track> upcoming,
      required List<Track> source,
      int chosen = 0}) {
    replaceUpcoming(upcoming, chosen: chosen);
    _sourceOrder = source;
  }

  void clear() {
    replaceUpcoming([]);
    _sourceOrder = [];
    _history.clear();
  }
}

/// Vrai si [next] suit directement [previous] sur le meme album (piste
/// suivante, ou premiere piste du disque suivant). Ces titres ne sont jamais
/// fondus l'un dans l'autre : sur un live, un mix ou un album concept, la
/// fin d'un titre EST le debut du suivant, et un fondu y creuserait un trou
/// de volume en plein morceau. Subsonic n'expose pas le tag « gapless »,
/// l'ordre de l'album est le seul indice fiable.
bool continuesOnDisc(Track previous, Track next) {
  if (previous.albumId == null || previous.albumId != next.albumId) {
    return false;
  }
  final a = previous.trackNumber;
  final b = next.trackNumber;
  if (a == null || b == null) return false;
  final discA = previous.discNumber ?? 1;
  final discB = next.discNumber ?? 1;
  return (discA == discB && b == a + 1) || (discB == discA + 1 && b == 1);
}
