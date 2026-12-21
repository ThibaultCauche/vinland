import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/podcast_controller.dart';
import '../../domain/podcasts.dart';
import '../cover_image.dart';

const podcastGreen = Color(0xFF1DB954);

const _monthNames = [
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', //
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

/// « 21 déc. 2026 ».
String formatEpisodeDate(DateTime d) =>
    '${d.day} ${_monthNames[d.month - 1]} ${d.year}';

/// « 1 h 12 », « 45 min ».
String formatEpisodeDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h > 0) return m > 0 ? '$h h ${m.toString().padLeft(2, '0')}' : '$h h';
  return '${d.inMinutes.clamp(1, 999)} min';
}

/// Ligne d'un épisode : lecture, avancement de l'écoute, téléchargement.
class EpisodeTile extends StatelessWidget {
  final PodcastEpisode episode;
  final PodcastShow? show;

  /// Affiche le nom du podcast (liste « Derniers épisodes »).
  final bool showPodcastName;

  const EpisodeTile({
    super.key,
    required this.episode,
    this.show,
    this.showPodcastName = false,
  });

  @override
  Widget build(BuildContext context) {
    final podcasts = context.watch<PodcastController>();
    final e = episode;
    final s = show ?? podcasts.showFor(e.feedUrl);
    final saved = podcasts.savedPosition(e);
    final finished = podcasts.isFinished(e);
    final current = podcasts.isCurrent(e);
    final progress = podcasts.downloadProgress(e);
    final downloaded = podcasts.isDownloaded(e);
    final total = e.duration;

    final details = <String>[
      if (showPodcastName && s != null) s.title,
      if (e.published != null) formatEpisodeDate(e.published!.toLocal()),
      if (total != null && total > Duration.zero)
        saved != null && !finished
            ? 'reste ${formatEpisodeDuration(total - saved)}'
            : formatEpisodeDuration(total),
      if (finished) 'écouté',
    ];
    final art = e.artworkUrl ?? s?.artworkUrl;

    return InkWell(
      onTap: () => podcasts.play(e, show: s),
      onLongPress: () => _showOptions(context, podcasts),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                width: 52,
                height: 52,
                child: art != null
                    ? Image(
                        image: coverImageProvider(context,
                            path: art, width: 52, height: 52),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const _Placeholder(),
                      )
                    : const _Placeholder(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: current
                          ? podcastGreen
                          : finished
                              ? Colors.white54
                              : Colors.white,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(details.join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12)),
                  if (saved != null &&
                      !finished &&
                      total != null &&
                      total > Duration.zero) ...[
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                      value: (saved.inSeconds / total.inSeconds).clamp(0, 1),
                      minHeight: 2,
                      backgroundColor: Colors.white12,
                      color: podcastGreen,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            _DownloadIcon(
              progress: progress,
              downloaded: downloaded,
              onDownload: () => podcasts.download(e),
              onCancel: () => podcasts.cancelDownload(e),
              onDelete: () => podcasts.deleteDownload(e),
            ),
            IconButton(
              icon:
                  const Icon(Icons.more_vert, color: Colors.white54, size: 20),
              onPressed: () => _showOptions(context, podcasts),
            ),
          ],
        ),
      ),
    );
  }

  void _showOptions(BuildContext context, PodcastController podcasts) {
    final e = episode;
    final finished = podcasts.isFinished(e);
    final downloaded = podcasts.isDownloaded(e);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(e.title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
              ),
              if (e.description != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(e.description!,
                      maxLines: 8,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white60)),
                ),
              ListTile(
                leading: const Icon(Icons.play_arrow, color: Colors.white),
                title: const Text('Écouter',
                    style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  podcasts.play(e, show: show);
                },
              ),
              ListTile(
                leading: Icon(
                    finished ? Icons.replay : Icons.check_circle_outline,
                    color: Colors.white),
                title: Text(
                    finished
                        ? 'Marquer comme non écouté'
                        : 'Marquer comme écouté',
                    style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  podcasts.markFinished(e, !finished);
                },
              ),
              ListTile(
                leading: Icon(
                    downloaded ? Icons.delete_outline : Icons.download_rounded,
                    color: Colors.white),
                title: Text(
                    downloaded
                        ? 'Supprimer le téléchargement'
                        : 'Télécharger sur cet appareil',
                    style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  downloaded
                      ? podcasts.deleteDownload(e)
                      : podcasts.download(e);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadIcon extends StatelessWidget {
  final double? progress;
  final bool downloaded;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  const _DownloadIcon({
    required this.progress,
    required this.downloaded,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    if (progress != null) {
      return IconButton(
        tooltip: 'Annuler',
        onPressed: onCancel,
        icon: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            value: progress! < 0 ? null : progress,
            color: podcastGreen,
          ),
        ),
      );
    }
    if (downloaded) {
      return IconButton(
        tooltip: 'Téléchargé sur cet appareil',
        onPressed: onDelete,
        icon: const Icon(Icons.download_done, color: podcastGreen, size: 20),
      );
    }
    return IconButton(
      tooltip: 'Télécharger',
      onPressed: onDownload,
      icon: const Icon(Icons.download_rounded, color: Colors.white54, size: 20),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFF2A2A2A),
        child: Center(child: Icon(Icons.podcasts, color: Colors.white38)),
      );
}
