import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/admin_service.dart';
import 'admin_widgets.dart';

typedef _ServerData = ({
  AdminServerState state,
  List<ServiceHealth> services,
  Announcement? announcement,
});

/// Annonce a tout le monde, etat des services, bibliotheque et disque.
class AdminServerTab extends StatelessWidget {
  const AdminServerTab({super.key, required this.service});

  final AdminService service;

  Future<_ServerData> _load(String? serverUrl) async {
    final (state, services, announcement) = await (
      service.server(),
      service.health(serverUrl),
      service.announcement(),
    ).wait.onError<ParallelWaitError<dynamic, dynamic>>(
        // Le message utile est celui du serveur, pas l'erreur groupee.
        (e, _) => throw const AdminException(
            "L'état du serveur n'a pas pu être lu. Réessaie dans un instant."));
    return (state: state, services: services, announcement: announcement);
  }

  Future<void> _scan(
      BuildContext context, Future<void> Function() reload) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await service.startScan();
      messenger.showSnackBar(
          const SnackBar(content: Text('Analyse de la bibliothèque lancée')));
      await reload();
    } on AdminException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverUrl = context.read<AppState>().serverUrl;
    return AdminLoader<_ServerData>(
      load: () => _load(serverUrl),
      builder: (context, data, reload) {
        final state = data.state;
        final library = state.library;
        final used =
            state.diskTotal == 0 ? 0.0 : 1 - state.diskFree / state.diskTotal;
        final nearlyFull = used > 0.9;
        return [
          _AnnouncementCard(service: service, current: data.announcement),
          AdminCard(
            title: 'Services',
            child: Column(children: [
              for (final s in data.services)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Icon(s.up ? Icons.check_circle : Icons.error,
                        size: 20, color: s.up ? adminGreen : Colors.redAccent),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Text(s.name,
                            style: const TextStyle(color: Colors.white))),
                    Text(s.up ? 'En marche' : 'Ne répond pas',
                        style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
              if (state.error != null)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    "Le NAS n'arrive pas à interroger Navidrome avec son "
                    'compte administrateur.',
                    style: TextStyle(color: Colors.orangeAccent),
                  ),
                ),
            ]),
          ),
          if (library != null)
            AdminStatGrid(children: [
              AdminStat(label: 'Titres', value: formatCount(library.songs)),
              AdminStat(label: 'Albums', value: formatCount(library.albums)),
              AdminStat(label: 'Artistes', value: formatCount(library.artists)),
              AdminStat(label: 'Musique', value: formatBytes(library.bytes)),
            ]),
          AdminCard(
            title: 'Bibliothèque',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state.scanning
                      ? 'Analyse en cours…'
                      : 'Dernière analyse '
                          '${formatAgo(state.lastScan, DateTime.now())}',
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed:
                      state.scanning ? null : () => _scan(context, reload),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text("Chercher la musique ajoutée"),
                ),
              ],
            ),
          ),
          AdminCard(
            title: 'Disque du NAS',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: used,
                    minHeight: 8,
                    color: nearlyFull ? Colors.orangeAccent : adminGreen,
                    backgroundColor: Colors.white12,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${formatBytes(state.diskFree)} libres sur '
                  '${formatBytes(state.diskTotal)}'
                  '${nearlyFull ? ' : bientôt plein' : ''}',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
          if (state.navidromeVersion != null)
            Text('Navidrome ${state.navidromeVersion}',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ];
      },
    );
  }
}

class _AnnouncementCard extends StatefulWidget {
  const _AnnouncementCard({required this.service, required this.current});

  final AdminService service;
  final Announcement? current;

  @override
  State<_AnnouncementCard> createState() => _AnnouncementCardState();
}

class _AnnouncementCardState extends State<_AnnouncementCard> {
  final _text = TextEditingController();
  late Announcement? _current = widget.current;
  bool _busy = false;
  String? _error;

  @override
  void didUpdateWidget(_AnnouncementCard old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _current = widget.current;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(Future<Announcement?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final current = await action();
      if (!mounted) return;
      _text.clear();
      setState(() => _current = current);
    } on AdminException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return AdminCard(
      title: 'Annonce à tout le monde',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (current != null)
            Row(children: [
              const Icon(Icons.campaign, color: adminGreen),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(current.text,
                      style: const TextStyle(color: Colors.white))),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          await widget.service.removeAnnouncement();
                          return null;
                        }),
                child: const Text('Retirer',
                    style: TextStyle(color: Colors.redAccent)),
              ),
            ]),
          TextField(
            controller: _text,
            maxLength: 500,
            minLines: 1,
            maxLines: 4,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: current == null
                  ? "Message affiché en haut de l'accueil"
                  : "Remplacer l'annonce",
              hintStyle: const TextStyle(color: Colors.white38),
              errorText: _error,
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy || _text.text.trim().isEmpty
                  ? null
                  : () => _run(() =>
                      widget.service.publishAnnouncement(_text.text.trim())),
              child: Text(_busy ? 'Un instant…' : 'Publier'),
            ),
          ),
        ],
      ),
    );
  }
}
