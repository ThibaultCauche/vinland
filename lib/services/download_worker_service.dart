import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/download_worker_config.dart';

/// Statut d'un job de telechargement, tel que renvoye par
/// GET /downloads/<job_id> (voir services/download-worker/server.py).
enum DownloadJobState { queued, running, done, failed, unknown }

/// Etat d'affichage d'une ligne de titre non possede (album/artiste,
/// local ou decouverte) pendant une requete de telechargement -- partage
/// par tous les ecrans qui affichent l'icone "cloud_off" cliquable.
/// Etat d'un titre demande au worker, pour l'icone de fin de ligne
/// (DownloadStateIcon).
///
/// Deux sortes : en cours ([downloading]) ou en echec ([failed]). Un titre
/// en cours peut porter un [progress] (0 a 1) quand le worker sait ou il
/// en est ; sans lui (en attente, recherche...), l'icone reste un cercle
/// qui tourne. L'egalite ne compare que la sorte :
/// `state == DownloadUiState.downloading` reste vrai quel que soit le
/// pourcentage.
@immutable
class DownloadUiState {
  const DownloadUiState._(this._failed, [this.progress]);

  /// Telechargement en cours, avec un pourcentage connu.
  factory DownloadUiState.progress(double? progress) =>
      DownloadUiState._(false, progress?.clamp(0.0, 1.0));

  static const downloading = DownloadUiState._(false);
  static const failed = DownloadUiState._(true);

  final bool _failed;

  /// Avancement (0 a 1), null si inconnu ou en attente.
  final double? progress;

  @override
  bool operator ==(Object other) =>
      other is DownloadUiState && other._failed == _failed;

  @override
  int get hashCode => _failed.hashCode;

  @override
  String toString() => _failed
      ? 'DownloadUiState.failed'
      : 'DownloadUiState.downloading(${progress ?? '-'})';
}

class DownloadJobStatus {
  final DownloadJobState state;
  final List<String> files;
  final String? error;

  /// Etape en cours cote worker (ex: 'lidarr_searching_album',
  /// 'spotdl_downloading', 'scanning_library', 'tagging'...) -- voir
  /// server.py::_set_stage, lidarr.py et beets_tagger.py. Null tant que le
  /// worker n'a pas encore commence le job. Utilise par
  /// download_progress_dialog.dart pour afficher un libelle precis au lieu
  /// d'un simple spinner.
  final String? stage;

  /// Resume texte renvoye a la fin d'un scan de tags (voir
  /// GET /maintenance/tag-scan/<job_id>) -- vide pour un job de
  /// telechargement classique, qui utilise plutot `files`.
  final String? summary;

  /// Avancement du telechargement (0 a 1) quand le worker le connait
  /// (champ "progress" de GET /downloads/<job_id>, en pourcentage 0-100).
  /// Null en attente, pendant la recherche, ou avec un worker plus ancien.
  final double? progress;

  const DownloadJobStatus({
    required this.state,
    this.files = const [],
    this.error,
    this.stage,
    this.summary,
    this.progress,
  });

  factory DownloadJobStatus.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String?;
    final state = switch (status) {
      'queued' => DownloadJobState.queued,
      'running' => DownloadJobState.running,
      'done' => DownloadJobState.done,
      'failed' => DownloadJobState.failed,
      _ => DownloadJobState.unknown,
    };
    return DownloadJobStatus(
      state: state,
      files: (json['files'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      error: json['error']?.toString(),
      stage: json['stage']?.toString(),
      summary: json['summary']?.toString(),
      progress: _parseProgress(json['progress']),
    );
  }
}

/// "progress" du worker : pourcentage 0-100 (nombre ou texte). Tout le
/// reste (absent, illisible) = inconnu.
double? _parseProgress(Object? raw) {
  final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
  if (value == null || value.isNaN) return null;
  return (value / 100).clamp(0.0, 1.0);
}

/// Pourcentage affiche sur la ligne d'un titre en cours de telechargement.
///
/// Le worker actuel ne donne que l'etape (recherche, telechargement,
/// rangement), pas de pourcentage : on l'estime par paliers, et pendant le
/// telechargement YouTube (l'etape la plus longue) on avance doucement
/// avec le temps ecoule. Des que le worker envoie un vrai "progress", il
/// remplace l'estimation. Null = en attente : cercle qui tourne.
///
/// Un estimateur par telechargement : il retient quand l'etape en cours a
/// commence.
class DownloadProgressEstimator {
  DownloadProgressEstimator({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  String? _stage;
  DateTime? _stageStart;
  double _last = 0;

  /// Duree typique du telechargement YouTube d'un titre.
  static const typicalDownload = Duration(seconds: 45);

  double? update(DownloadJobStatus status) {
    if (status.state != DownloadJobState.running) return null;
    final stage = status.stage;
    if (stage != _stage) {
      _stage = stage;
      _stageStart = _clock();
    }
    final real = status.progress;
    final double estimate;
    if (real != null) {
      // Vrai pourcentage du telechargement : on le place dans la tranche
      // 20-75 % quand il ne couvre que l'etape YouTube.
      estimate = stage == 'spotdl_downloading' || stage == 'lidarr_downloading'
          ? 0.2 + real * 0.55
          : real;
    } else {
      switch (stage) {
        case 'lidarr_searching_artist':
        case 'lidarr_searching_album':
        case 'lidarr_unavailable':
          estimate = 0.05;
        case 'lidarr_downloading':
        case 'spotdl_downloading':
          // Avance vite au debut puis ralentit, sans jamais depasser 75 %.
          final elapsed = _clock().difference(_stageStart!).inMilliseconds /
              typicalDownload.inMilliseconds;
          estimate = 0.2 + 0.55 * (1 - 1 / (1 + 2 * elapsed));
        case 'tagging':
          estimate = 0.85;
        case 'scanning_library':
          estimate = 0.93;
        case null:
        case 'queued':
          return null;
        default:
          estimate = 0.1;
      }
    }
    // Jamais de retour en arriere a l'ecran.
    if (estimate > _last) _last = estimate;
    return _last;
  }
}

/// Libelle affiche par download_progress_dialog.dart pour chaque valeur de
/// "stage" renvoyee par le worker (voir server.py::_set_stage, lidarr.py et
/// beets_tagger.py pour la liste faisant foi des stages possibles).
String downloadStageLabel(String? stage) {
  switch (stage) {
    case 'lidarr_searching_artist':
    case 'lidarr_searching_album':
      return 'Recherche sur Lidarr (torrent)...';
    case 'lidarr_downloading':
      return 'Téléchargement via Lidarr...';
    case 'lidarr_unavailable':
      return 'Lidarr indisponible, tentative via YouTube...';
    case 'spotdl_downloading':
      return 'Téléchargement (YouTube)...';
    case 'tagging':
      return 'Harmonisation des tags (beets)...';
    case 'scanning_library':
      return 'Mise à jour de la bibliothèque...';
    case 'done':
      return 'Terminé';
    case 'queued':
    case null:
      return 'En attente...';
    default:
      return 'Téléchargement en cours...';
  }
}

/// Statut d'un fichier au sein d'un import local (voir POST /imports dans
/// services/download-worker/server.py) : song_id est l'id Subsonic retrouve apres
/// scan (prefixe 'navidrome_' pour matcher Track.id cote app), ou null si le
/// worker n'a pas reussi a le retrouver (tags illisibles, non trouve...).
class ImportedFile {
  final String originalFilename;
  final String? artist;
  final String? title;
  final String? songId;
  final bool matched;

  const ImportedFile({
    required this.originalFilename,
    this.artist,
    this.title,
    this.songId,
    required this.matched,
  });

  factory ImportedFile.fromJson(Map<String, dynamic> json) => ImportedFile(
        originalFilename: json['original_filename']?.toString() ?? '',
        artist: json['artist']?.toString(),
        title: json['title']?.toString(),
        songId: json['song_id']?.toString(),
        matched: json['matched'] == true,
      );

  /// Id au format Track.id ('navidrome_<id>'), voir NavidromeService.
  String? get trackId => songId == null ? null : 'navidrome_$songId';
}

class ImportJobStatus {
  final DownloadJobState state;
  final List<ImportedFile> files;

  const ImportJobStatus({required this.state, this.files = const []});

  factory ImportJobStatus.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String?;
    final state = switch (status) {
      'queued' => DownloadJobState.queued,
      'running' => DownloadJobState.running,
      'done' => DownloadJobState.done,
      'failed' => DownloadJobState.failed,
      _ => DownloadJobState.unknown,
    };
    return ImportJobStatus(
      state: state,
      files: (json['files'] as List?)
              ?.map((e) => ImportedFile.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

/// Resultat d'un AppState.importLocalFilesToPlaylist : combien de morceaux
/// ont rejoint la playlist, et lesquels le worker n'a pas reussi a
/// retrouver dans Navidrome apres le scan (a signaler a l'utilisateur).
class LocalImportResult {
  final int matchedCount;
  final List<String> unmatchedFilenames;
  final int duplicateSkippedCount;

  const LocalImportResult({
    required this.matchedCount,
    required this.unmatchedFilenames,
    this.duplicateSkippedCount = 0,
  });
}

/// Client du service de telechargement automatique (voir
/// services/download-worker/ dans le repo) : recoit "artiste - titre" pour un morceau trouve via
/// DiscoveryService (Deezer) mais absent du NAS, le telecharge et le range
/// dans la bibliotheque Navidrome partagee. Meme principe que AvatarService :
/// cle partagee cote config gitignoree, service maison fait le reste.
class DownloadWorkerService {
  bool get isConfigured => kDownloadWorkerServiceBaseUrl.isNotEmpty;

  Future<String?> requestDownload({
    required String artist,
    required String title,
    String? album,
    String? url,
  }) async {
    if (!isConfigured) {
      debugPrint('[DownloadWorker] isConfigured=false, base URL vide');
      return null;
    }
    final uri = Uri.parse('$kDownloadWorkerServiceBaseUrl/downloads');
    debugPrint('[DownloadWorker] POST $uri artist="$artist" title="$title"');
    try {
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'X-Api-Key': kDownloadWorkerServiceApiKey,
            },
            body: jsonEncode({
              'artist': artist,
              'title': title,
              if (album != null) 'album': album,
              // Lien YouTube / SoundCloud : le NAS telecharge ce lien
              // (yt-dlp) au lieu de chercher le morceau par son nom.
              if (url != null) 'url': url,
            }),
          )
          .timeout(const Duration(seconds: 15));
      debugPrint(
          '[DownloadWorker] POST -> ${response.statusCode} ${response.body}');
      if (response.statusCode != 202) return null;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['job_id'] as String?;
    } catch (e) {
      debugPrint('[DownloadWorker] POST exception: $e');
      return null;
    }
  }

  Future<DownloadJobStatus?> getJobStatus(String jobId) async {
    if (!isConfigured) return null;
    final uri = Uri.parse('$kDownloadWorkerServiceBaseUrl/downloads/$jobId');
    try {
      final response = await http.get(uri, headers: {
        'X-Api-Key': kDownloadWorkerServiceApiKey
      }).timeout(const Duration(seconds: 15));
      debugPrint(
          '[DownloadWorker] GET $uri -> ${response.statusCode} ${response.body}');
      if (response.statusCode != 200) return null;
      return DownloadJobStatus.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (e) {
      debugPrint('[DownloadWorker] GET exception: $e');
      return null;
    }
  }

  /// Lance un passage beets (harmonisation des tags via MusicBrainz) sur
  /// TOUTE la bibliotheque -- voir POST /maintenance/run-tag-scan. Pour le
  /// bouton "Harmoniser la bibliothèque" des parametres : rattrape tout ce
  /// qui a ete importe avant la mise en place de beets (le retag
  /// automatique apres chaque telechargement ne couvre que les nouveaux
  /// morceaux, voir requestDownload).
  Future<String?> requestTagScan() async {
    if (!isConfigured) return null;
    final uri =
        Uri.parse('$kDownloadWorkerServiceBaseUrl/maintenance/run-tag-scan');
    try {
      final response = await http.post(uri, headers: {
        'X-Api-Key': kDownloadWorkerServiceApiKey
      }).timeout(const Duration(seconds: 15));
      debugPrint(
          '[DownloadWorker] POST $uri -> ${response.statusCode} ${response.body}');
      if (response.statusCode != 202) return null;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['job_id'] as String?;
    } catch (e) {
      debugPrint('[DownloadWorker] tag-scan POST exception: $e');
      return null;
    }
  }

  /// Meme forme JSON que GET /downloads/<job_id> (status/stage/error), plus
  /// "summary" une fois termine -- voir GET /maintenance/tag-scan/<job_id>.
  Future<DownloadJobStatus?> getTagScanStatus(String jobId) async {
    if (!isConfigured) return null;
    final uri =
        Uri.parse('$kDownloadWorkerServiceBaseUrl/maintenance/tag-scan/$jobId');
    try {
      final response = await http.get(uri, headers: {
        'X-Api-Key': kDownloadWorkerServiceApiKey
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return DownloadJobStatus.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (e) {
      debugPrint('[DownloadWorker] tag-scan GET exception: $e');
      return null;
    }
  }

  /// Duree max d'un job cote worker : Lidarr (LIDARR_TIMEOUT_SECONDS, 900s)
  /// puis repli spotdl (DOWNLOAD_TIMEOUT_SECONDS, 300s), puis scan Navidrome
  /// (jusqu'a 120s), plus une marge. Attendre moins faisait abandonner l'app
  /// sur un titre tout juste sorti (album connu de Lidarr mais aucun torrent
  /// encore : il attend ses 15 min) alors que le worker le recuperait ensuite
  /// via spotdl -- titre introuvable jusqu'a la synchro complete suivante.
  static const maxJobDuration = Duration(minutes: 25);

  /// Interroge le job jusqu'a ce qu'il soit termine (done/failed), ou que
  /// [timeout] soit atteint (voir [maxJobDuration]).
  Future<DownloadJobStatus> waitForCompletion(
    String jobId, {
    Duration pollInterval = const Duration(seconds: 3),
    Duration timeout = maxJobDuration,
    int maxMissedPolls = 10,
    void Function(DownloadJobStatus status)? onStatus,
  }) async {
    final deadline = DateTime.now().add(timeout);
    // Une coupure (passage Wi-Fi vers 4G, tunnel) ne doit pas faire croire
    // a un echec alors que le NAS continue le telechargement : on n'abandonne
    // qu'apres [maxMissedPolls] controles sans reponse d'affilee (~30 s).
    var missed = 0;
    while (DateTime.now().isBefore(deadline)) {
      final status = await getJobStatus(jobId);
      if (status == null) {
        missed++;
        if (missed >= maxMissedPolls) {
          return const DownloadJobStatus(
            state: DownloadJobState.failed,
            error: 'Service de téléchargement injoignable',
          );
        }
        await Future.delayed(pollInterval);
        continue;
      }
      missed = 0;
      onStatus?.call(status);
      if (status.state == DownloadJobState.done ||
          status.state == DownloadJobState.failed) {
        return status;
      }
      await Future.delayed(pollInterval);
    }
    return const DownloadJobStatus(
      state: DownloadJobState.failed,
      error: 'Délai d\'attente dépassé',
    );
  }

  /// Upload un ou plusieurs fichiers audio locaux (voir POST /imports) pour
  /// les integrer a la bibliotheque NAS. [files] doivent exister sur disque
  /// (chemins issus de file_picker en mode desktop/mobile, pas web).
  Future<String?> uploadImportFiles(List<File> files) async {
    if (!isConfigured || files.isEmpty) return null;
    final uri = Uri.parse('$kDownloadWorkerServiceBaseUrl/imports');
    try {
      final request = http.MultipartRequest('POST', uri)
        ..headers['X-Api-Key'] = kDownloadWorkerServiceApiKey;
      for (final file in files) {
        request.files
            .add(await http.MultipartFile.fromPath('files', file.path));
      }
      final streamed =
          await request.send().timeout(const Duration(minutes: 10));
      final response = await http.Response.fromStream(streamed);
      debugPrint(
          '[DownloadWorker] POST $uri (${files.length} fichiers) -> ${response.statusCode}');
      if (response.statusCode != 202) return null;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['job_id'] as String?;
    } catch (e) {
      debugPrint('[DownloadWorker] import upload exception: $e');
      return null;
    }
  }

  Future<ImportJobStatus?> getImportJobStatus(String jobId) async {
    if (!isConfigured) return null;
    final uri = Uri.parse('$kDownloadWorkerServiceBaseUrl/imports/$jobId');
    try {
      final response = await http.get(uri, headers: {
        'X-Api-Key': kDownloadWorkerServiceApiKey
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return ImportJobStatus.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (e) {
      debugPrint('[DownloadWorker] import GET exception: $e');
      return null;
    }
  }

  /// Interroge le job d'import jusqu'a ce qu'il soit termine (done/failed),
  /// ou que [timeout] soit atteint -- un gros lot (musiques likees d'un ami)
  /// attend le scan Navidrome complet, donc un delai bien plus large que
  /// waitForCompletion().
  Future<ImportJobStatus> waitForImportCompletion(
    String jobId, {
    Duration pollInterval = const Duration(seconds: 3),
    Duration timeout = const Duration(minutes: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final status = await getImportJobStatus(jobId);
      if (status == null) {
        return const ImportJobStatus(state: DownloadJobState.failed);
      }
      if (status.state == DownloadJobState.done ||
          status.state == DownloadJobState.failed) {
        return status;
      }
      await Future.delayed(pollInterval);
    }
    return const ImportJobStatus(state: DownloadJobState.failed);
  }
}
