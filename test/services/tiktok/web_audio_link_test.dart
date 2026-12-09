import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/tiktok/web_audio_link.dart';

void main() {
  group('extractWebAudioUrl', () {
    test('liens YouTube ramenes a watch?v=ID', () {
      for (final raw in [
        'https://youtu.be/dQw4w9WgXcQ?si=abc',
        'regarde https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1 !',
        'https://m.youtube.com/watch?v=dQw4w9WgXcQ',
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ&feature=share',
        'https://youtube.com/shorts/dQw4w9WgXcQ?feature=share',
      ]) {
        expect(extractWebAudioUrl(raw).toString(),
            'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
            reason: raw);
      }
    });

    test('lien SoundCloud sans parametres de suivi', () {
      expect(
          extractWebAudioUrl(
                  'Écoute https://soundcloud.com/artiste/mon-son?si=123&utm_source=x')
              .toString(),
          'https://soundcloud.com/artiste/mon-son');
    });

    test('autres liens ignores', () {
      expect(extractWebAudioUrl('https://www.youtube.com.evil.com/watch?v=x'),
          isNull);
      expect(extractWebAudioUrl('https://evil.com/youtube.com'), isNull);
      expect(extractWebAudioUrl('https://www.youtube.com/'), isNull);
      expect(extractWebAudioUrl('https://soundcloud.com/'), isNull);
      expect(extractWebAudioUrl('pas de lien'), isNull);
    });
  });

  group('splitWebTitle', () {
    test('Artiste - Titre (Clip officiel)', () {
      final r = splitWebTitle('Vink - Trop tard (Clip Officiel)', 'VinkVEVO');
      expect(r.title, 'Trop tard');
      expect(r.artist, 'Vink');
    });

    test('sans tiret : artiste = chaine nettoyee', () {
      final r = splitWebTitle('Trop tard [Official Audio]', 'Vink - Topic');
      expect(r.title, 'Trop tard');
      expect(r.artist, 'Vink');
    });

    test('SoundCloud : « Titre by Artiste »', () {
      final r = splitWebTitle('Mon son by DJ Truc', 'DJ Truc',
          source: WebAudioSource.soundcloud);
      expect(r.title, 'Mon son');
      expect(r.artist, 'DJ Truc');
    });

    test('feat garde dans le titre', () {
      final r = splitWebTitle('A - B (feat. C) | Prod X', 'A');
      expect(r.title, 'B (feat. C)');
      expect(r.artist, 'A');
    });
  });

  test('parseWebAudioOEmbed', () {
    final info = parseWebAudioOEmbed(
      Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
      WebAudioSource.youtube,
      '{"title":"Vink - Trop tard (Official Video)","author_name":"Vink",'
      '"thumbnail_url":"https://i.ytimg.com/x.jpg"}',
    )!;
    expect(info.title, 'Trop tard');
    expect(info.artist, 'Vink');
    expect(info.thumbnailUrl, 'https://i.ytimg.com/x.jpg');
    expect(
        parseWebAudioOEmbed(
            Uri.parse('https://x'), WebAudioSource.youtube, 'pas du json'),
        isNull);
  });
}
