import '../models/discovered_album.dart';
import '../models/discovered_track.dart';
import '../models/track.dart';
import '../services/local_track_matcher.dart';
import '../services/matching_service.dart';

/// Un artiste suivi : Vinland regarde régulièrement ses sorties sur Deezer
/// et prévient (voire télécharge tout seul) quand il en sort une nouvelle.
class FollowedArtist {
  final int deezerId;
  final String name;
  final String? pictureUrl;
  final DateTime followedAt;

  /// Télécharger tout seul les nouvelles sorties sur le NAS (désactivé par
  /// défaut : rien n'arrive sur le NAS commun sans l'avoir demandé).
  final bool autoDownload;

  /// Sorties déjà connues (ids d'albums Deezer) : tout ce qui existait au
  /// moment de l'abonnement, puis chaque nouveauté signalée.
  final Set<int> knownReleaseIds;

  const FollowedArtist({
    required this.deezerId,
    required this.name,
    this.pictureUrl,
    required this.followedAt,
    this.autoDownload = false,
    this.knownReleaseIds = const {},
  });

  FollowedArtist copyWith({bool? autoDownload, Set<int>? knownReleaseIds}) =>
      FollowedArtist(
        deezerId: deezerId,
        name: name,
        pictureUrl: pictureUrl,
        followedAt: followedAt,
        autoDownload: autoDownload ?? this.autoDownload,
        knownReleaseIds: knownReleaseIds ?? this.knownReleaseIds,
      );

  Map<String, dynamic> toJson() => {
        'deezerId': deezerId,
        'name': name,
        'pictureUrl': pictureUrl,
        'followedAt': followedAt.toIso8601String(),
        'autoDownload': autoDownload,
        'knownReleaseIds': knownReleaseIds.toList(),
      };

  static FollowedArtist? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['deezerId'];
    final name = json['name'];
    if (id is! int || name is! String) return null;
    return FollowedArtist(
      deezerId: id,
      name: name,
      pictureUrl: json['pictureUrl'] as String?,
      followedAt: DateTime.tryParse('${json['followedAt']}') ?? DateTime.now(),
      autoDownload: json['autoDownload'] == true,
      knownReleaseIds: {
        for (final v in (json['knownReleaseIds'] as List? ?? const []))
          if (v is int) v,
      },
    );
  }
}

/// Une nouvelle sortie d'un artiste suivi, à montrer dans « Artistes ».
class NewRelease {
  final int albumId;
  final int artistId;
  final String artistName;
  final String title;
  final String? coverUrl;
  final String? releaseDate;
  final String? recordType;
  final DateTime foundAt;
  final bool seen;

  const NewRelease({
    required this.albumId,
    required this.artistId,
    required this.artistName,
    required this.title,
    this.coverUrl,
    this.releaseDate,
    this.recordType,
    required this.foundAt,
    this.seen = false,
  });

  factory NewRelease.fromAlbum(
          DiscoveredAlbum album, FollowedArtist artist, DateTime now) =>
      NewRelease(
        albumId: album.id,
        artistId: artist.deezerId,
        artistName: artist.name,
        title: album.title,
        coverUrl: album.coverBigUrl ?? album.coverUrl,
        releaseDate: album.releaseDate,
        recordType: album.recordType,
        foundAt: now,
      );

  NewRelease markSeen() => NewRelease(
        albumId: albumId,
        artistId: artistId,
        artistName: artistName,
        title: title,
        coverUrl: coverUrl,
        releaseDate: releaseDate,
        recordType: recordType,
        foundAt: foundAt,
        seen: true,
      );

  /// « Album », « EP » ou « Single ».
  String get kindLabel => switch (recordType) {
        'single' => 'Single',
        'ep' => 'EP',
        'compile' => 'Compilation',
        _ => 'Album',
      };

  DiscoveredAlbum toDiscoveredAlbum() => DiscoveredAlbum(
        id: albumId,
        title: title,
        artistName: artistName,
        artistId: artistId,
        coverUrl: coverUrl,
        coverBigUrl: coverUrl,
        releaseDate: releaseDate,
        recordType: recordType,
      );

  Map<String, dynamic> toJson() => {
        'albumId': albumId,
        'artistId': artistId,
        'artistName': artistName,
        'title': title,
        'coverUrl': coverUrl,
        'releaseDate': releaseDate,
        'recordType': recordType,
        'foundAt': foundAt.toIso8601String(),
        'seen': seen,
      };

  static NewRelease? fromJson(Object? json) {
    if (json is! Map) return null;
    final albumId = json['albumId'];
    final artistId = json['artistId'];
    if (albumId is! int || artistId is! int) return null;
    return NewRelease(
      albumId: albumId,
      artistId: artistId,
      artistName: '${json['artistName'] ?? ''}',
      title: '${json['title'] ?? ''}',
      coverUrl: json['coverUrl'] as String?,
      releaseDate: json['releaseDate'] as String?,
      recordType: json['recordType'] as String?,
      foundAt: DateTime.tryParse('${json['foundAt']}') ?? DateTime.now(),
      seen: json['seen'] == true,
    );
  }
}

/// Une sortie compte comme « nouvelle » si on ne la connaissait pas ET
/// qu'elle est sortie il y a moins de [window] (ou n'a pas de date). Sans
/// la limite de date, un vieil album ajouté tardivement sur Deezer serait
/// annoncé comme une nouveauté.
List<DiscoveredAlbum> detectNewReleases(
  FollowedArtist artist,
  List<DiscoveredAlbum> albums,
  DateTime now, {
  Duration window = const Duration(days: 45),
}) {
  final since = now.subtract(window);
  return [
    for (final a in albums)
      if (!artist.knownReleaseIds.contains(a.id) &&
          a.recordType != 'compile' &&
          _releasedAfter(a.releaseDate, since))
        a,
  ];
}

bool _releasedAfter(String? raw, DateTime since) {
  if (raw == null || raw.isEmpty) return true;
  final date = DateTime.tryParse(raw);
  if (date == null) return true;
  return !date.isBefore(since);
}

/// Ordre de priorité pour le téléchargement de toute une discographie : les
/// albums d'abord, puis les EP, puis les singles. Un single repris sur un
/// album est ainsi gardé dans sa version album (le doublon est écarté).
int releasePriority(String? recordType) => switch (recordType) {
      'album' || null => 0,
      'ep' => 1,
      'single' => 2,
      _ => 3,
    };

/// Un titre à télécharger, avec le nom de l'album où le ranger sur le NAS.
class PlannedDownload {
  final DiscoveredTrack track;
  final String? album;
  const PlannedDownload(this.track, this.album);

  Map<String, dynamic> toJson() => {
        'id': track.id,
        'title': track.title,
        'artist': track.artistName,
        'album': album,
      };

  static PlannedDownload? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final title = json['title'];
    final artist = json['artist'];
    if (id is! int || title is! String || artist is! String) return null;
    final album = json['album'] as String?;
    return PlannedDownload(
      DiscoveredTrack(
          id: id, title: title, artistName: artist, albumName: album ?? ''),
      album,
    );
  }
}

/// Titres d'une discographie absents du NAS, sans doublon (même titre sur
/// un single et sur l'album : gardé une fois, version album).
///
/// [releases] : chaque sortie avec sa tracklist, dans n'importe quel ordre.
List<PlannedDownload> planMissingTracks(
  List<(DiscoveredAlbum, List<DiscoveredTrack>)> releases,
  List<Track> localTracks,
) {
  final sorted = [...releases]..sort((a, b) {
      final byType = releasePriority(a.$1.recordType)
          .compareTo(releasePriority(b.$1.recordType));
      if (byType != 0) return byType;
      // Plus ancien d'abord : la version originale plutôt qu'une réédition.
      return (a.$1.releaseDate ?? '').compareTo(b.$1.releaseDate ?? '');
    });
  final seen = <String>{};
  final planned = <PlannedDownload>[];
  for (final (album, tracks) in sorted) {
    for (final t in tracks) {
      final key = MatchingService.normalize(t.title);
      if (!seen.add(key)) continue;
      if (findLocalTrackMatch(t, localTracks) != null) continue;
      planned.add(PlannedDownload(
          t,
          album.title == 'Inconnu' || album.title.isEmpty
              ? null
              : album.title));
    }
  }
  return planned;
}

/// Artistes de la bibliothèque (section « Artistes ») : un par nom, avec
/// leur nombre de titres sur le NAS, triés par nom. Les artistes suivis
/// sans aucun titre sur le NAS sont ajoutés aussi.
class LibraryArtist {
  final String name;
  final int trackCount;
  final String? coverPath;
  final bool followed;
  const LibraryArtist(
      {required this.name,
      required this.trackCount,
      this.coverPath,
      this.followed = false});
}

List<LibraryArtist> libraryArtists(
    List<Track> tracks, List<FollowedArtist> follows) {
  final byKey = <String, (String, int, String?)>{};
  for (final t in tracks) {
    final name = (t.albumArtist?.trim().isNotEmpty ?? false)
        ? t.albumArtist!.trim()
        : t.artist.trim();
    if (name.isEmpty || name == 'Inconnu') continue;
    final key = MatchingService.normalize(name);
    final current = byKey[key];
    byKey[key] = current == null
        ? (name, 1, t.coverPath)
        : (current.$1, current.$2 + 1, current.$3 ?? t.coverPath);
  }
  final followedKeys = {
    for (final f in follows) MatchingService.normalize(f.name): f
  };
  final result = [
    for (final e in byKey.entries)
      LibraryArtist(
        name: e.value.$1,
        trackCount: e.value.$2,
        coverPath: e.value.$3,
        followed: followedKeys.containsKey(e.key),
      ),
    for (final f in follows)
      if (!byKey.containsKey(MatchingService.normalize(f.name)))
        LibraryArtist(
            name: f.name,
            trackCount: 0,
            coverPath: f.pictureUrl,
            followed: true),
  ];
  result.sort((a, b) => MatchingService.normalize(a.name)
      .compareTo(MatchingService.normalize(b.name)));
  return result;
}
