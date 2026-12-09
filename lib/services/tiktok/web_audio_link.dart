import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Liens YouTube / SoundCloud : pour les sons qui ne sont ni sur Deezer ni
/// sur Spotify. Le service du NAS les telecharge directement depuis le lien
/// (yt-dlp) au lieu de chercher le morceau par son nom.

enum WebAudioSource { youtube, soundcloud }

/// Ce qu'on a lu d'un lien : un titre et un artiste a verifier, plus la
/// miniature.
class WebAudioInfo {
  const WebAudioInfo({
    required this.url,
    required this.source,
    required this.title,
    required this.artist,
    this.thumbnailUrl,
    this.channel = '',
  });

  final String url;
  final WebAudioSource source;
  final String title;
  final String artist;
  final String? thumbnailUrl;

  /// Chaine YouTube ou compte SoundCloud qui a publie le son.
  final String channel;
}

WebAudioSource? webAudioSourceOf(Uri uri) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  final host = uri.host.toLowerCase();
  if (host == 'youtu.be' ||
      host == 'youtube.com' ||
      host.endsWith('.youtube.com')) {
    return WebAudioSource.youtube;
  }
  if (host == 'soundcloud.com' || host.endsWith('.soundcloud.com')) {
    return WebAudioSource.soundcloud;
  }
  return null;
}

/// Premier lien YouTube ou SoundCloud trouve dans [text] (texte partage
/// depuis l'app YouTube / SoundCloud, ou lien colle). Les liens YouTube
/// sont ramenes a la forme `https://www.youtube.com/watch?v=ID` (sans les
/// parametres de suivi, ni la playlist : un seul morceau a la fois).
Uri? extractWebAudioUrl(String text) {
  final links = RegExp(r'https?://[^\s]+', caseSensitive: false)
      .allMatches(text)
      .map((m) => m.group(0)!)
      .map((raw) => raw.replaceAll(RegExp(r'[)\]>,.;!?»"]+$'), ''))
      .map(Uri.tryParse)
      .whereType<Uri>();
  for (final uri in links) {
    final source = webAudioSourceOf(uri);
    if (source == WebAudioSource.youtube) {
      final id = _youTubeId(uri);
      if (id != null) {
        return Uri.parse('https://www.youtube.com/watch?v=$id');
      }
    } else if (source == WebAudioSource.soundcloud) {
      if (uri.pathSegments.where((s) => s.isNotEmpty).isEmpty) continue;
      // Sans « ?si=... » ni « ?in=playlist » : le morceau seul.
      return Uri(scheme: 'https', host: uri.host, path: uri.path);
    }
  }
  return null;
}

String? _youTubeId(Uri uri) {
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  String? id;
  if (host == 'youtu.be') {
    id = segments.firstOrNull;
  } else if (segments.isNotEmpty &&
      (segments.first == 'shorts' ||
          segments.first == 'embed' ||
          segments.first == 'live') &&
      segments.length > 1) {
    id = segments[1];
  } else {
    id = uri.queryParameters['v'];
  }
  if (id == null || !RegExp(r'^[A-Za-z0-9_-]{6,}$').hasMatch(id)) {
    return null;
  }
  return id;
}

/// Mots qui decorent un titre YouTube sans en faire partie.
final _decoration = RegExp(
  r'\s*[\(\[][^\)\]]*\b(official|officiel|officielle|video|vidéo|clip|audio|'
  r'lyrics?|paroles|visuali[sz]er|music video|hd|4k|hq|live session)\b'
  r'[^\)\]]*[\)\]]',
  caseSensitive: false,
);

/// « Artiste - Titre (Clip officiel) » → (Titre, Artiste). Sans tiret,
/// l'artiste est le nom de la chaine (sans « - Topic », « VEVO »...).
({String title, String artist}) splitWebTitle(String rawTitle, String channel,
    {WebAudioSource source = WebAudioSource.youtube}) {
  var title = rawTitle.trim();
  var artist = '';
  if (source == WebAudioSource.soundcloud) {
    // oEmbed SoundCloud : « Titre by Artiste ».
    final by = title.lastIndexOf(' by ');
    if (by > 0) {
      artist = title.substring(by + 4).trim();
      title = title.substring(0, by).trim();
    }
  }
  title = title.replaceAll(_decoration, '');
  title = title.replaceAll(RegExp(r'\s*\|.*$'), '');
  final dash = RegExp(r'\s+[-–—]\s+').firstMatch(title);
  if (dash != null) {
    final left = title.substring(0, dash.start).trim();
    final right = title.substring(dash.end).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      artist = left;
      title = right;
    }
  }
  if (artist.isEmpty) artist = cleanChannelName(channel);
  title = title.replaceAll(RegExp(r'^["“«]\s*|\s*["”»]$'), '').trim();
  return (title: title.trim(), artist: artist.trim());
}

String cleanChannelName(String channel) => channel
    .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s*(Official|Officiel)$', caseSensitive: false), '')
    .trim();

/// Lit la reponse oEmbed de YouTube ou SoundCloud.
WebAudioInfo? parseWebAudioOEmbed(Uri url, WebAudioSource source, String body) {
  Object? json;
  try {
    json = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (json is! Map) return null;
  final rawTitle = json['title']?.toString() ?? '';
  if (rawTitle.trim().isEmpty) return null;
  final channel = json['author_name']?.toString() ?? '';
  final split = splitWebTitle(rawTitle, channel, source: source);
  return WebAudioInfo(
    url: url.toString(),
    source: source,
    title: split.title,
    artist: split.artist,
    channel: channel,
    thumbnailUrl: json['thumbnail_url']?.toString(),
  );
}

typedef WebAudioLookup = Future<WebAudioInfo?> Function(Uri url);

/// Titre, artiste et miniature d'un lien YouTube / SoundCloud, via leur
/// oEmbed public (pas de cle, pas de compte).
class WebAudioResolver {
  WebAudioResolver({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<WebAudioInfo?> resolve(Uri url) async {
    final source = webAudioSourceOf(url);
    if (source == null) return null;
    final endpoint = switch (source) {
      WebAudioSource.youtube => Uri.https('www.youtube.com', '/oembed',
          {'url': url.toString(), 'format': 'json'}),
      WebAudioSource.soundcloud => Uri.https('soundcloud.com', '/oembed',
          {'url': url.toString(), 'format': 'json'}),
    };
    try {
      final response =
          await _client.get(endpoint).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        debugPrint('[WebAudio] oEmbed ${response.statusCode} pour $url');
        return null;
      }
      return parseWebAudioOEmbed(url, source, response.body);
    } catch (e) {
      debugPrint('[WebAudio] oEmbed en echec: $e');
      return null;
    }
  }
}
