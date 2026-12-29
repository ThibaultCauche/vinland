import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/services/import_matcher.dart';

Track _track(String id, String title,
        {String artist = 'Daft Punk', String album = 'Discovery'}) =>
    Track(
      id: id,
      title: title,
      artist: artist,
      album: album,
      duration: const Duration(minutes: 3),
      filePath: '/musique/$id.mp3',
    );

void main() {
  final matcher = ImportMatcher([
    _track('1', 'One More Time'),
    _track('2', 'Under Pressure', artist: 'Queen', album: 'Greatest Hits'),
    _track('3', 'Under Pressure', artist: 'Queen', album: 'Hot Space'),
    _track('4', 'Get Lucky (feat. Pharrell Williams)',
        artist: 'Daft Punk/Pharrell Williams'),
    _track('5', 'Take Me as I Am', artist: 'FM Static'),
    _track('6', 'Somewhere Only We Know', artist: 'Keane'),
  ]);

  String? idOf(String title, String artist, {String album = ''}) =>
      matcher.match(title, artist, album: album)?.track.id;

  test('titre et artiste identiques, accents et casse ignores', () {
    expect(idOf('ONE MORE TIME', 'daft punk'), '1');
    expect(matcher.match('One More Time', 'Daft Punk')!.confidence, 1);
  });

  test('l\'album de l\'export departage deux versions', () {
    expect(idOf('Under Pressure', 'Queen', album: 'Hot Space'), '3');
  });

  test('plusieurs artistes colles dans l\'export', () {
    expect(idOf('Under Pressure', 'Queen,David Bowie'), isNotNull);
  });

  test('« feat. » ou faute legere', () {
    expect(idOf('Get Lucky - Radio Edit', 'Daft Punk'), '4');
    expect(idOf('Somewere Only We Know', 'Keane'), '6');
  });

  test('jamais un autre titre ni un autre artiste', () {
    expect(idOf('Take Me', 'FM Static'), isNull);
    expect(idOf('One More Time', 'Britney Spears'), isNull);
    expect(idOf('', 'Queen'), isNull);
  });
}
