import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/tiktok/tiktok_video.dart';

String _page(Map<String, dynamic> itemStruct) {
  final data = {
    '__DEFAULT_SCOPE__': {
      'webapp.video-detail': {
        'itemInfo': {'itemStruct': itemStruct},
      },
    },
  };
  return '<html><head></head><body>'
      '<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" '
      'type="application/json">${jsonEncode(data)}</script>'
      '</body></html>';
}

void main() {
  group('extractTikTokUrl', () {
    test('trouve le lien court au milieu du texte partage', () {
      final url = extractTikTokUrl(
          'Regarde cette vidéo de @dj sur TikTok ! https://vm.tiktok.com/ZMabc123/ '
          'Télécharge TikTok pour voir plus.');
      expect(url.toString(), 'https://vm.tiktok.com/ZMabc123/');
    });

    test('lien long seul', () {
      final url = extractTikTokUrl(
          'https://www.tiktok.com/@dj/video/7301234567890123456?is_from_webapp=1');
      expect(url?.host, 'www.tiktok.com');
      expect(tikTokVideoIdFromUrl(url!), '7301234567890123456');
    });

    test('retire la ponctuation collee au lien', () {
      expect(extractTikTokUrl('(https://vm.tiktok.com/ZMx/).').toString(),
          'https://vm.tiktok.com/ZMx/');
    });

    test('ignore les liens qui ne sont pas TikTok', () {
      expect(extractTikTokUrl('https://youtube.com/watch?v=1'), isNull);
      expect(extractTikTokUrl('https://faketiktok.com/x'), isNull);
      expect(extractTikTokUrl('pas de lien'), isNull);
    });
  });

  group('parseTikTokPage', () {
    test('lit le son, la legende et la miniature', () {
      final info = parseTikTokPage(_page({
        'id': '7301234567890123456',
        'desc': 'cette musique 🔥 #fyp',
        'author': {'uniqueId': 'dj', 'nickname': 'DJ'},
        'video': {'cover': 'https://p16.tiktokcdn.com/cover.jpg'},
        'music': {
          'title': 'Blinding Lights',
          'authorName': 'The Weeknd',
          'original': false,
        },
      }))!;
      expect(info.videoId, '7301234567890123456');
      expect(info.caption, 'cette musique 🔥 #fyp');
      expect(info.author, 'dj');
      expect(info.thumbnailUrl, 'https://p16.tiktokcdn.com/cover.jpg');
      expect(info.musicTitle, 'Blinding Lights');
      expect(info.musicArtist, 'The Weeknd');
      expect(info.isOriginalSound, isFalse);
      expect(info.hasMusic, isTrue);
    });

    test('repere un son original (drapeau ou titre)', () {
      final flagged = parseTikTokPage(_page({
        'music': {'title': 'sped up', 'authorName': 'dj', 'original': true},
      }))!;
      expect(flagged.isOriginalSound, isTrue);
      expect(flagged.hasMusic, isFalse);

      final named = parseTikTokPage(_page({
        'music': {'title': 'son original - dj', 'authorName': 'dj'},
      }))!;
      expect(named.isOriginalSound, isTrue);
    });

    test('ancien format SIGI_STATE', () {
      final html = '<script id="SIGI_STATE" type="application/json">'
          '${jsonEncode({
            'ItemModule': {
              '1': {
                'id': '1',
                'desc': 'x',
                'author': 'dj',
                'music': {'title': 'Titre', 'authorName': 'Artiste'},
              },
            },
          })}</script>';
      final info = parseTikTokPage(html)!;
      expect(info.musicTitle, 'Titre');
      expect(info.author, 'dj');
    });

    test('page sans donnees (captcha, connexion)', () {
      expect(parseTikTokPage('<html>captcha</html>'), isNull);
      expect(parseTikTokPage('<script id="SIGI_STATE">{pas du json</script>'),
          isNull);
    });
  });

  test('parseTikTokOEmbed donne la legende mais jamais le son', () {
    final info = parseTikTokOEmbed(jsonEncode({
      'title': 'legende',
      'author_unique_id': 'dj',
      'thumbnail_url': 'https://x/y.jpg',
      'embed_product_id': '42',
    }))!;
    expect(info.caption, 'legende');
    expect(info.author, 'dj');
    expect(info.videoId, '42');
    expect(info.musicTitle, isEmpty);
    expect(parseTikTokOEmbed('pas du json'), isNull);
  });
}
