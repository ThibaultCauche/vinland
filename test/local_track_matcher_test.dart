import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/local_track_matcher.dart';
import 'package:vinland/models/discovered_track.dart';
import 'package:vinland/models/track.dart';

Track _localTrack({
  required String title,
  required String artist,
  required String album,
}) =>
    Track(
      id: 'local-$title',
      title: title,
      artist: artist,
      album: album,
      duration: const Duration(minutes: 3),
      filePath: '/music/$title.mp3',
    );

DiscoveredTrack _discoveredTrack({
  required String title,
  required String artistName,
  required String albumName,
}) =>
    DiscoveredTrack(
      id: 1,
      title: title,
      artistName: artistName,
      albumName: albumName,
    );

void main() {
  group('findLocalTrackMatch', () {
    test(
        'trouve le titre local meme quand Deezer ne fournit pas '
        "d'artiste (bug reel : ces albums n'avaient jamais d'options "
        'meme quand le titre etait sur le NAS)', () {
      final local = [
        _localTrack(
            title: 'Kissing the machine',
            artist: '美波',
            album: 'Kissing the machine'),
      ];
      final discovered = _discoveredTrack(
        title: 'Kissing the machine',
        artistName: 'Inconnu',
        albumName: 'Inconnu',
      );

      expect(findLocalTrackMatch(discovered, local), isNotNull);
    });

    test('matche normalement quand l\'artiste Deezer est connu', () {
      final local = [
        _localTrack(
            title: 'One More Time', artist: 'Daft Punk', album: 'Discovery'),
      ];
      final discovered = _discoveredTrack(
        title: 'One More Time',
        artistName: 'Daft Punk',
        albumName: 'Discovery',
      );

      expect(findLocalTrackMatch(discovered, local), isNotNull);
    });

    test('ne matche pas un titre different meme si l\'artiste est inconnu', () {
      final local = [
        _localTrack(
            title: 'Un tout autre titre',
            artist: 'Un autre artiste',
            album: 'Inconnu'),
      ];
      final discovered = _discoveredTrack(
        title: 'Kissing the machine',
        artistName: 'Inconnu',
        albumName: 'Inconnu',
      );

      expect(findLocalTrackMatch(discovered, local), isNull);
    });

    test(
        'un titre telecharge sous l etiquette de son single est reconnu sur '
        'la page de l album complet (GTA VI : RHYNO restait a telecharger)',
        () {
      final local = [
        _localTrack(
            title: 'RHYNO (from GTAVI: The Album)',
            artist: 'Travis Scott',
            album: 'RHYNO (from GTAVI: The Album)'),
      ];
      final dt = _discoveredTrack(
          title: 'RHYNO',
          artistName: 'Travis Scott',
          albumName: 'Grand Theft Auto VI: The Album (Deluxe Edition)');

      expect(findLocalTrackMatch(dt, local)?.id,
          'local-RHYNO (from GTAVI: The Album)');
    });

    test('un meme titre sur un autre vrai album n est pas rattache', () {
      final local = [
        _localTrack(
            title: 'Intro', artist: 'Travis Scott', album: 'Astroworld'),
      ];
      final dt = _discoveredTrack(
          title: 'Intro',
          artistName: 'Travis Scott',
          albumName: 'Grand Theft Auto VI: The Album (Deluxe Edition)');

      expect(findLocalTrackMatch(dt, local), isNull);
    });

    group('etiquettes reelles du NAS pour l album GTA VI', () {
      final local = [
        _localTrack(
            title: 'RHYNO (from GTAVI: The Album)',
            artist: 'Travis Scott/Grand Theft Auto VI',
            album: 'RHYNO (from GTAVI: The Album)'),
        _localTrack(
            title: 'Macacoa 2000 (from GTAVI: The Album)',
            artist: 'Rauw Alejandro/Grand Theft Auto VI',
            album: 'Macacoa 2000 (from GTAVI: The Album)'),
        _localTrack(
            title: 'Flower In A Hurricane (feat. Tame Impala, SZA, King '
                'Gizzard & the Lizard Wizard) [From GTAVI: Original Score]',
            artist: 'Justice/Tame Impala/SZA/Grand Theft Auto VI/King '
                'Gizzard & The Lizard Wizard',
            album: 'Flower In A Hurricane (feat. Tame Impala, SZA, King '
                'Gizzard & the Lizard Wizard) [From GTAVI: Original Score]'),
      ];

      // Tracklist d'un album Deezer : l'album de chaque titre n'y est pas
      // toujours renseigne ('Inconnu'), et l'artiste peut etre le premier
      // ou un autre des artistes.
      for (final albumName in [
        'Inconnu',
        'Grand Theft Auto VI: The Album (Deluxe Edition)',
      ]) {
        test('album Deezer « $albumName »', () {
          expect(
              findLocalTrackMatch(
                      _discoveredTrack(
                          title: 'RHYNO',
                          artistName: 'Travis Scott',
                          albumName: albumName),
                      local)
                  ?.title,
              startsWith('RHYNO'));
          expect(
              findLocalTrackMatch(
                      _discoveredTrack(
                          title: 'Macacoa 2000',
                          artistName: 'Rauw Alejandro',
                          albumName: albumName),
                      local)
                  ?.title,
              startsWith('Macacoa'));
          expect(
              findLocalTrackMatch(
                      _discoveredTrack(
                          title: 'Flower In A Hurricane (feat. Tame Impala, '
                              'SZA, King Gizzard & the Lizard Wizard)',
                          artistName: 'Justice',
                          albumName: albumName),
                      local)
                  ?.title,
              startsWith('Flower'));
          expect(
              findLocalTrackMatch(
                      _discoveredTrack(
                          title: 'Flower In A Hurricane',
                          artistName: 'SZA',
                          albumName: albumName),
                      local)
                  ?.title,
              startsWith('Flower'));
        });
      }
    });
  });
}
