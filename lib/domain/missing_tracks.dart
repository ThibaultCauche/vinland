import 'dart:convert';
import 'dart:io';

import '../models/playlist.dart';
import '../models/track.dart';

/// Titres « manquants » : importes d'une autre plateforme mais introuvables
/// sur le NAS. Chacun est une map simple (enregistree telle quelle) :
/// - `title`, `artist`, `album`, `dateAdded` ;
/// - `liked` : vient des titres likes. Absent = vrai (avant l'import des
///   playlists, un titre manquant venait toujours des likes) ;
/// - `playlists` : playlist (id serveur, sinon id local) -> place d'origine
///   du titre dans cette playlist, pour l'y afficher et l'y remettre une fois
///   retrouve.
typedef MissingTrack = Map<String, dynamic>;

bool isMissingLiked(MissingTrack m) => m['liked'] != false;

Map<String, int> missingPlaylistsOf(MissingTrack m) => {
      for (final e in ((m['playlists'] as Map?) ?? const {}).entries)
        if (e.value is num) e.key.toString(): (e.value as num).toInt(),
    };

/// Deux entrees du meme titre (la liste relue du compte cree de nouvelles
/// maps : l'identite ne suffit pas).
bool isSameMissing(MissingTrack a, MissingTrack b) => _keyOf(a) == _keyOf(b);

String _keyOf(MissingTrack m) =>
    '${m['title']}\u0000${m['artist']}\u0000${m['album']}';

/// Ajoute [additions] a [existing] sans doublon : un titre deja connu gagne
/// les playlists (et le like) qui lui manquaient.
void mergeMissingTracks(
    List<MissingTrack> existing, Iterable<MissingTrack> additions) {
  final byKey = {for (final m in existing) _keyOf(m): m};
  for (final t in additions) {
    final known = byKey[_keyOf(t)];
    if (known == null) {
      existing.add(t);
      byKey[_keyOf(t)] = t;
      continue;
    }
    if (!isMissingLiked(known) && isMissingLiked(t)) {
      known['liked'] = true;
      known['dateAdded'] = t['dateAdded'];
    }
    final playlists = {...missingPlaylistsOf(t), ...missingPlaylistsOf(known)};
    if (playlists.isNotEmpty) known['playlists'] = playlists;
  }
}

/// Place d'origine de [m] dans [playlist], null s'il n'en vient pas.
int? _positionIn(MissingTrack m, Playlist playlist) {
  final places = missingPlaylistsOf(m);
  return places[playlist.serverId] ?? places[playlist.id];
}

/// Titres de [playlist] avec ses titres manquants a leur place, pour
/// l'affichage seulement (voir likedWithMissing).
List<Track> playlistWithMissing(
    Playlist playlist, List<Track> tracks, List<MissingTrack> missing) {
  final placed = [
    for (final m in missing)
      if (_positionIn(m, playlist) case final position?) (position, m),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  if (placed.isEmpty) return tracks;
  final out = List.of(tracks);
  // Dans l'ordre des places : chaque titre manquant deja insere decale les
  // suivants comme dans la playlist d'origine.
  for (final (position, m) in placed) {
    out.insert(
        position.clamp(0, out.length),
        Track(
          id: 'missing:${m['title']}:${m['artist']}:${m['album']}',
          title: (m['title'] ?? '').toString(),
          artist: (m['artist'] ?? '').toString(),
          album: (m['album'] ?? '').toString(),
          duration: Duration.zero,
        ));
  }
  return out;
}

/// Ou inserer dans `playlist.trackIds` le titre qui remplace [entry] : sa
/// place d'origine, moins les titres encore manquants avant lui.
int? resolvedIndexIn(
    Playlist playlist, MissingTrack entry, List<MissingTrack> missing) {
  final position = _positionIn(entry, playlist);
  if (position == null) return null;
  final missingBefore = missing.where((m) {
    if (isSameMissing(m, entry)) return false;
    final p = _positionIn(m, playlist);
    return p != null && p < position;
  }).length;
  return (position - missingBefore).clamp(0, playlist.trackIds.length);
}

/// Liste compressee pour le compte Navidrome (voir ProfileMirror) : elle est
/// relue avec chaque liste de playlists, un import de 2 000 titres
/// peserait sinon plusieurs centaines de Ko a chaque fois.
Map<String, dynamic> packMissingTracks(List<MissingTrack> missing) =>
    {'gz': base64.encode(gzip.encode(utf8.encode(jsonEncode(missing))))};

/// Null si illisible.
List<MissingTrack>? unpackMissingTracks(Map<String, dynamic> data) {
  try {
    final json = jsonDecode(
        utf8.decode(gzip.decode(base64.decode(data['gz'] as String))));
    return [
      for (final m in json as List) Map<String, dynamic>.from(m as Map),
    ];
  } catch (_) {
    return null;
  }
}
