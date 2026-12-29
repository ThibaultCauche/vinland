import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../services/download_worker_service.dart';
import 'admin_widgets.dart';

/// Titres demandes au NAS : en cours, puis termines. Le nom du demandeur
/// n'est pas enregistre (voir docs/confidentialite.md).
class AdminDownloadsTab extends StatefulWidget {
  const AdminDownloadsTab({super.key, required this.service, this.worker});

  final AdminService service;
  final DownloadWorkerService? worker;

  @override
  State<AdminDownloadsTab> createState() => _AdminDownloadsTabState();
}

class _AdminDownloadsTabState extends State<AdminDownloadsTab> {
  bool _failedOnly = false;

  Future<void> _retry(AdminDownload d, Future<void> Function() reload) async {
    final messenger = ScaffoldMessenger.of(context);
    final job = await (widget.worker ?? DownloadWorkerService())
        .requestDownload(
            artist: d.artist, title: d.title, album: d.album, url: d.url);
    messenger.showSnackBar(SnackBar(
        content: Text(job == null
            ? "Le NAS n'a pas accepté la demande"
            : '« ${d.title} » redemandé')));
    if (job != null) await reload();
  }

  void _showError(AdminDownload d) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          title: Text('${d.artist} – ${d.title}',
              style: const TextStyle(color: Colors.white, fontSize: 18)),
          content: SingleChildScrollView(
            child: SelectableText(d.error ?? 'Raison inconnue',
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Fermer')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AdminLoader<AdminDownloads>(
      load: widget.service.downloads,
      builder: (context, data, reload) {
        final failed = data.recent.where((d) => d.failed).toList();
        final shown = _failedOnly ? failed : data.recent;
        final now = DateTime.now();
        return [
          AdminStatGrid(children: [
            AdminStat(label: 'En cours', value: '${data.active.length}'),
            AdminStat(
                label: 'En file d\'attente', value: formatCount(data.waiting)),
            AdminStat(label: 'Échecs récents', value: '${failed.length}'),
          ]),
          if (data.paused != null)
            AdminCard(
              child: Text(
                data.paused == 'disk_full'
                    ? "File d'attente en pause : le disque du NAS est presque "
                        'plein.'
                    : "File d'attente en pause : trop d'échecs de suite. Elle "
                        "reprend seule d'ici une demi-heure.",
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            ),
          if (data.active.isNotEmpty)
            AdminCard(
              title: 'En cours',
              child: Column(children: [
                for (final d in data.active)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                        d.status == 'running'
                            ? Icons.downloading
                            : Icons.schedule,
                        color: Colors.white70),
                    title: _title(d),
                    subtitle: _subtitle(
                        '${d.artist} · ${d.status == 'running' ? 'téléchargement' : 'en attente'}'),
                  ),
              ]),
            ),
          AdminCard(
            title: '100 dernières demandes',
            trailing: FilterChip(
              label: const Text('Échecs'),
              selected: _failedOnly,
              onSelected: (v) => setState(() => _failedOnly = v),
            ),
            child: shown.isEmpty
                ? Text(_failedOnly ? 'Aucun échec' : 'Aucune demande',
                    style: const TextStyle(color: Colors.white54))
                : Column(children: [
                    for (final d in shown)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                            d.failed ? Icons.error_outline : Icons.check_circle,
                            semanticLabel: d.failed ? 'Échec' : 'Réussi',
                            color: d.failed ? Colors.orangeAccent : adminGreen),
                        title: _title(d),
                        subtitle: _subtitle(
                            '${d.artist} · ${formatAgo(d.finishedAt, now)}'),
                        trailing: d.failed
                            ? TextButton(
                                onPressed: () => _retry(d, reload),
                                child: const Text('Relancer'))
                            : null,
                        onTap: d.failed ? () => _showError(d) : null,
                      ),
                  ]),
          ),
        ];
      },
    );
  }

  Widget _title(AdminDownload d) => Text(d.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white));

  Widget _subtitle(String text) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white54));
}
