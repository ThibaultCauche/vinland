import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'matching_service.dart';

/// Une liste lue dans un export : une playlist, ou les titres likes.
class ImportedList {
  ImportedList({required this.name, required this.tracks, bool? isLikes})
      : isLikes = isLikes ?? isLikesName(name);

  final String name;

  /// `title`, `artist`, `album`, `dateAdded`. Les playlists de Google
  /// Takeout ne donnent que `videoId` : voir [needsLookup].
  final List<Map<String, String>> tracks;

  /// Modifiable par l'utilisateur avant l'import.
  bool isLikes;

  bool get needsLookup => tracks.any((t) => (t['title'] ?? '').isEmpty);

  /// Noms que les plateformes et les outils d'export donnent aux titres
  /// likes (fichier Exportify « Liked_Songs.csv », « Coups de coeur »...).
  static bool isLikesName(String name) => const {
        'liked songs',
        'liked tracks',
        'liked music',
        'liked',
        'likes',
        'your likes',
        'titres likes',
        'titres aimes',
        'j aime',
        'coups de cœur',
        'coups de coeur',
        'favoris',
        'favorites',
        'favourites',
        'loved tracks',
        'titres preferes',
        'vinland template',
      }.contains(MatchingService.normalize(name));
}

/// Fichier d'export trop gros ou illisible, avec un message a montrer.
class ImportFileException implements Exception {
  const ImportFileException(this.message);
  final String message;

  @override
  String toString() => message;
}

class StreamingImportService {
  // ===================== COMPTE ENTIER =====================

  /// Fichiers texte plus gros que ca : pas un export de playlists.
  static const _maxEntryBytes = 40 * 1024 * 1024;

  /// Lit un ou plusieurs exports (.csv, .json, .txt, ou le .zip de Spotify,
  /// de Google Takeout ou d'Exportify tel quel).
  static Future<List<ImportedList>> readFiles(List<String> paths) async {
    final entries = <(String, List<int>)>[];
    for (final path in paths) {
      if (p.extension(path).toLowerCase() == '.zip') {
        entries.addAll(await _readZip(path));
      } else {
        entries.add((p.basename(path), await File(path).readAsBytes()));
      }
    }
    return readEntries(entries);
  }

  /// Seuls les fichiers utiles sont decompresses : un export Google Takeout
  /// peut contenir des Go de videos, celui de Spotify des donnees perso.
  static Future<List<(String, List<int>)>> _readZip(String path) async {
    final input = InputFileStream(path);
    try {
      final out = <(String, List<int>)>[];
      for (final file in ZipDecoder().decodeStream(input).files) {
        final name = p.posix.basename(file.name.replaceAll('\\', '/'));
        final useful = name.toLowerCase().endsWith('.csv') ||
            RegExp(r'^(playlist|yourlibrary).*\.json$', caseSensitive: false)
                .hasMatch(name);
        if (!file.isFile || !useful || file.size > _maxEntryBytes) continue;
        final bytes = file.readBytes();
        if (bytes != null) out.add((name, bytes));
      }
      return out;
    } on Exception catch (e) {
      debugPrint('[Import] zip illisible: $e');
      throw const ImportFileException(
          'Ce fichier zip est illisible ou incomplet.');
    } finally {
      await input.close();
    }
  }

  /// Contenu de fichiers deja lus (nom, octets), dans l'ordre donne.
  static List<ImportedList> readEntries(List<(String, List<int>)> entries) {
    final lists = <ImportedList>[];
    // Google Takeout : seul le fichier de la bibliotheque musicale donne les
    // titres, les playlists n'ont que des identifiants de video.
    final knownVideos = <String, Map<String, String>>{};
    for (final (fileName, bytes) in entries) {
      final text = decodeImportBytes(bytes);
      final name = p.basenameWithoutExtension(fileName).replaceAll('_', ' ');
      if (p.extension(fileName).toLowerCase() == '.json') {
        lists.addAll(_listsFromJson(text, name));
        continue;
      }
      // Exportify y met des albums, pas des titres.
      if (name.toLowerCase() == 'saved albums') continue;
      final videos = _youTubeRows(text);
      if (videos == null) {
        lists.add(ImportedList(name: name, tracks: parseCsvText(text)));
      } else if (videos.first.length >= 4) {
        // « videos.csv » (videos publiees) a la meme allure.
        if (!RegExp(r'mus|muz', caseSensitive: false).hasMatch(name)) continue;
        for (final cols in videos) {
          knownVideos[cols[0]] = {
            'title': cols[1],
            'album': cols[2],
            'artist': cols[3],
            'dateAdded': '',
          };
        }
        lists.add(ImportedList(
          name: 'Bibliothèque YouTube Music',
          tracks: [for (final cols in videos) knownVideos[cols[0]]!],
          isLikes: true,
        ));
      } else {
        lists.add(ImportedList(name: _withoutTakeoutSuffix(name), tracks: [
          for (final cols in videos)
            {
              'videoId': cols[0],
              'title': '',
              'artist': '',
              'album': '',
              'dateAdded': _parseDate(cols.length > 1 ? cols[1] : ''),
            },
        ]));
      }
    }
    for (final list in lists) {
      for (final t in list.tracks) {
        final known = knownVideos[t['videoId']];
        if (known != null) {
          t.addAll({...known, 'dateAdded': t['dateAdded'] ?? ''});
        }
      }
    }
    return lists.where((l) => l.tracks.isNotEmpty).toList();
  }

  /// « Ma playlist-videos.csv », « Ma playlist vidéos.csv ».
  static String _withoutTakeoutSuffix(String name) {
    final clean = name
        .replaceAll(
            RegExp(r'[\s-]+(videos?|vidéos?)$', caseSensitive: false), '')
        .trim();
    return clean.isEmpty ? name : clean;
  }

  /// Lignes d'un CSV de Google Takeout, ou null si ce n'en est pas un. Les
  /// noms de colonnes sont traduits dans la langue du compte : on reconnait
  /// les identifiants de video (11 caracteres) en premiere colonne.
  static List<List<String>>? _youTubeRows(String text) {
    final rows = [
      for (final line in const LineSplitter().convert(text))
        if (line.trim().isNotEmpty) _parseCsvLine(line.trim()),
    ];
    final videos = [
      for (final cols in rows)
        if (cols.length >= 2 &&
            RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(cols[0]))
          cols,
    ];
    // Un en-tete, et parfois quelques lignes de description avant.
    if (videos.isEmpty) return null;
    if (videos.length < rows.length / 2 && rows.length > 8) return null;
    // Un export normal dont les titres font 11 lettres sans espace.
    if (_findIndexInList(rows.first.map((h) => h.toLowerCase()).toList(),
            const ['track name', 'title', 'titre', 'artist', 'artiste']) ==
        0) {
      return null;
    }
    return videos;
  }

  static List<ImportedList> _listsFromJson(String text, String name) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw ImportFileException('Le fichier « $name » est illisible.');
    }
    // Export officiel de Spotify : Playlist1.json, Playlist2.json...
    if (json is Map && json['playlists'] is List) {
      return [
        for (final pl in (json['playlists'] as List).whereType<Map>())
          ImportedList(
            name: (pl['name'] ?? 'Playlist').toString(),
            tracks: [
              for (final item in (pl['items'] as List? ?? const []))
                // track est null pour un episode de podcast.
                if (item is Map && item['track'] is Map)
                  {
                    'title': (item['track']['trackName'] ?? '').toString(),
                    'artist': (item['track']['artistName'] ?? '').toString(),
                    'album': (item['track']['albumName'] ?? '').toString(),
                    'dateAdded': _parseDate(item['addedDate']),
                  },
            ]..removeWhere((t) => t['title']!.isEmpty),
          ),
      ];
    }
    // Export officiel de Spotify : YourLibrary.json, les titres likes.
    if (json is Map &&
        json['tracks'] is List &&
        (json['tracks'] as List).any((t) => t is Map && t['track'] is String)) {
      return [
        ImportedList(name: 'Titres likés', isLikes: true, tracks: [
          for (final t in (json['tracks'] as List).whereType<Map>())
            {
              'title': (t['track'] ?? '').toString(),
              'artist': (t['artist'] ?? '').toString(),
              'album': (t['album'] ?? '').toString(),
              'dateAdded': '',
            },
        ]),
      ];
    }
    return [ImportedList(name: name, tracks: _tracksFromJson(json))];
  }

  // ===================== CSV STREAMING =====================

  static Stream<Map<String, String>> parseCsvStream(String filePath) async* {
    // Le fichier est lu d'un bloc puis decode une seule fois : decoder bloc
    // par bloc (64 Ko) coupait parfois un caractere accentue en deux, ce qui
    // faisait basculer tout le bloc en latin1 et donnait des titres en
    // « Ã© » sur les grosses playlists. Un export fait au plus quelques Mo.
    for (final track in parseCsvText(
        decodeImportBytes(await File(filePath).readAsBytes()))) {
      yield track;
    }
  }

  static List<Map<String, String>> parseCsvText(String text) {
    final out = <Map<String, String>>[];
    List<String>? headers;

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      if (headers == null) {
        headers = _parseCsvLine(line);
        continue;
      }

      final result = _parseCsvLineWithHeaders(line, headers);
      if (result['title']?.isNotEmpty == true) {
        out.add(result);
      }
    }
    return out;
  }

  static Map<String, String> _parseCsvLineWithHeaders(
      String line, List<String> headers) {
    final cols = _parseCsvLine(line);
    final headerLower = headers.map((h) => h.toLowerCase().trim()).toList();

    // Pour Exportify: Track URI, Track Name, Album Name, Artist Name(s), ...
    // Indices fixes connus si headers standards
    final titleIdx = _findIndexInList(headerLower,
        ['track name', 'title', 'name', 'track', 'song', 'titre', 'nom']);
    final artistIdx = _findIndexInList(headerLower, [
      'artist name(s)',
      'artist',
      'artists',
      'artist name',
      'artiste',
      'primary artist'
    ]);
    final albumIdx = _findIndexInList(headerLower,
        ['album name', 'album', 'album title', 'album_name', 'album_title']);
    final dateIdx = _findIndexInList(headerLower, [
      'added at',
      'date',
      'date added',
      'added_at',
      'date d\'ajout',
      'ajout',
      'timestamp',
      'dateadded'
    ]);

    return {
      'title':
          titleIdx >= 0 && titleIdx < cols.length ? cols[titleIdx].trim() : '',
      'artist': artistIdx >= 0 && artistIdx < cols.length
          ? cols[artistIdx].trim().split(';').first.trim()
          : '',
      'album':
          albumIdx >= 0 && albumIdx < cols.length ? cols[albumIdx].trim() : '',
      'dateAdded':
          dateIdx >= 0 && dateIdx < cols.length ? cols[dateIdx].trim() : '',
    };
  }

  static int _findIndexInList(List<String> list, List<String> keywords) {
    // Phase 1 : match exact
    for (var i = 0; i < list.length; i++) {
      for (final kw in keywords) {
        if (list[i] == kw) return i;
      }
    }
    // Phase 2 : match contient
    for (var i = 0; i < list.length; i++) {
      final clean = list[i].replaceAll(RegExp(r'[^\w\s]'), '').trim();
      for (final kw in keywords) {
        if (clean.contains(kw)) return i;
      }
    }
    return -1;
  }

  // ===================== JSON =====================

  static Future<List<Map<String, String>>> parseJsonFile(
      String filePath) async {
    final file = File(filePath);
    return _tracksFromJson(jsonDecode(await file.readAsString()));
  }

  static List<Map<String, String>> _tracksFromJson(Object? content) {
    if (content is Map && content['tracks'] is List) {
      return (content['tracks'] as List)
          .map((t) => {
                'title': (t['name'] ?? t['track']?['name'] ?? '').toString(),
                'artist':
                    (t['artist'] ?? t['artists']?[0]?['name'] ?? '').toString(),
                // album est soit un nom, soit un objet {name: ...} (export
                // Spotify) : sans ce test on affichait « {name: ...} ».
                'album': (t['album'] is Map
                        ? t['album']['name'] ?? ''
                        : t['album'] ?? '')
                    .toString(),
                'dateAdded': _parseDate(t['added_at'] ?? t['dateAdded']),
              })
          .where((t) => t['title']!.isNotEmpty)
          .toList();
    }

    if (content is Map && content['items'] is List) {
      return (content['items'] as List)
          .map((item) {
            final track = item['track'] ?? item;
            final artists = track['artists'] as List? ?? [];
            return {
              'title': (track['name'] ?? '').toString(),
              'artist': artists.isNotEmpty ? artists[0]['name'].toString() : '',
              'album': (track['album']?['name'] ?? '').toString(),
              'dateAdded': _parseDate(item['added_at'] ?? item['dateAdded']),
            };
          })
          .where((t) => t['title']!.isNotEmpty)
          .toList();
    }

    if (content is List) {
      return content
          .map((item) => {
                'title': (item['title'] ?? '').toString(),
                'artist': (item['artist'] ?? '').toString(),
                'album': (item['album'] ?? '').toString(),
                'dateAdded': _parseDate(item['dateAdded'] ?? item['timestamp']),
              })
          .where((t) => t['title']!.isNotEmpty)
          .toList();
    }

    if (content is Map && content['content'] is List) {
      return (content['content'] as List)
          .map((item) => {
                'title': (item['title'] ?? '').toString(),
                'artist': (item['artist'] ?? '').toString(),
                'album': (item['album'] ?? '').toString(),
                'dateAdded': _parseDate(item['dateAdded'] ?? item['timestamp']),
              })
          .where((t) => t['title']!.isNotEmpty)
          .toList();
    }

    return [];
  }

  // ===================== UTILITAIRES =====================

  /// UTF-8 (avec ou sans BOM) si le fichier est de l'UTF-8 valide, sinon
  /// latin1 : les exports Excel sous Windows sortent souvent en latin1.
  @visibleForTesting
  static String decodeImportBytes(List<int> bytes) {
    var data = bytes;
    if (data.length >= 3 &&
        data[0] == 0xEF &&
        data[1] == 0xBB &&
        data[2] == 0xBF) {
      data = data.sublist(3);
    }
    try {
      return utf8.decode(data);
    } on FormatException {
      return latin1.decode(data);
    }
  }

  static String _parseDate(dynamic dateValue) {
    if (dateValue == null) return '';
    if (dateValue is String) {
      if (dateValue.contains('T')) {
        try {
          final dt = DateTime.parse(dateValue);
          return dt.toIso8601String().split('T')[0];
        } catch (_) {}
      }
      if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(dateValue)) {
        return dateValue.substring(0, 10);
      }
      return dateValue;
    }
    return '';
  }

  static List<String> _parseCsvLine(String line) {
    final result = <String>[];
    var current = '';
    var inQuotes = false;

    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          current += '"';
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (char == ',' && !inQuotes) {
        result.add(current.trim());
        current = '';
      } else {
        current += char;
      }
    }
    result.add(current.trim());
    return result;
  }

  static String get csvTemplate => 'title,artist,album,dateAdded\n'
      'Bohemian Rhapsody,Queen,A Night at the Opera,2024-03-15\n'
      'Hotel California,Eagles,Hotel California,2024-01-20\n'
      'Imagine,John Lennon,Imagine,2023-12-01\n'
      'Smells Like Teen Spirit,Nirvana,Nevermind,2024-02-10\n'
      'Billie Jean,Michael Jackson,Thriller,2023-11-15\n';
}
