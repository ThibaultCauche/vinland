import '../../services/download_worker_service.dart';

/// Attend la fin d'un telechargement sans bloquer l'ecran : l'icone de la
/// ligne montre l'etat (cercle en attente, pourcentage pendant le
/// telechargement). Toutes les pages l'utilisent ; l'ancienne fenetre de
/// progression bloquait la navigation tant que le titre n'etait pas
/// arrive.
Future<DownloadJobStatus> waitSilently(
  DownloadWorkerService worker,
  String jobId, {
  void Function(DownloadJobStatus status)? onStatus,
}) =>
    worker.waitForCompletion(jobId, onStatus: onStatus);
