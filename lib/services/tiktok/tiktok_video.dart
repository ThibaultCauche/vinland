import 'dart:convert';

/// Ce que Vinland retient d'une video TikTok partagee : de quoi l'afficher
/// (miniature, legende, auteur) et surtout le son utilise.
class TikTokVideoInfo {
  const TikTokVideoInfo({
    this.videoId,
    this.caption = '',
    this.author = '',
    this.thumbnailUrl,
    this.musicTitle = '',
    this.musicArtist = '',
    this.isOriginalSound = false,
    this.appleMusicId,
    this.spotifyTrackId,
    this.authorNickname = '',
    this.recognizedByTikTok = false,
  });

  /// Nom affiche du createur (« Vink »), plus proche d'un nom d'artiste
  /// que son pseudo (@vink_officiel).
  final String authorNickname;

  /// Le son s'appelle « son original » et c'est TikTok qui l'a rapproche
  /// d'un morceau : il se trompe parfois (ex: un artiste qui publie son
  /// single pas encore sorti), a faire verifier.
  final bool recognizedByTikTok;

  final String? videoId;
  final String caption;
  final String author;
  final String? thumbnailUrl;
  final String musicTitle;
  final String musicArtist;

  /// « son original - pseudo » : TikTok ne connait pas le vrai titre (remix,
  /// extrait accelere, voix par-dessus...). Il faudra le corriger a la main.
  final bool isOriginalSound;

  /// Morceau reconnu par TikTok sur Apple Music / Spotify (bloc "tt2dsp"
  /// de la page), y compris quand le son s'appelle « son original » : un
  /// createur qui reprend un vrai morceau le publie souvent ainsi. C'est la
  /// que se trouve le vrai titre que TikTok affiche sur la page du son.
  final String? appleMusicId;
  final String? spotifyTrackId;

  /// Copie avec le vrai titre et l'artiste (trouves via [appleMusicId]...).
  TikTokVideoInfo withMusic({
    required String title,
    required String artist,
  }) =>
      TikTokVideoInfo(
        videoId: videoId,
        caption: caption,
        author: author,
        thumbnailUrl: thumbnailUrl,
        musicTitle: title,
        musicArtist: artist,
        isOriginalSound: false,
        appleMusicId: appleMusicId,
        spotifyTrackId: spotifyTrackId,
        authorNickname: authorNickname,
        recognizedByTikTok: isOriginalSound || recognizedByTikTok,
      );

  /// Assez d'infos pour chercher le morceau.
  bool get hasMusic =>
      !isOriginalSound && musicTitle.isNotEmpty && musicArtist.isNotEmpty;
}

/// Premier lien TikTok trouve dans un texte partage. TikTok partage
/// souvent une phrase autour du lien (« Regarde cette video... https://vm.
/// tiktok.com/ZMabc/ »), parfois seulement le lien.
Uri? extractTikTokUrl(String text) {
  final match = RegExp(r'https?://[^\s]+', caseSensitive: false)
      .allMatches(text)
      .map((m) => m.group(0)!)
      .map((raw) => raw.replaceAll(RegExp(r'[)\]>,.;!?»"]+$'), ''))
      .map(Uri.tryParse)
      .whereType<Uri>()
      .where(isTikTokHost)
      .firstOrNull;
  return match;
}

bool isTikTokHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'tiktok.com' || host.endsWith('.tiktok.com');
}

/// Id de la video dans un lien long (`/@pseudo/video/123`), null pour un
/// lien court (vm.tiktok.com/...) tant qu'il n'a pas ete suivi.
String? tikTokVideoIdFromUrl(Uri uri) {
  final segments = uri.pathSegments;
  final i = segments.indexOf('video');
  if (i != -1 && i + 1 < segments.length) {
    final id = segments[i + 1];
    if (RegExp(r'^\d+$').hasMatch(id)) return id;
  }
  return null;
}

final _originalSoundPattern = RegExp(
  r'^(original sound|son original|sonido original|suono originale|'
  r'som original|originalton|oryginalny dźwięk|orijinal ses|'
  r'оригинальный звук|原声|オリジナル楽曲)',
  caseSensitive: false,
);

/// Vrai si TikTok ne donne pas le vrai titre du son.
bool looksLikeOriginalSound(String title) =>
    _originalSoundPattern.hasMatch(title.trim());

/// Lit les infos d'une video dans le HTML de sa page TikTok. Le site
/// embarque tout l'etat de la page dans un bloc JSON
/// (`__UNIVERSAL_DATA_FOR_REHYDRATION__`, ou `SIGI_STATE` sur les
/// anciennes versions du site). Retourne null si la page ne contient ni
/// l'un ni l'autre (page de connexion, captcha, video supprimee...).
TikTokVideoInfo? parseTikTokPage(String html) {
  final item = _itemFromUniversalData(html) ?? _itemFromSigiState(html);
  if (item == null) return null;
  return _infoFromItem(item);
}

Map<String, dynamic>? _scriptJson(String html, String id) {
  final match = RegExp(
    '<script[^>]*id="$id"[^>]*>(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (match == null) return null;
  try {
    final decoded = jsonDecode(match.group(1)!);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Map<String, dynamic>? _itemFromUniversalData(String html) {
  final data = _scriptJson(html, '__UNIVERSAL_DATA_FOR_REHYDRATION__');
  final scope = data?['__DEFAULT_SCOPE__'];
  if (scope is! Map) return null;
  final detail = scope['webapp.video-detail'];
  if (detail is! Map) return null;
  final item = (detail['itemInfo'] as Map?)?['itemStruct'];
  return item is Map<String, dynamic> ? item : null;
}

Map<String, dynamic>? _itemFromSigiState(String html) {
  final data = _scriptJson(html, 'SIGI_STATE');
  final module = data?['ItemModule'];
  if (module is! Map || module.isEmpty) return null;
  final item = module.values.first;
  return item is Map<String, dynamic> ? item : null;
}

String _str(Object? value) => value?.toString().trim() ?? '';

TikTokVideoInfo _infoFromItem(Map<String, dynamic> item) {
  final music = item['music'] is Map ? item['music'] as Map : const {};
  final video = item['video'] is Map ? item['video'] as Map : const {};
  final author = item['author'];
  final authorName = author is Map
      ? _str(author['uniqueId'] ?? author['nickname'])
      : _str(author);
  final musicTitle = _str(music['title']);
  final musicArtist = _str(music['authorName']);
  final original =
      music['original'] == true || looksLikeOriginalSound(musicTitle);
  final thumb = _str(video['cover'] ?? video['originCover']);
  final (apple, spotify) = _dspSongIds(music['tt2dsp']);
  return TikTokVideoInfo(
    videoId: _str(item['id']).isEmpty ? null : _str(item['id']),
    caption: _str(item['desc']),
    author: authorName,
    thumbnailUrl: thumb.isEmpty ? null : thumb,
    musicTitle: musicTitle,
    musicArtist: musicArtist,
    isOriginalSound: original,
    appleMusicId: apple,
    spotifyTrackId: spotify,
    authorNickname: author is Map ? _str(author['nickname']) : '',
  );
}

/// Ids Apple Music (Platform 1) et Spotify (Platform 3) du morceau reconnu
/// par TikTok, dans music.tt2dsp.tt_to_dsp_song_infos.
(String?, String?) _dspSongIds(Object? tt2dsp) {
  if (tt2dsp is! Map) return (null, null);
  final infos = tt2dsp['tt_to_dsp_song_infos'];
  if (infos is! List) return (null, null);
  String? apple;
  String? spotify;
  for (final info in infos.whereType<Map>()) {
    final id = _str(info['SongId']);
    if (id.isEmpty) continue;
    switch (info['Platform']) {
      case 1:
        apple ??= id;
      case 3:
        spotify ??= id;
    }
  }
  return (apple, spotify);
}

/// Titre et artiste d'un morceau Apple Music, depuis la reponse de l'API
/// publique iTunes (`itunes.apple.com/lookup?id=...`).
(String, String)? parseITunesLookup(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final results = json['results'];
    if (results is! List) return null;
    for (final r in results.whereType<Map>()) {
      final title = _str(r['trackName']);
      final artist = _str(r['artistName']);
      if (title.isNotEmpty && artist.isNotEmpty) return (title, artist);
    }
    return null;
  } on FormatException {
    return null;
  }
}

/// Titre d'un morceau Spotify, depuis son oEmbed public (pas d'artiste
/// fiable dedans : il faudra le completer).
String? parseSpotifyOEmbedTitle(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final title = _str(json['title']);
    return title.isEmpty ? null : title;
  } on FormatException {
    return null;
  }
}

/// Repli quand la page ne se lit pas : l'API oEmbed officielle de TikTok
/// donne la legende, l'auteur et la miniature, mais jamais le son. La
/// video arrive alors en « a completer ».
TikTokVideoInfo? parseTikTokOEmbed(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final thumb = _str(json['thumbnail_url']);
    final id = _str(json['embed_product_id']);
    return TikTokVideoInfo(
      videoId: id.isEmpty ? null : id,
      caption: _str(json['title']),
      author: _str(json['author_unique_id'] ?? json['author_name']),
      authorNickname: _str(json['author_name']),
      thumbnailUrl: thumb.isEmpty ? null : thumb,
    );
  } on FormatException {
    return null;
  }
}

/// Texte de recherche tire d'une legende TikTok : sans hashtags, mentions,
/// liens ni emojis, limite aux premiers mots.
String captionSearchText(String caption, {int maxWords = 8}) {
  final cleaned = caption
      .replaceAll(RegExp(r'https?://\S+'), ' ')
      .replaceAll(RegExp(r'[#@]\S+'), ' ')
      .replaceAll(RegExp(r"[^\p{L}\p{N}'’ ]", unicode: true), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(maxWords)
      .join(' ');
  return cleaned;
}

/// Textes entre guillemets d'une legende (« Trop tard », "Trop tard"...) :
/// c'est souvent le titre que l'artiste presente.
List<String> quotedInCaption(String caption) => RegExp(
      r'«\s*([^»]{1,60}?)\s*»|"([^"]{1,60})"|“([^”]{1,60})”',
    )
        .allMatches(caption)
        .map((m) => (m.group(1) ?? m.group(2) ?? m.group(3) ?? '').trim())
        .where((t) => t.isNotEmpty)
        .toList();

final _announceWords = RegExp(
  r'\b(nouveaux?|nouvelles?|new|mon|ma|mes|notre|single|clip|son|sons|'
  r'titre|morceau|track|song|chanson|album|ep|projet|musique|sortie|'
  r'dispo|disponible|partout|out|now|maintenant|lien|bio|en|le|la|les|'
  r'un|une|des|et|sur|est|is)\b',
  caseSensitive: false,
);

/// Recherches a essayer pour trouver le morceau d'un createur d'apres sa
/// legende, de la plus precise a la plus large. Deezer exige que tous les
/// mots correspondent : une phrase entiere (« Trop tard NOUVEAU SINGLE
/// NOUVEAU CLIP ») ne renvoie rien.
List<String> captionQueries(String caption) {
  final queries = <String>[...quotedInCaption(caption)];
  final words = captionSearchText(caption, maxWords: 20)
      .replaceAll(_announceWords, ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  for (final n in const [5, 3, 2]) {
    if (words.isEmpty) break;
    final q = words.take(n).join(' ');
    if (!queries.contains(q)) queries.add(q);
  }
  return queries;
}
