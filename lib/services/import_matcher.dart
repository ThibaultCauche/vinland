import '../models/track.dart';
import 'matching_service.dart';

/// Retrouve sur le NAS les titres d'un export (Spotify, YouTube Music...).
/// La bibliotheque est preparee une seule fois : un compte entier (des
/// milliers de titres) se compare en quelques secondes.
class ImportMatcher {
  ImportMatcher(Iterable<Track> library) {
    for (final track in library) {
      if (track.isPlaceholder) continue;
      final entry = _Entry(track);
      _byTitle.putIfAbsent(entry.title, () => []).add(entry);
      _byCore.putIfAbsent(entry.core, () => []).add(entry);
      _byArtist.putIfAbsent(track.artist, () => []).add(entry);
    }
  }

  final _byTitle = <String, List<_Entry>>{};
  final _byCore = <String, List<_Entry>>{};
  final _byArtist = <String, List<_Entry>>{};

  /// Titres du NAS dont l'artiste correspond, par nom d'artiste cherche.
  final _artistCache = <String, List<_Entry>>{};

  /// [confidence] : 1 (titre exact), 0.95 (meme titre sans « feat. »,
  /// « remaster »...), 0.88 (titre tres proche). Null si rien de sur.
  ({Track track, double confidence})? match(String title, String artist,
      {String album = ''}) {
    // Certains exports collent tous les artistes (« Queen,David Bowie ») :
    // on essaie le champ entier, puis le premier nom.
    final first = artist.split(RegExp(r'[,;/]')).first.trim();
    final artists = {artist, if (first.isNotEmpty) first};
    final wantedAlbum = MatchingService.normalize(album);

    Track? pick(List<_Entry>? candidates, {required bool strict}) {
      if (candidates == null) return null;
      Track? found;
      for (final c in candidates) {
        if (!artists.any((a) =>
            MatchingService.artistsMatch(a, c.track.artist, strict: strict))) {
          continue;
        }
        // Meme titre sur plusieurs albums : celui de l'export d'abord.
        if (wantedAlbum.isNotEmpty &&
            MatchingService.normalize(c.track.album) == wantedAlbum) {
          return c.track;
        }
        found ??= c.track;
      }
      return found;
    }

    final normalized = MatchingService.normalize(title);
    if (normalized.isEmpty) return null;
    final exact = pick(_byTitle[normalized], strict: false);
    if (exact != null) return (track: exact, confidence: 1);

    final core = MatchingService.coreTitle(title);
    if (core.isEmpty) return null;
    final sameCore = pick(_byCore[core], strict: true);
    if (sameCore != null) return (track: sameCore, confidence: 0.95);

    final words = MatchingService.removeStopWords(core);
    if (words.length <= 5) return null;
    for (final name in artists) {
      for (final c in _ofArtist(name)) {
        if (_isNearTitle(core, words, c)) {
          return (track: c.track, confidence: 0.88);
        }
      }
    }
    return null;
  }

  List<_Entry> _ofArtist(String artist) => _artistCache.putIfAbsent(
      artist,
      () => [
            for (final e in _byArtist.entries)
              if (MatchingService.artistsMatch(artist, e.key, strict: true))
                ...e.value,
          ]);

  static bool _isNearTitle(String core, String words, _Entry c) {
    if (c.words.isEmpty ||
        MatchingService.jaroWinkler(words, c.words) <= 0.95) {
      return false;
    }
    // « Take me » n'est pas « Take me as I am ».
    final shorter = core.length < c.core.length ? core : c.core;
    final longer = core.length < c.core.length ? c.core : core;
    return !(longer.contains(shorter) && shorter.length < longer.length * 0.8);
  }
}

class _Entry {
  _Entry(this.track)
      : title = MatchingService.normalize(track.title),
        core = MatchingService.coreTitle(track.title);

  final Track track;
  final String title;
  final String core;
  late final words = MatchingService.removeStopWords(core);
}
