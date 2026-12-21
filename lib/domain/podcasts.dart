import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import '../models/track.dart';

/// Un podcast (flux RSS), par exemple « Le Tunnel » de Radio Nova.
class PodcastShow {
  final String feedUrl;
  final String title;
  final String author;
  final String? artworkUrl;
  final String? description;

  /// Télécharger tout seul sur l'appareil chaque nouvel épisode.
  final bool autoDownload;

  const PodcastShow({
    required this.feedUrl,
    required this.title,
    this.author = '',
    this.artworkUrl,
    this.description,
    this.autoDownload = false,
  });

  PodcastShow copyWith({bool? autoDownload, PodcastShow? from}) => PodcastShow(
        feedUrl: feedUrl,
        title: from?.title ?? title,
        author: from?.author ?? author,
        artworkUrl: from?.artworkUrl ?? artworkUrl,
        description: from?.description ?? description,
        autoDownload: autoDownload ?? this.autoDownload,
      );

  Map<String, dynamic> toJson() => {
        'feedUrl': feedUrl,
        'title': title,
        'author': author,
        'artworkUrl': artworkUrl,
        'description': description,
        'autoDownload': autoDownload,
      };

  static PodcastShow? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['feedUrl'];
    final title = json['title'];
    if (url is! String || title is! String) return null;
    return PodcastShow(
      feedUrl: url,
      title: title,
      author: '${json['author'] ?? ''}',
      artworkUrl: json['artworkUrl'] as String?,
      description: json['description'] as String?,
      autoDownload: json['autoDownload'] == true,
    );
  }
}

/// Un épisode d'un podcast.
class PodcastEpisode {
  /// Identifiant stable (guid du flux, sinon l'adresse du fichier audio).
  final String guid;
  final String feedUrl;
  final String title;
  final String audioUrl;
  final DateTime? published;
  final Duration? duration;
  final String? description;
  final String? artworkUrl;

  const PodcastEpisode({
    required this.guid,
    required this.feedUrl,
    required this.title,
    required this.audioUrl,
    this.published,
    this.duration,
    this.description,
    this.artworkUrl,
  });

  /// Id court et sûr pour un nom de fichier ou un id de titre.
  String get key =>
      sha1.convert(utf8.encode('$feedUrl|$guid')).toString().substring(0, 16);

  /// Id du titre dans le lecteur.
  String get trackId => 'podcast_$key';

  Map<String, dynamic> toJson() => {
        'guid': guid,
        'feedUrl': feedUrl,
        'title': title,
        'audioUrl': audioUrl,
        'published': published?.toIso8601String(),
        'duration': duration?.inSeconds,
        'description': description,
        'artworkUrl': artworkUrl,
      };

  static PodcastEpisode? fromJson(Object? json) {
    if (json is! Map) return null;
    final guid = json['guid'];
    final feed = json['feedUrl'];
    final title = json['title'];
    final audio = json['audioUrl'];
    if (guid is! String ||
        feed is! String ||
        title is! String ||
        audio is! String) {
      return null;
    }
    final seconds = json['duration'];
    return PodcastEpisode(
      guid: guid,
      feedUrl: feed,
      title: title,
      audioUrl: audio,
      published: DateTime.tryParse('${json['published']}'),
      duration: seconds is int ? Duration(seconds: seconds) : null,
      description: json['description'] as String?,
      artworkUrl: json['artworkUrl'] as String?,
    );
  }

  /// Le titre à donner au lecteur : [localPath] si l'épisode est
  /// téléchargé sur l'appareil, sinon lu en direct depuis Internet.
  Track toTrack(PodcastShow show, {String? localPath}) => Track(
        id: trackId,
        title: title,
        artist: show.title,
        album: show.title,
        duration: duration ?? Duration.zero,
        filePath: localPath ?? audioUrl,
        coverPath: artworkUrl ?? show.artworkUrl,
        albumArtist: show.author.isEmpty ? show.title : show.author,
        genre: 'Podcast',
      );
}

/// Vrai si [trackId] est un épisode de podcast (pas un titre du NAS).
bool isPodcastTrackId(String trackId) => trackId.startsWith('podcast_');

/// Lit un flux RSS de podcast. Lève [FormatException] si ce n'en est pas un.
(PodcastShow, List<PodcastEpisode>) parsePodcastFeed(
    String body, String feedUrl) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(body);
  } on XmlException catch (e) {
    throw FormatException('Flux illisible : ${e.message}');
  }
  final channel = doc.findAllElements('channel').firstOrNull;
  if (channel == null) throw const FormatException('Pas un flux de podcast');

  String? text(XmlElement parent, String name) {
    final el = parent.childElements
        .where((e) => e.name.qualified == name || e.name.local == name)
        .firstOrNull;
    final v = el?.innerText.trim();
    return v == null || v.isEmpty ? null : v;
  }

  String? imageOf(XmlElement parent) {
    for (final e in parent.childElements) {
      if (e.name.qualified == 'itunes:image') {
        final href = e.getAttribute('href');
        if (href != null && href.isNotEmpty) return href;
      }
    }
    final image = parent.getElement('image');
    final url = image != null ? text(image, 'url') : null;
    return url;
  }

  final showArt = imageOf(channel);
  final show = PodcastShow(
    feedUrl: feedUrl,
    title: text(channel, 'title') ?? 'Podcast',
    author: text(channel, 'itunes:author') ?? text(channel, 'author') ?? '',
    artworkUrl: showArt,
    description:
        _plain(text(channel, 'description') ?? text(channel, 'itunes:summary')),
  );

  final episodes = <PodcastEpisode>[];
  for (final item in channel.findElements('item')) {
    final enclosure = item.getElement('enclosure');
    final audio = enclosure?.getAttribute('url')?.trim();
    if (audio == null || audio.isEmpty) continue;
    final type = enclosure?.getAttribute('type') ?? 'audio/';
    if (!type.startsWith('audio') && !type.contains('mpeg')) continue;
    episodes.add(PodcastEpisode(
      guid: text(item, 'guid') ?? audio,
      feedUrl: feedUrl,
      title: text(item, 'title') ?? 'Épisode',
      audioUrl: audio,
      published: parseRssDate(text(item, 'pubDate')),
      duration: parseItunesDuration(text(item, 'itunes:duration')),
      description:
          _plain(text(item, 'description') ?? text(item, 'itunes:summary')),
      artworkUrl: imageOf(item),
    ));
  }
  // Le plus récent d'abord, quel que soit l'ordre du flux.
  episodes.sort((a, b) {
    final pa = a.published;
    final pb = b.published;
    if (pa == null && pb == null) return 0;
    if (pa == null) return 1;
    if (pb == null) return -1;
    return pb.compareTo(pa);
  });
  return (show, episodes);
}

/// « 3723 », « 62:03 » ou « 01:02:03 ».
Duration? parseItunesDuration(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final parts = raw.split(':').map((p) => int.tryParse(p.trim())).toList();
  if (parts.any((p) => p == null)) return null;
  var seconds = 0;
  for (final p in parts) {
    seconds = seconds * 60 + p!;
  }
  return Duration(seconds: seconds);
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// Date RSS (RFC 822) : « Mon, 21 Dec 2026 10:00:00 +0100 » ou « GMT ».
DateTime? parseRssDate(String? raw) {
  if (raw == null) return null;
  final iso = DateTime.tryParse(raw);
  if (iso != null) return iso;
  final m = RegExp(
          r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|[A-Z]{1,4})?')
      .firstMatch(raw);
  if (m == null) return null;
  final month = _months[m.group(2)!.toLowerCase()];
  if (month == null) return null;
  var date = DateTime.utc(
    int.parse(m.group(3)!),
    month,
    int.parse(m.group(1)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
    int.parse(m.group(6) ?? '0'),
  );
  final zone = m.group(7);
  if (zone != null && (zone.startsWith('+') || zone.startsWith('-'))) {
    final sign = zone.startsWith('-') ? -1 : 1;
    final h = int.parse(zone.substring(1, 3));
    final min = int.parse(zone.substring(3, 5));
    date = date.subtract(Duration(minutes: sign * (h * 60 + min)));
  }
  return date;
}

/// Retire les balises HTML d'une description d'épisode.
String? _plain(String? html) {
  if (html == null) return null;
  final text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return text.isEmpty ? null : text;
}

/// Position où reprendre un épisode : rien au tout début ni presque fini.
Duration? resumePosition(Duration? saved, Duration? total) {
  if (saved == null || saved < const Duration(seconds: 30)) return null;
  if (total != null &&
      total > Duration.zero &&
      saved > total - const Duration(seconds: 60)) {
    return null;
  }
  return saved;
}

/// Épisode écouté jusqu'au bout (ou presque).
bool isEpisodeFinished(Duration position, Duration? total) =>
    total != null &&
    total > Duration.zero &&
    position >= total - const Duration(seconds: 60);

/// Vrai si [text] est une adresse de flux (http/https) plutôt qu'un nom.
bool isFeedAddress(String text) {
  final uri = Uri.tryParse(text.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}
