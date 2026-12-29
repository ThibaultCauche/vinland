import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/domain/liked_tracks.dart';
import 'package:vinland/domain/missing_tracks.dart';
import 'package:vinland/models/playlist.dart';
import 'package:vinland/models/track.dart';

MissingTrack missing(String title, {bool? liked, Map<String, int>? at}) => {
      'title': title,
      'artist': 'A',
      'album': '',
      'dateAdded': '2026-01-01T00:00:00.000',
      if (liked != null) 'liked': liked,
      if (at != null) 'playlists': at,
    };

void main() {
  // Playlist d'origine : a, X, b, Y, Z, c.
  final playlist = Playlist(
      id: 'local', serverId: 'srv', name: 'P', trackIds: ['a', 'b', 'c']);
  final tracks = [
    for (final id in ['a', 'b', 'c'])
      Track(
          id: id,
          title: id,
          artist: '',
          album: '',
          duration: Duration.zero,
          filePath: '/$id.mp3'),
  ];
  List<MissingTrack> xyz() => [
        missing('Z', liked: false, at: {'srv': 4}),
        missing('X', liked: false, at: {'srv': 1}),
        missing('Y', liked: false, at: {'local': 3}),
      ];

  test('les titres manquants s\'affichent a leur place d\'origine', () {
    final shown = playlistWithMissing(playlist, tracks, xyz());
    expect(shown.map((t) => t.title), ['a', 'X', 'b', 'Y', 'Z', 'c']);
    expect(shown.where((t) => t.isPlaceholder), hasLength(3));
  });

  test('un titre retrouve reprend sa place parmi les vrais titres', () {
    final list = xyz();
    expect(resolvedIndexIn(playlist, list[0], list), 2); // Z : apres b
    expect(resolvedIndexIn(playlist, list[1], list), 1); // X : apres a
    final other = Playlist(id: 'autre', name: 'Q');
    expect(resolvedIndexIn(other, list[0], list), isNull);
  });

  test('un titre manquant d\'une playlist n\'apparait pas dans les likes', () {
    final shown = likedWithMissing(<Track>[], [
      missing('ancien import'),
      missing('like', liked: true),
      missing('playlist', liked: false),
    ]);
    expect(shown.map((t) => t.title), ['ancien import', 'like']);
  });

  test('le meme titre dans deux imports garde like et playlists', () {
    final list = [
      missing('X', liked: false, at: {'p1': 2})
    ];
    mergeMissingTracks(list, [
      missing('X', liked: false, at: {'p2': 5}),
      missing('X', liked: true),
      missing('N'),
    ]);
    expect(list, hasLength(2));
    expect(isMissingLiked(list.first), isTrue);
    expect(missingPlaylistsOf(list.first), {'p1': 2, 'p2': 5});
  });

  test('la liste compressee pour le compte se relit a l\'identique', () {
    final list = xyz();
    expect(unpackMissingTracks(packMissingTracks(list)), list);
    expect(unpackMissingTracks({'gz': 'abîmé'}), isNull);
    final big = [for (var i = 0; i < 2000; i++) missing('Titre $i')];
    final size = (packMissingTracks(big)['gz'] as String).length;
    expect(size, lessThan(60 * 1024));
  });
}
