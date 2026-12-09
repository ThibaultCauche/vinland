import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'tiktok_video.dart';

/// Recupere les infos d'une video TikTok a partir de son lien, directement
/// depuis l'appareil (rien a deployer sur le NAS).
///
/// 1. Page de la video (lien court suivi jusqu'au lien long) : contient le
///    titre et l'artiste du son.
/// 2. Si la page ne se lit pas (captcha, mise en page changee), API oEmbed
///    officielle : legende et miniature seulement, le son sera a completer.
class TikTokResolver {
  TikTokResolver({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  // Navigateur de bureau courant : avec l'agent par defaut de Dart, TikTok
  // renvoie une page vide.
  static const _headers = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml',
    'Accept-Language': 'fr-FR,fr;q=0.9,en;q=0.8',
  };

  /// Null si aucune des deux sources n'a repondu (pas de reseau, lien mort).
  Future<TikTokVideoInfo?> resolve(Uri url) async {
    TikTokVideoInfo? fromPage;
    var finalUrl = url;
    try {
      final request = http.Request('GET', url)
        ..headers.addAll(_headers)
        ..followRedirects = true
        ..maxRedirects = 8;
      final streamed =
          await _client.send(request).timeout(const Duration(seconds: 20));
      final response = await http.Response.fromStream(streamed);
      finalUrl = response.request?.url ?? url;
      if (response.statusCode == 200) {
        fromPage = parseTikTokPage(response.body);
      }
    } catch (e) {
      debugPrint('[TikTok] page illisible: $e');
    }
    if (fromPage != null && fromPage.musicTitle.isNotEmpty) return fromPage;

    final fromOEmbed = await _oEmbed(finalUrl);
    if (fromPage == null) {
      if (fromOEmbed == null) return null;
      return TikTokVideoInfo(
        videoId: fromOEmbed.videoId ?? tikTokVideoIdFromUrl(finalUrl),
        caption: fromOEmbed.caption,
        author: fromOEmbed.author,
        thumbnailUrl: fromOEmbed.thumbnailUrl,
      );
    }
    // Page lue mais sans son : on complete la miniature avec oEmbed.
    return TikTokVideoInfo(
      videoId: fromPage.videoId ?? fromOEmbed?.videoId,
      caption: fromPage.caption.isNotEmpty
          ? fromPage.caption
          : (fromOEmbed?.caption ?? ''),
      author: fromPage.author.isNotEmpty
          ? fromPage.author
          : (fromOEmbed?.author ?? ''),
      thumbnailUrl: fromPage.thumbnailUrl ?? fromOEmbed?.thumbnailUrl,
      isOriginalSound: fromPage.isOriginalSound,
    );
  }

  Future<TikTokVideoInfo?> _oEmbed(Uri videoUrl) async {
    try {
      final uri =
          Uri.https('www.tiktok.com', '/oembed', {'url': videoUrl.toString()});
      final response = await _client.get(uri, headers: {
        'User-Agent': _headers['User-Agent']!
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return parseTikTokOEmbed(response.body);
    } catch (e) {
      debugPrint('[TikTok] oEmbed indisponible: $e');
      return null;
    }
  }
}
