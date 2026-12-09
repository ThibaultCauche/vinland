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
  });

  final String? videoId;
  final String caption;
  final String author;
  final String? thumbnailUrl;
  final String musicTitle;
  final String musicArtist;

  /// « son original - pseudo » : TikTok ne connait pas le vrai titre (remix,
  /// extrait accelere, voix par-dessus...). Il faudra le corriger a la main.
  final bool isOriginalSound;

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
  return TikTokVideoInfo(
    videoId: _str(item['id']).isEmpty ? null : _str(item['id']),
    caption: _str(item['desc']),
    author: authorName,
    thumbnailUrl: thumb.isEmpty ? null : thumb,
    musicTitle: musicTitle,
    musicArtist: musicArtist,
    isOriginalSound: original,
  );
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
      thumbnailUrl: thumb.isEmpty ? null : thumb,
    );
  } on FormatException {
    return null;
  }
}
