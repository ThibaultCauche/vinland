/// Ou en est une video TikTok partagee a Vinland.
enum TikTokShareStatus {
  /// Lecture des infos de la video et recherche du morceau en cours.
  analyzing,

  /// Morceau trouve dans la bibliotheque et like.
  liked,

  /// Morceau absent de la bibliotheque : une proposition attend la
  /// validation avant tout telechargement.
  toConfirm,

  /// Telechargement valide, en cours sur le NAS.
  downloading,

  /// Titre ou artiste inconnus (son original, page illisible) : a completer
  /// a la main.
  needsInfo,

  /// Rien trouve, ou le telechargement a echoue : on peut corriger et
  /// relancer.
  failed;

  /// Statuts qui attendent quelque chose de l'utilisateur.
  bool get needsAction =>
      this == toConfirm || this == needsInfo || this == failed;
}

/// Proposition de morceau a telecharger (trouvee sur Deezer, ou tapee a la
/// main).
class TikTokCandidate {
  const TikTokCandidate({
    required this.title,
    required this.artist,
    this.album,
    this.coverUrl,
    this.sourceUrl,
  });

  final String title;
  final String artist;
  final String? album;
  final String? coverUrl;

  /// Lien YouTube ou SoundCloud a telecharger tel quel (son absent de
  /// Deezer et de Spotify). Null : le NAS cherche le morceau par son nom.
  final String? sourceUrl;

  TikTokCandidate copyWith({String? title, String? artist}) => TikTokCandidate(
        title: title ?? this.title,
        artist: artist ?? this.artist,
        album: album,
        coverUrl: coverUrl,
        sourceUrl: sourceUrl,
      );

  bool sameSongAs(TikTokCandidate other) =>
      _norm(title) == _norm(other.title) &&
      _norm(artist) == _norm(other.artist);

  static String _norm(String s) => s.trim().toLowerCase();

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        if (album != null) 'album': album,
        if (coverUrl != null) 'coverUrl': coverUrl,
        if (sourceUrl != null) 'sourceUrl': sourceUrl,
      };

  static TikTokCandidate? fromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['title']?.toString() ?? '';
    final artist = json['artist']?.toString() ?? '';
    if (title.isEmpty) return null;
    return TikTokCandidate(
      title: title,
      artist: artist,
      album: json['album']?.toString(),
      coverUrl: json['coverUrl']?.toString(),
      sourceUrl: json['sourceUrl']?.toString(),
    );
  }
}

/// Une video TikTok partagee a Vinland, et ce qui en est sorti.
class TikTokShare {
  TikTokShare({
    required this.id,
    required this.url,
    required this.sharedAt,
    this.status = TikTokShareStatus.analyzing,
    this.caption = '',
    this.author = '',
    this.thumbnailUrl,
    this.musicTitle = '',
    this.musicArtist = '',
    this.isOriginalSound = false,
    this.candidate,
    this.alternative,
    this.authorNickname = '',
    this.recognizedByTikTok = false,
    this.trackId,
    this.jobId,
    this.message,
    this.sourceUrl,
  });

  final String id;
  final String url;
  final DateTime sharedAt;
  TikTokShareStatus status;
  String caption;
  String author;
  String? thumbnailUrl;

  /// Son tel que TikTok le nomme (ou corrige a la main).
  String musicTitle;
  String musicArtist;
  bool isOriginalSound;

  /// Morceau propose au telechargement (statut toConfirm).
  TikTokCandidate? candidate;

  /// Autre proposition, trouvee d'apres la legende quand le createur est
  /// l'artiste (« mon nouveau single Trop tard ») : TikTok rattache parfois
  /// la video a un autre morceau.
  TikTokCandidate? alternative;

  /// Nom affiche du createur de la video.
  String authorNickname;

  /// Morceau rapproche par TikTok d'un « son original » : a verifier.
  bool recognizedByTikTok;

  /// Morceau de la bibliotheque une fois trouve ou telecharge.
  String? trackId;

  /// Telechargement en cours cote NAS, pour le reprendre si l'app a ete
  /// fermee entre-temps.
  String? jobId;

  /// Explication affichee sous la video (« Introuvable sur Deezer »...).
  String? message;

  /// Lien YouTube ou SoundCloud d'ou telecharger le son : le lien partage
  /// lui-meme, ou un lien colle dans « Corriger la musique ».
  String? sourceUrl;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'sharedAt': sharedAt.toIso8601String(),
        'status': status.name,
        'caption': caption,
        'author': author,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        'musicTitle': musicTitle,
        'musicArtist': musicArtist,
        'isOriginalSound': isOriginalSound,
        if (candidate != null) 'candidate': candidate!.toJson(),
        if (alternative != null) 'alternative': alternative!.toJson(),
        if (authorNickname.isNotEmpty) 'authorNickname': authorNickname,
        if (recognizedByTikTok) 'recognizedByTikTok': true,
        if (trackId != null) 'trackId': trackId,
        if (jobId != null) 'jobId': jobId,
        if (message != null) 'message': message,
        if (sourceUrl != null) 'sourceUrl': sourceUrl,
      };

  static TikTokShare? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id']?.toString();
    final url = json['url']?.toString();
    if (id == null || url == null) return null;
    final status = TikTokShareStatus.values
            .where((s) => s.name == json['status'])
            .firstOrNull ??
        TikTokShareStatus.analyzing;
    return TikTokShare(
      id: id,
      url: url,
      sharedAt: DateTime.tryParse(json['sharedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      status: status,
      caption: json['caption']?.toString() ?? '',
      author: json['author']?.toString() ?? '',
      thumbnailUrl: json['thumbnailUrl']?.toString(),
      musicTitle: json['musicTitle']?.toString() ?? '',
      musicArtist: json['musicArtist']?.toString() ?? '',
      isOriginalSound: json['isOriginalSound'] == true,
      candidate: TikTokCandidate.fromJson(json['candidate']),
      alternative: TikTokCandidate.fromJson(json['alternative']),
      authorNickname: json['authorNickname']?.toString() ?? '',
      recognizedByTikTok: json['recognizedByTikTok'] == true,
      trackId: json['trackId']?.toString(),
      jobId: json['jobId']?.toString(),
      message: json['message']?.toString(),
      sourceUrl: json['sourceUrl']?.toString(),
    );
  }
}
